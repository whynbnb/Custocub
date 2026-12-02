import Foundation

/// 目录中首次出现的一个包。
struct BrewCatalogAddition: Codable, Identifiable, Hashable, Sendable {
    var kind: BrewPackageKind
    var name: String
    var firstSeen: Date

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
