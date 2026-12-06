import Foundation

/// 读取已安装的 Tap 以及 Tap 内的 Formula / Cask 目录。
///
/// 第三方 Tap 没有 formulae.brew.sh 那样的统一 JSON 接口。
/// `brew tap` 会把仓库克隆到 `$(brew --repository)/Library/Taps`，
/// 之后 `brew tap-info --json` 能给出包名与本地文件路径。本服务
/// 直接读取这些 `.rb` 文件，因此即使 Tap 未信任也能浏览目录。
enum BrewTapService {
    struct LoadResult: Sendable {
        var taps: [BrewTapInfo]
        var failed: Bool
    }

    /// 读取已安装 Tap，并合并 `brew trust --json` 的信任状态。
    static func loadTaps() async -> LoadResult {
        guard BrewService.isAvailable else {
            return LoadResult(taps: [], failed: false)
        }

        async let infoResult = BrewService.runQuiet(
            arguments: ["tap-info", "--json", "--installed"], separatesStandardError: true
        )
        async let trustResult = BrewService.runQuiet(
            arguments: ["trust", "--json=v1"], separatesStandardError: true
        )

        let (info, trust) = await (infoResult, trustResult)
        guard info.result.succeeded,
              let taps = decodeTapInfo(Data(info.output.utf8), trustedTaps: decodeTrustedTaps(trust.output)) else {
            return LoadResult(taps: [], failed: true)
        }

        return LoadResult(taps: taps, failed: false)
    }

    /// 读取一个 Tap 中的全部 Formula 与 Cask。
    ///
    /// 文件解析放在后台任务里执行；Tap 通常只有几十个文件，
    /// 但字体类 Tap 可能上千个，不能阻塞主线程。
    static func loadPackages(for tap: BrewTapInfo) async -> [BrewCatalogEntry] {
        await Task.detached(priority: .userInitiated) {
            var entries: [BrewCatalogEntry] = []
            entries.append(contentsOf: formulaEntries(for: tap))
            entries.append(contentsOf: caskEntries(for: tap))
            return entries.sorted {
                let order = $0.title.localizedStandardCompare($1.title)
                if order != .orderedSame { return order == .orderedAscending }
                let nameOrder = $0.name.localizedStandardCompare($1.name)
                if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                return $0.kind == .formula && $1.kind != .formula
            }
        }.value
    }

    // MARK: - Tap 解码

    private static func decodeTrustedTaps(_ output: String) -> Set<String> {
        guard let data = output.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return Set(root["taps"] as? [String] ?? [])
    }

    static func decodeTapInfo(_ data: Data, trustedTaps: Set<String> = []) -> [BrewTapInfo]? {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }

        let taps: [BrewTapInfo] = items.compactMap { item in
            guard item["installed"] as? Bool == true,
                  let name = item["name"] as? String else { return nil }

            let official = item["official"] as? Bool
                ?? name.lowercased().hasPrefix("homebrew/")

            return BrewTapInfo(
                name: name,
                user: item["user"] as? String ?? name.split(separator: "/").first.map(String.init) ?? "",
                repo: item["repo"] as? String ?? name.split(separator: "/").last.map(String.init) ?? "",
                remote: item["remote"] as? String,
                path: item["path"] as? String,
                isOfficial: official,
                isTrusted: official || trustedTaps.contains(name) || (item["trusted"] as? Bool ?? false),
                formulaNames: item["formula_names"] as? [String] ?? [],
                caskTokens: item["cask_tokens"] as? [String] ?? [],
                formulaFiles: item["formula_files"] as? [String] ?? [],
                caskFiles: item["cask_files"] as? [String] ?? [],
                head: item["HEAD"] as? String,
                lastCommit: item["last_commit"] as? String,
                branch: item["branch"] as? String,
                usesCustomRemote: item["custom_remote"] as? Bool ?? false
            )
        }

        return taps.sorted { lhs, rhs in
            if lhs.isOfficial != rhs.isOfficial { return lhs.isOfficial }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - 目录解析

    private static func formulaEntries(for tap: BrewTapInfo) -> [BrewCatalogEntry] {
        var fullNames: [String: String] = [:]
        for name in tap.formulaNames {
            fullNames[BrewTapInfo.shortName(name)] = name
        }

        var entries: [BrewCatalogEntry] = []
        var seen = Set<String>()

        for file in tap.formulaFiles {
            let name = BrewTapInfo.fileBaseName(file)
            guard seen.insert(name).inserted else { continue }
            let metadata = readMetadata(at: file)
            entries.append(makeEntry(
                kind: .formula,
                name: name,
                fullName: fullNames[name] ?? "\(tap.name)/\(name)",
                tap: tap,
                file: file,
                metadata: metadata
            ))
        }

        // tap-info 偶尔只有名字没有文件（例如仓库结构不标准）。
        // 仍然列出这些包，避免目录缺项。
        for name in tap.formulaNames {
            let short = BrewTapInfo.shortName(name)
            guard seen.insert(short).inserted else { continue }
            entries.append(makeEntry(
                kind: .formula,
                name: short,
                fullName: name,
                tap: tap,
                file: nil,
                metadata: RubyMetadata()
            ))
        }

        return entries
    }

    private static func caskEntries(for tap: BrewTapInfo) -> [BrewCatalogEntry] {
        var fullNames: [String: String] = [:]
        for token in tap.caskTokens {
            fullNames[BrewTapInfo.shortName(token)] = token
        }

        var entries: [BrewCatalogEntry] = []
        var seen = Set<String>()

        for file in tap.caskFiles {
            let name = BrewTapInfo.fileBaseName(file)
            guard seen.insert(name).inserted else { continue }
            let metadata = readMetadata(at: file)
            entries.append(makeEntry(
                kind: .cask,
                name: name,
                fullName: fullNames[name] ?? "\(tap.name)/\(name)",
                tap: tap,
                file: file,
                metadata: metadata
            ))
        }

        for token in tap.caskTokens {
            let short = BrewTapInfo.shortName(token)
            guard seen.insert(short).inserted else { continue }
            entries.append(makeEntry(
                kind: .cask,
                name: short,
                fullName: token,
                tap: tap,
                file: nil,
                metadata: RubyMetadata()
            ))
        }

        return entries
    }

    private static func makeEntry(
        kind: BrewPackageKind,
        name: String,
        fullName: String,
        tap: BrewTapInfo,
        file: String?,
        metadata: RubyMetadata
    ) -> BrewCatalogEntry {
        // SwiftUI 让 Optional 在包装类型为 Gesture 时也遵循 Gesture，
        // 旧版编译器会把 `file.map` 误解析成 Gesture.map；这里直接分支。
        let relativePath: String?
        if let file {
            relativePath = Self.relativePath(of: file, in: tap)
        } else {
            relativePath = nil
        }

        return BrewCatalogEntry(
            kind: kind,
            name: name,
            fullName: fullName,
            displayName: metadata.displayName,
            summary: metadata.desc,
            homepage: metadata.homepage,
            tap: tap.name,
            sourcePath: relativePath,
            downloadURL: metadata.url,
            latestVersion: metadata.version,
            isDeprecated: metadata.isDeprecated,
            isDisabled: metadata.isDisabled,
            artifactKinds: kind == .cask ? metadata.artifactKinds : [],
            distributionFormat: kind == .cask
                ? BrewArtifactClassifier.distributionFormat(url: metadata.url, containerType: nil)
                : nil,
            hasService: kind == .formula ? metadata.hasService : false,
            isKegOnly: kind == .formula ? metadata.isKegOnly : false
        )
    }

    private static func relativePath(of file: String, in tap: BrewTapInfo) -> String {
        guard let root = tap.path, !root.isEmpty else {
            return URL(fileURLWithPath: file).lastPathComponent
        }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard file.hasPrefix(prefix) else {
            return URL(fileURLWithPath: file).lastPathComponent
        }
        return String(file.dropFirst(prefix.count))
    }

    // MARK: - Ruby 元数据

    struct RubyMetadata {
        var desc: String?
        var homepage: String?
        var version: String?
        var displayName: String?
        var url: String?
        var isDeprecated = false
        var isDisabled = false
        var hasService = false
        var isKegOnly = false
        var artifactKinds: [BrewArtifactKind] = []
    }

    private static func readMetadata(at path: String) -> RubyMetadata {
        let content = (try? String(contentsOfFile: path, encoding: .utf8))
            ?? (try? String(contentsOfFile: path, encoding: .isoLatin1))
        guard let content else { return RubyMetadata() }
        return parseMetadata(content)
    }

    /// 只提取界面需要的字段，不执行也不完整解析 Ruby。
    ///
    /// 支持双引号、单引号和 `desc <<~EOS` 多行描述。
    static func parseMetadata(_ content: String) -> RubyMetadata {
        var metadata = RubyMetadata()
        var artifacts = Set<BrewArtifactKind>()
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0

        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            if metadata.desc == nil, let rest = value(after: "desc", in: line) {
                if rest.hasPrefix("<<~") || rest.hasPrefix("<<-") {
                    let delimiter = rest
                        .replacingOccurrences(of: "<<~", with: "")
                        .replacingOccurrences(of: "<<-", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    var parts: [String] = []
                    while index < lines.count {
                        let text = lines[index].trimmingCharacters(in: .whitespaces)
                        index += 1
                        if text == delimiter { break }
                        if !text.isEmpty { parts.append(text) }
                    }
                    metadata.desc = parts.isEmpty ? nil : parts.joined(separator: " ")
                } else {
                    metadata.desc = stringLiteral(rest)
                }
                continue
            }

            if metadata.homepage == nil, let rest = value(after: "homepage", in: line) {
                metadata.homepage = stringLiteral(rest)
                continue
            }

            if metadata.version == nil, let rest = value(after: "version", in: line) {
                metadata.version = versionLiteral(rest)
                continue
            }

            if metadata.displayName == nil, let rest = value(after: "name", in: line) {
                metadata.displayName = stringLiteral(rest)
                continue
            }

            if metadata.url == nil, let rest = value(after: "url", in: line) {
                if let url = stringLiteral(rest), !url.contains("#{") {
                    metadata.url = url
                }
                continue
            }

            if line.hasPrefix("deprecated!") { metadata.isDeprecated = true }
            if line.hasPrefix("disabled!") { metadata.isDisabled = true }
            if line.hasPrefix("service do") { metadata.hasService = true }
            if line.hasPrefix("keg_only") { metadata.isKegOnly = true }

            if let kind = artifactKind(for: line) {
                artifacts.insert(kind)
            }
        }

        // Formula 常常不写 version，而是从稳定版 URL 里推断。
        if metadata.version == nil, let url = metadata.url {
            metadata.version = versionFromURL(url)
        }

        metadata.artifactKinds = artifacts.sorted { $0.priority < $1.priority }
        return metadata
    }

    /// 从 `.../archive/v1.2.3.zip` 或 `.../download/v1.2.3/...`
    /// 这类稳定版地址里提取版本号。带 Ruby 插值的地址直接跳过。
    private static func versionFromURL(_ url: String) -> String? {
        guard !url.contains("#{") else { return nil }
        let pattern = #"(?:/|-)v(\d+(?:\.\d+)+(?:-[0-9A-Za-z.]+)?)"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(url.startIndex..<url.endIndex, in: url)
        guard let match = expression.firstMatch(in: url, range: range),
              match.numberOfRanges > 1,
              let versionRange = Range(match.range(at: 1), in: url) else { return nil }
        return String(url[versionRange])
    }

    /// 取 `key` 后面的内容；`key` 必须是完整单词，避免匹配 `subversion`。
    private static func value(after key: String, in line: String) -> String? {
        guard line.hasPrefix(key) else { return nil }
        let rest = line.dropFirst(key.count)
        guard rest.first?.isWhitespace == true else { return nil }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    private static func stringLiteral(_ text: String) -> String? {
        guard let quote = text.first, quote == "\"" || quote == "'" else { return nil }
        var result = ""
        var escaped = false

        for character in text.dropFirst() {
            if escaped {
                result.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == quote {
                return result
            } else {
                result.append(character)
            }
        }
        return nil
    }

    private static func versionLiteral(_ text: String) -> String? {
        if text.hasPrefix(":") {
            let symbol = text.dropFirst().prefix { !$0.isWhitespace && $0 != "," }
            return symbol.isEmpty ? nil : String(symbol)
        }
        return stringLiteral(text)
    }

    private static func artifactKind(for line: String) -> BrewArtifactKind? {
        for key in ["app", "suite", "app_image"] where line.hasPrefix(key + " ") {
            return .app
        }
        if line.hasPrefix("font ") { return .font }
        for key in ["binary", "command_wrapper", "manpage", "bash_completion",
                    "zsh_completion", "fish_completion"] where line.hasPrefix(key + " ") {
            return .command
        }
        for key in ["pkg", "mpkg", "installer"] where line.hasPrefix(key + " ") {
            return .installer
        }
        for key in ["prefpane", "qlplugin", "screen_saver", "keyboard_layout",
                    "input_method", "dictionary", "colorpicker", "audio_unit_plugin",
                    "vst_plugin", "vst3_plugin", "service"] where line.hasPrefix(key + " ") {
            return .plugin
        }
        if line.hasPrefix("artifact ") { return .other }
        return nil
    }
}
