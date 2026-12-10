import Foundation

/// 目录中首次出现的一个包。
struct BrewCatalogAddition: Codable, Identifiable, Hashable, Sendable {
    var kind: BrewPackageKind
    var name: String
    var firstSeen: Date
    /// 该包是从哪个旧名称重命名而来；旧记录没有这个字段时为 nil。
    var renamedFrom: String? = nil

    var id: String { "\(kind.rawValue):\(name)" }
}

/// 本地维护的 Homebrew 目录历史。
///
/// Homebrew 的 JSON API 不提供包的上架时间，官方建议对比目录快照来发现新增。
/// 这里保存所有见过的包 ID 和新增包的首次出现时间，不产生额外网络请求。
struct BrewCatalogHistory: Codable, Equatable, Sendable {
    var version: Int
    var startedAt: Date
    /// 已经见过的包 ID（`类型:包名`），用于判断新增。
    var known: Set<String>
    /// 首次出现在目录中的包，按需要展示的时间顺序保存。
    var additions: [BrewCatalogAddition]

    static let currentVersion = 1

    init(startedAt: Date, known: Set<String>, additions: [BrewCatalogAddition] = []) {
        self.version = Self.currentVersion
        self.startedAt = startedAt
        self.known = known
        self.additions = additions
    }

    /// 用当前目录更新历史。
    ///
    /// 第一次调用时由 `BrewCatalogHistoryStore` 建立基线，不会把已有包标记为新增。
    /// 返回是否发现了新包。
    mutating func record(entries: [BrewCatalogEntry], at date: Date) -> Bool {
        let currentIDs = Set(entries.map(\.id))
        let newIDs = currentIDs.subtracting(known)
        guard !newIDs.isEmpty else { return false }

        let entriesByID = Dictionary(
            entries.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for id in newIDs.sorted() {
            guard let entry = entriesByID[id] else { continue }
            additions.append(BrewCatalogAddition(kind: entry.kind, name: entry.name, firstSeen: date))
        }

        known.formUnion(currentIDs)
        return true
    }

    /// 合并 Homebrew 本地更新记录里的新增包。
    ///
    /// 这些条目可能已经通过目录对比记录过，因此按 ID 去重；
    /// 时间取更早的一个，因为本地更新文件的时间通常更接近实际上架时间。
    @discardableResult
    mutating func merge(additions incoming: [BrewCatalogAddition]) -> Bool {
        guard !incoming.isEmpty else { return false }

        var index = Dictionary(
            additions.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var changed = false

        for addition in incoming {
            known.insert(addition.id)
            if let existing = index[addition.id] {
                let firstSeen = min(existing.firstSeen, addition.firstSeen)
                // 旧记录可能没有重命名信息，合并时保留已有的或补上新的。
                let renamedFrom = addition.renamedFrom ?? existing.renamedFrom
                guard firstSeen != existing.firstSeen || renamedFrom != existing.renamedFrom else {
                    continue
                }
                let updated = BrewCatalogAddition(
                    kind: existing.kind,
                    name: existing.name,
                    firstSeen: firstSeen,
                    renamedFrom: renamedFrom
                )
                index[addition.id] = updated
                if let position = additions.firstIndex(where: { $0.id == addition.id }) {
                    additions[position] = updated
                }
                changed = true
            } else {
                additions.append(addition)
                index[addition.id] = addition
                changed = true
            }
        }

        return changed
    }

    /// 只保留 `cutoff` 之后的新增记录，避免超出可选时间范围后继续累积。
    ///
    /// `known` 会保留所有见过的包 ID，因此裁剪 `additions` 不会让旧包被重新判定为新增。
    @discardableResult
    mutating func pruneAdditions(olderThan cutoff: Date) -> Bool {
        let before = additions.count
        additions.removeAll { $0.firstSeen < cutoff }
        return additions.count != before
    }
}

/// 读写目录历史文件。
enum BrewCatalogHistoryStore {
    static var fileURL: URL {
        BrewCatalogService.cacheDirectory.appendingPathComponent("history.json")
    }

    static func load() -> BrewCatalogHistory? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let history = try? decoder.decode(BrewCatalogHistory.self, from: data),
              history.version == BrewCatalogHistory.currentVersion else {
            return nil
        }
        return history
    }

    static func save(_ history: BrewCatalogHistory) {
        do {
            try FileManager.default.createDirectory(
                at: BrewCatalogService.cacheDirectory,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(history).write(to: fileURL, options: [.atomic])
        } catch {
            print("[Custocub] 无法写入 Homebrew 目录历史: \(error)")
        }
    }

    /// 用新目录更新历史。
    ///
    /// `history` 为 nil 时建立基线：把当前目录里的包全部视为已有，
    /// 这样第一次启用功能不会把所有包都标成新上架。
    static func updating(
        _ history: BrewCatalogHistory?,
        entries: [BrewCatalogEntry],
        at date: Date
    ) -> (history: BrewCatalogHistory, changed: Bool) {
        guard let history else {
            let baseline = BrewCatalogHistory(
                startedAt: date,
                known: Set(entries.map(\.id))
            )
            return (baseline, true)
        }

        var updated = history
        let changed = updated.record(entries: entries, at: date)
        return (updated, changed)
    }
}

/// 读取 Homebrew 本地 API 缓存里的更新记录。
///
/// API 模式下，`brew update` 会把上一份包名列表保存为
/// `formula_names.before.txt` / `cask_names.before.txt`，当前列表保存为
/// `formula_names.txt` / `cask_names.txt`。两者的差集就是最近一次更新新增的包。
/// 这里直接读取这些本地文件，不联网，也不启动 `brew`。
enum BrewLocalUpdateIndex {
    static func latestAdditions() -> [BrewCatalogAddition] {
        guard let directory = cacheDirectory else { return [] }
        return diff(
            kind: .formula,
            namesFile: "formula_names.txt",
            beforeFile: "formula_names.before.txt",
            in: directory
        ) + diff(
            kind: .cask,
            namesFile: "cask_names.txt",
            beforeFile: "cask_names.before.txt",
            in: directory
        )
    }

    private static var cacheDirectory: URL? {
        let fileManager = FileManager.default

        if let custom = ProcessInfo.processInfo.environment["HOMEBREW_CACHE"],
           !custom.isEmpty {
            let url = URL(fileURLWithPath: custom, isDirectory: true)
                .appendingPathComponent("api", isDirectory: true)
            if fileManager.fileExists(atPath: url.path) {
                return url
            }
        }

        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let url = caches
            .appendingPathComponent("Homebrew", isDirectory: true)
            .appendingPathComponent("api", isDirectory: true)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    private static func diff(
        kind: BrewPackageKind,
        namesFile: String,
        beforeFile: String,
        in directory: URL
    ) -> [BrewCatalogAddition] {
        let currentURL = directory.appendingPathComponent(namesFile)
        let beforeURL = directory.appendingPathComponent(beforeFile)

        guard let current = readNames(currentURL),
              let before = readNames(beforeURL) else {
            return []
        }

        let added = current.subtracting(before)
        guard !added.isEmpty else { return [] }

        let date = modificationDate(currentURL) ?? Date()
        return added.sorted().map {
            BrewCatalogAddition(kind: kind, name: $0, firstSeen: date)
        }
    }

    private static func readNames(_ url: URL) -> Set<String>? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let names = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            // 第三方 tap 的 full name（形如 user/tap/name）不在主目录里。
            .filter { !$0.isEmpty && !$0.contains("/") }
        return Set(names)
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
