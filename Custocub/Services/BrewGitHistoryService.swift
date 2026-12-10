import Foundation

/// 从 Homebrew 的 Git 历史读取最近新增的 Formula 与 Cask。
///
/// 优先使用本机已经存在的 tap 仓库；没有 tap 时在缓存目录里维护一个
/// blobless 浅克隆。只查询文件新增记录，不需要下载完整仓库内容。
enum BrewGitHistoryService {
    /// 默认回看多少天，也是「最新上架」可选的最大范围与记录保留上限。
    static let historyDays = 60

    /// 查询使用的浅克隆至少要比回看范围多保留一段缓冲区，
    /// 否则浅克隆边界提交会把已有文件误判成新增。
    private static let bufferDays = 30

    private struct Repository: Sendable {
        let directoryName: String
        let root: String
        let kind: BrewPackageKind
        let remote: String
        /// Homebrew 维护的“旧名称 -> 新名称”映射文件。
        let renameFileName: String
    }

    private static let repositories: [Repository] = [
        Repository(
            directoryName: "homebrew-core",
            root: "Formula",
            kind: .formula,
            remote: "https://github.com/Homebrew/homebrew-core.git",
            renameFileName: "formula_renames.json"
        ),
        Repository(
            directoryName: "homebrew-cask",
            root: "Casks",
            kind: .cask,
            remote: "https://github.com/Homebrew/homebrew-cask.git",
            renameFileName: "cask_renames.json"
        )
    ]

    /// 本机是否存在可用的 Git 可执行文件。
    static var isAvailable: Bool {
        locateGit() != nil
    }

    /// 两个 tap 都已经在本地时，读取历史不需要额外下载。
    static var hasLocalRepositories: Bool {
        repositories.allSatisfy { localRepositoryURL($0) != nil }
    }

    /// 两个仓库都已经有本地浅克隆时，只需要增量 fetch。
    static var hasCachedRepositories: Bool {
        repositories.allSatisfy {
            FileManager.default.fileExists(
                atPath: cacheDirectory
                    .appendingPathComponent($0.directoryName, isDirectory: true)
                    .appendingPathComponent(".git")
                    .path
            )
        }
    }

    /// 第一次读取是否需要下载仓库历史。
    static var needsDownload: Bool {
        !hasLocalRepositories && !hasCachedRepositories
    }

    /// 读取最近 `days` 天新增的包。返回 nil 表示完全读取失败。
    ///
    /// `force` 为 true 时跳过 fetch 冷却，用于用户手动刷新。
    static func recentAdditions(days: Int = historyDays, force: Bool = false) async -> [BrewCatalogAddition]? {
        guard let git = locateGit() else { return nil }

        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now
        let cloneStart = Calendar.current.date(
            byAdding: .day,
            value: -(days + bufferDays),
            to: now
        ) ?? now
        let startISO = isoString(start)
        let cloneDate = dayString(cloneStart)

        var additions: [BrewCatalogAddition] = []
        var failures = 0

        for repository in repositories {
            let workTree: URL
            if let local = localRepositoryURL(repository),
               await hasCommit(before: startISO, in: local, git: git) {
                workTree = local
            } else if let cloned = await ensureClone(repository, git: git, since: cloneDate, force: force) {
                workTree = cloned
            } else {
                failures += 1
                continue
            }

            if let found = await query(repository, in: workTree, git: git, startISO: startISO) {
                additions.append(contentsOf: found)
            } else {
                failures += 1
            }
        }

        if additions.isEmpty, failures == repositories.count {
            return nil
        }

        let renames = await renameMap()
        return additions.map { addition in
            var addition = addition
            addition.renamedFrom = renames[addition.id]
            return addition
        }
    }

    /// 新包 ID -> 旧包名。来自 Homebrew 仓库维护的 renames JSON。
    ///
    /// 只会读取已存在的本地 tap 或浅克隆；不会为了这个映射单独创建仓库。
    static func renameMap() async -> [String: String] {
        guard let git = locateGit() else { return [:] }

        var map: [String: String] = [:]
        for repository in repositories {
            guard let workTree = existingWorkTree(repository),
                  let text = await renameFileContents(
                      repository.renameFileName,
                      in: workTree,
                      git: git
                  ),
                  let data = text.data(using: .utf8),
                  let object = try? JSONDecoder().decode([String: String].self, from: data) else {
                continue
            }

            for (oldName, newName) in object {
                let key = "\(repository.kind.rawValue):\(newName)"
                if let existing = map[key] {
                    // 多个旧名映射到同一个新名时固定选排序最前的，避免随 JSON 顺序变化。
                    if oldName < existing { map[key] = oldName }
                } else {
                    map[key] = oldName
                }
            }
        }
        return map
    }

    private static func existingWorkTree(_ repository: Repository) -> URL? {
        if let local = localRepositoryURL(repository) {
            return local
        }
        let cached = cacheDirectory.appendingPathComponent(repository.directoryName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: cached.appendingPathComponent(".git").path) else {
            return nil
        }
        return cached
    }

    private static func renameFileContents(_ name: String, in workTree: URL, git: URL) async -> String? {
        // 本地 tap 是完整检出，直接读文件即可。
        let fileURL = workTree.appendingPathComponent(name)
        if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
            return text
        }
        // blobless 浅克隆没有检出文件，按对象读取（这个小文件会在首次读取时按需获取）。
        return await gitOutput(["show", "HEAD:\(name)"], in: workTree, git: git)
    }

    // MARK: - 本地 tap 与浅克隆

    private static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Custocub", isDirectory: true)
            .appendingPathComponent("BrewHistory", isDirectory: true)
    }

    private static func localRepositoryURL(_ repository: Repository) -> URL? {
        guard let brew = BrewService.locateExecutable() else { return nil }
        let prefix = brew.deletingLastPathComponent().deletingLastPathComponent()
        let url = prefix
            .appendingPathComponent("Library/Taps/homebrew", isDirectory: true)
            .appendingPathComponent(repository.directoryName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) else {
            return nil
        }
        return url
    }

    private static func ensureClone(
        _ repository: Repository,
        git: URL,
        since: String,
        force: Bool
    ) async -> URL? {
        let fileManager = FileManager.default
        let directory = cacheDirectory.appendingPathComponent(repository.directoryName, isDirectory: true)

        if fileManager.fileExists(atPath: directory.appendingPathComponent(".git").path) {
            let head = await run(
                git,
                ["-C", directory.path, "rev-parse", "--verify", "HEAD"]
            )
            if head.status == 0 {
                // 已有克隆只做增量 fetch，不再用更早的 --shallow-since 加深仓库：
                // homebrew-core 补 30 天历史需要下载几十 MB，会让读取卡住数分钟。
                if force || !wasFetchedRecently(directory) {
                    let fetch = await run(
                        git,
                        ["-C", directory.path, "fetch", "-q", "--filter=blob:none", "origin", "main"],
                        mergeError: true
                    )
                    if fetch.status == 0 {
                        _ = await run(
                            git,
                            ["-C", directory.path, "update-ref", "refs/heads/main", "FETCH_HEAD"]
                        )
                    }
                }
                return directory
            }

            // 上次克隆被中断时可能留下一个没有 HEAD 的残缺仓库。
            try? fileManager.removeItem(at: directory)
        }

        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        // 避免损坏的半成品目录阻止下一次克隆。
        try? fileManager.removeItem(at: directory)

        let clone = await run(
            git,
            [
                "clone", "-q",
                "--filter=blob:none",
                "--no-checkout",
                "--single-branch",
                "--branch=main",
                "--shallow-since=\(since)",
                repository.remote,
                directory.path
            ],
            mergeError: true
        )
        guard clone.status == 0 else {
            try? fileManager.removeItem(at: directory)
            return nil
        }
        return directory
    }

    /// 两次自动 fetch 之间的最小间隔，避免每次打开页面都联网。
    private static let fetchCooldown: TimeInterval = 15 * 60

    /// 克隆目录在冷却时间内刚 fetch 过时跳过网络请求。
    private static func wasFetchedRecently(_ directory: URL) -> Bool {
        let url = directory.appendingPathComponent(".git/FETCH_HEAD")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attributes[.modificationDate] as? Date else {
            return false
        }
        return Date().timeIntervalSince(date) < fetchCooldown
    }

    private static func hasCommit(before date: String, in directory: URL, git: URL) async -> Bool {
        let result = await run(
            git,
            ["-C", directory.path, "rev-list", "-1", "--before=\(date)", "HEAD"]
        )
        return result.status == 0
            && !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - 查询

    /// 浅克隆里最老的提交，用于边界晚于查询起点时仍能计算差集。
    private static func earliestBoundary(in directory: URL, git: URL) async -> String? {
        guard let output = await gitOutput(
            ["rev-list", "--max-parents=0", "--timestamp", "HEAD"],
            in: directory,
            git: git
        ) else {
            return nil
        }

        var oldest: (timestamp: Int, revision: String)?
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let timestamp = Int(parts[0]) else { continue }
            let revision = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if oldest == nil || timestamp < oldest!.timestamp {
                oldest = (timestamp, revision)
            }
        }
        return oldest?.revision
    }

    private static func query(
        _ repository: Repository,
        in directory: URL,
        git: URL,
        startISO: String
    ) async -> [BrewCatalogAddition]? {
        let startDate = parseGitDate(startISO) ?? Date()
        let startRevision: String
        if let found = await gitOutput(
            ["rev-list", "-1", "--before=\(startISO)", "HEAD"],
            in: directory,
            git: git
        )?.trimmingCharacters(in: .whitespacesAndNewlines), !found.isEmpty {
            startRevision = found
        } else if let boundary = await earliestBoundary(in: directory, git: git) {
            // 浅克隆边界晚于查询起点时，用最老的可用提交作为基准，
            // 不再为了几天缓冲区强行加深仓库。
            startRevision = boundary
        } else {
            return nil
        }

        guard let before = await treeTokens(
            revision: startRevision,
            root: repository.root,
            in: directory,
            git: git
        ),
        let after = await treeTokens(
            revision: "HEAD",
            root: repository.root,
            in: directory,
            git: git
        ) else {
            return nil
        }

        let newTokens = Set(after.keys).subtracting(before.keys)
        guard !newTokens.isEmpty else { return [] }

        var dates: [String: Date] = [:]

        // 一次日志就能覆盖大多数直接提交的新包。
        if let log = await gitOutput(
            [
                "log", "--diff-filter=A", "--since=\(startISO)",
                "--format=__%cI", "--name-only", "--", repository.root
            ],
            in: directory,
            git: git
        ) {
            var currentDate: Date?
            for rawLine in log.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(rawLine)
                if line.hasPrefix("__"),
                   let date = parseGitDate(String(line.dropFirst(2))) {
                    currentDate = date
                    continue
                }
                guard let currentDate,
                      line.hasSuffix(".rb") else { continue }
                let token = token(from: line)
                guard newTokens.contains(token) else { continue }
                if let existing = dates[token] {
                    if currentDate < existing { dates[token] = currentDate }
                } else {
                    dates[token] = currentDate
                }
            }
        }

        // 从分支合并进来的包，A 提交可能早于范围开始。用主线提交日期补齐。
        for token in newTokens where dates[token].map({ $0 < startDate }) ?? true {
            guard let path = after[token] else { continue }
            let firstParent = await gitOutput(
                [
                    "log", "--first-parent", "--format=%cI",
                    "--since=\(startISO)", "--", path
                ],
                in: directory,
                git: git
            )
            let lastLine = firstParent?
                .split(separator: "\n")
                .last
                .map(String.init)
            if let lastLine, let date = parseGitDate(lastLine) {
                dates[token] = date
            } else {
                dates[token] = max(dates[token] ?? startDate, startDate)
            }
        }

        return newTokens.compactMap { token in
            BrewCatalogAddition(
                kind: repository.kind,
                name: token,
                firstSeen: dates[token] ?? startDate
            )
        }
    }

    private static func treeTokens(
        revision: String,
        root: String,
        in directory: URL,
        git: URL
    ) async -> [String: String]? {
        guard let output = await gitOutput(
            ["ls-tree", "-r", "--name-only", revision, "--", root],
            in: directory,
            git: git
        ) else {
            return nil
        }

        var tokens: [String: String] = [:]
        for rawLine in output.split(separator: "\n") {
            let path = String(rawLine)
            guard path.hasSuffix(".rb") else { continue }
            let name = token(from: path)
            if tokens[name] == nil {
                tokens[name] = path
            }
        }
        return tokens
    }

    private static func token(from path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    // MARK: - 进程

    private struct GitResult: Sendable {
        var status: Int32
        var output: String
    }

    private static func gitOutput(
        _ arguments: [String],
        in directory: URL,
        git: URL
    ) async -> String? {
        let result = await run(git, ["-C", directory.path] + arguments)
        return result.status == 0 ? result.output : nil
    }

    private static func run(
        _ git: URL,
        _ arguments: [String],
        mergeError: Bool = false
    ) async -> GitResult {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = git
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice

            var environment = ProcessInfo.processInfo.environment
            environment["GIT_TERMINAL_PROMPT"] = "0"
            environment["GCM_INTERACTIVE"] = "never"
            environment["HOMEBREW_NO_COLOR"] = "1"

            let proxy = BrewProxySettings.current
            for (key, value) in proxy.environmentOverrides {
                environment[key] = value
            }
            for (key, value) in proxy.gitProxyEnvironment(merging: environment) {
                environment[key] = value
            }
            process.environment = environment

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = mergeError ? pipe : FileHandle.nullDevice

            ChildProcessRegistry.register(process)
            defer { ChildProcessRegistry.unregister(process) }

            do {
                try process.run()
            } catch {
                return GitResult(status: 127, output: "")
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return GitResult(
                status: process.terminationStatus,
                output: String(decoding: data, as: UTF8.self)
            )
        }.value
    }

    private static func locateGit() -> URL? {
        let fileManager = FileManager.default
        for path in ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
        where fileManager.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        let searchPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for directory in searchPath.split(separator: ":") {
            let candidate = String(directory) + "/git"
            if fileManager.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    // MARK: - 日期

    private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func parseGitDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
