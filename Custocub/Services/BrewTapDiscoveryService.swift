import Foundation

/// 通过 Homebrew 官方匿名安装统计发现第三方 Tap。
///
/// 第三方包在统计里的名字形如 `user/tap/name`。按前两段汇总，
/// 就能得到 Tap 级别的下载量和包数量；这比 GitHub topic 搜索
/// 更能反映仍在被实际使用的 Tap，也不受 GitHub API 限流影响。
enum BrewTapDiscoveryService {
    static let ttl: TimeInterval = 24 * 60 * 60

    private static var cacheFileURL: URL {
        BrewCatalogService.cacheDirectory.appendingPathComponent("tap-discovery.json")
    }

    static func cached() -> BrewTapDiscoverySnapshot? {
        guard let data = try? Data(contentsOf: cacheFileURL) else { return nil }
        return try? JSONDecoder().decode(BrewTapDiscoverySnapshot.self, from: data)
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: cacheFileURL)
    }

    static func load(force: Bool = false) async -> BrewTapDiscoverySnapshot? {
        if !force,
           let cached = cached(),
           cached.version == BrewTapDiscoverySnapshot.currentVersion,
           Date().timeIntervalSince(cached.fetchedAt) < ttl {
            return cached
        }

        if let downloaded = await download() {
            write(downloaded)
            return downloaded
        }

        // 网络失败时退回旧缓存，至少还能看到上次的列表。
        return cached()
    }

    private static func download() async -> BrewTapDiscoverySnapshot? {
        async let formulaData = BrewCatalogService.fetch("analytics/install/30d.json")
        async let caskData = BrewCatalogService.fetch("analytics/cask-install/30d.json")

        guard let formula = await formulaData,
              let cask = await caskData else { return nil }

        return await Task.detached(priority: .userInitiated) {
            parse(formulaData: formula, caskData: cask)
        }.value
    }

    static func parse(formulaData: Data, caskData: Data) -> BrewTapDiscoverySnapshot? {
        guard let formula = try? JSONDecoder().decode(RawAnalytics.self, from: formulaData),
              let cask = try? JSONDecoder().decode(RawAnalytics.self, from: caskData) else {
            return nil
        }

        var accumulators: [String: Accumulator] = [:]
        ingest(formula.items, kind: .formula, into: &accumulators)
        ingest(cask.items, kind: .cask, into: &accumulators)

        let taps = accumulators.compactMap { name, accumulator -> BrewDiscoveredTap? in
            let packageCount = accumulator.formulaNames.count + accumulator.caskNames.count
            guard packageCount > 0 else { return nil }

            let topPackages = accumulator.packageDownloads
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
                }
                .prefix(3)
                .map(\.key)

            return BrewDiscoveredTap(
                name: name,
                downloads: accumulator.downloads,
                formulaCount: accumulator.formulaNames.count,
                caskCount: accumulator.caskNames.count,
                topPackages: Array(topPackages)
            )
        }
        .sorted { lhs, rhs in
            if lhs.downloads != rhs.downloads { return lhs.downloads > rhs.downloads }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        guard !taps.isEmpty else { return nil }
        return BrewTapDiscoverySnapshot(
            version: BrewTapDiscoverySnapshot.currentVersion,
            fetchedAt: Date(),
            taps: taps
        )
    }

    private static func ingest(
        _ items: [RawAnalytics.Item],
        kind: BrewPackageKind,
        into accumulators: inout [String: Accumulator]
    ) {
        for item in items {
            guard let fullName = item.formula ?? item.cask else { continue }
            let parts = fullName.split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count >= 3 else { continue }

            let tap = "\(parts[0])/\(parts[1])"
            guard !isOfficial(tap) else { continue }

            let name = parts.dropFirst(2).joined(separator: "/")
            let downloads = Int((item.count ?? "").replacingOccurrences(of: ",", with: "")) ?? 0

            var accumulator = accumulators[tap] ?? Accumulator()
            accumulator.downloads += downloads
            if kind == .formula {
                accumulator.formulaNames.insert(name)
            } else {
                accumulator.caskNames.insert(name)
            }
            accumulator.packageDownloads[name, default: 0] += downloads
            accumulators[tap] = accumulator
        }
    }

    private static func isOfficial(_ tap: String) -> Bool {
        let lowercased = tap.lowercased()
        return lowercased == "homebrew/core"
            || lowercased == "homebrew/cask"
            || lowercased.hasPrefix("homebrew/")
    }

    private static func write(_ snapshot: BrewTapDiscoverySnapshot) {
        do {
            try FileManager.default.createDirectory(
                at: BrewCatalogService.cacheDirectory,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(snapshot).write(to: cacheFileURL, options: .atomic)
        } catch {
            // 缓存失败不影响本次展示。
        }
    }

    // MARK: - 原始 JSON

    private struct RawAnalytics: Decodable {
        let items: [Item]

        struct Item: Decodable {
            let formula: String?
            let cask: String?
            let count: String?
        }
    }

    private struct Accumulator {
        var downloads = 0
        var formulaNames = Set<String>()
        var caskNames = Set<String>()
        var packageDownloads: [String: Int] = [:]
    }
}
