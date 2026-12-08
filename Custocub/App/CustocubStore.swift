import AppKit
import Foundation

/// 触发应用扫描的来源。回到应用时只做低频自动刷新，显式操作立即执行。
enum AppScanTrigger {
    case launch
    case user
    case activation
}

enum SidebarSelection: Hashable {
    case newlyInstalled
    case updated
    case uninstalled
    case insights
    case sizeMap
    case own
    case gallery
    case favorites
    case collection(UUID)
    case brew
    case brewSnapshots
    case snapshots
    case source(AppSource?)
    case snapshot(UUID)
}

enum AppTypeFilter: String, CaseIterable, Identifiable {
    case all
    case system
    case thirdParty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: L.t("全部类型")
        case .system: L.t("系统应用")
        case .thirdParty: L.t("第三方应用")
        }
    }

    func matches(_ app: AppRecord) -> Bool {
        switch self {
        case .all: true
        case .system: app.isSystemApp
        case .thirdParty: !app.isSystemApp
        }
    }
}

struct SelectedAppContext {
    let app: AppRecord
    let galleryItem: GalleryItem?
    let snapshot: AppSnapshot?
    /// 「已更新」列表里，这个应用在最近快照中的旧版本号。
    var previousVersion: String? = nil
    var previousBuild: String? = nil
    /// 「已更新」列表里，安装来源发生变化时最近快照中的旧来源。
    var previousSource: AppSource? = nil
}

/// 侧边栏计数缓存：启动时先用上一次扫描的结果完整显示，
/// 等新扫描完成后再替换为实时数据。
private struct SidebarCache: Codable {
    var installedCount: Int
    var ownAppCount: Int
    var ownManualCount: Int?
    var galleryCount: Int
    var uninstalledCount: Int
    var sourceCounts: [String: Int]
    var steamLibraryCount: Int?
    var lastScanAt: Date
    var systemCount: Int?
    var thirdPartyCount: Int?
    var totalSizeBytes: Int64?
}

@MainActor
final class CustocubStore: ObservableObject {
    @Published private(set) var apps: [AppRecord] = [] {
        didSet {
            // 只有应用身份（路径 / Bundle ID）变化时才失效缓存；
            // 后台补体积会频繁更新 apps，不应反复清空图标历史缓存。
            let identityChanged = oldValue.count != apps.count
                || zip(oldValue, apps).contains {
                    $0.path != $1.path || $0.bundleIdentifier != $1.bundleIdentifier
                }
            if identityChanged {
                invalidateIdentityCaches()
            }
            latestMatchesCache = nil
        }
    }
    @Published private(set) var steamLibraryApps: [AppRecord] = []
    @Published private(set) var snapshots: [AppSnapshot] = [] {
        didSet {
            historicalMatches.removeAll()
            latestMatchesCache = nil
            iconHistoryCache.removeAllObjects()
            iconHistoryCountCache.removeAll()
            duplicateBundleCache = nil
            if let id = gallerySnapshotID, !snapshots.contains(where: { $0.id == id }) {
                gallerySnapshotID = nil
            }
        }
    }
    @Published private(set) var isLoadingSnapshots = true
    @Published private(set) var unreadableSnapshotFiles: [String] = []
    private var snapshotLoadTask: Task<Void, Never>?
    @Published private(set) var isImportingSnapshots = false
    /// 图标历史保留少量最近使用的压缩 PNG，避免浏览档案时持续积累。
    private static let iconHistoryCostLimit = 4 * 1024 * 1024
    private final class CachedIconHistory {
        let entries: [AppIconHistoryEntry]

        init(_ entries: [AppIconHistoryEntry]) {
            self.entries = entries
        }
    }
    private let iconHistoryCache: NSCache<NSString, CachedIconHistory> = {
        let cache = NSCache<NSString, CachedIconHistory>()
        cache.countLimit = 64
        cache.totalCostLimit = iconHistoryCostLimit
        return cache
    }()
    /// 只记录图标版本数量的轻量缓存。卡片和洞察页只需要知道
    /// “是否有多个图标版本”，不应该为此把历史 PNG 全部读进内存。
    private var iconHistoryCountCache: [String: Int] = [:]
    /// 同一 Bundle ID 同时出现在多份应用里时，用路径区分这些变体。
    private var duplicateBundleCache: Set<String>?
    private var historicalMatches: [HistoryPair: [String: AppRecord]] = [:]
    private var latestMatchesCache: AppChange.Matches?

    private struct HistoryPair: Hashable {
        let older: UUID
        let newer: UUID
    }
    @Published var sidebarSelection: SidebarSelection? = .source(nil)
    @Published var selectedAppID: String?
    /// 「全部快照」页面里当前浏览的快照。
    @Published var browserSnapshotID: UUID?
    /// 列表和详情中显示哪种应用名称（本地化 / 原始 / 文件名）。
    @Published var appNameStyle: AppNameStyle = AppNameStyle.preferred {
        didSet {
            guard oldValue != appNameStyle else { return }
            UserDefaults.standard.set(appNameStyle.rawValue, forKey: AppPreferenceKey.appNameStyle)
        }
    }

    @Published private(set) var isScanning = false
    @Published private(set) var computesAppSizes: Bool = {
        let key = AppPreferenceKey.computeSizes
        let defaults = UserDefaults.standard
        return defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }()
    @Published private(set) var detectsSteamGames: Bool = {
        let key = AppPreferenceKey.detectSteamGames
        let defaults = UserDefaults.standard
        return defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }()
    @Published private(set) var isEnriching = false
    @Published private(set) var isSavingSnapshot = false
    /// 快照保存成功后的短暂提示，页面内直接展示，避免只看侧边栏状态。
    @Published private(set) var snapshotSavedMessage: String?
    private var snapshotSavedMessageTask: Task<Void, Never>?
    @Published private(set) var enrichmentDone = 0
    @Published private(set) var enrichmentTotal = 0
    @Published private(set) var lastScanAt: Date?
    @Published private(set) var hasScanned = false
    @Published private(set) var unreadableScanPaths: [String] = []
    @Published private(set) var unreadableSteamLibraryPaths: [String] = []
    @Published private(set) var scanRoots = AppScanner.roots

    @Published var errorMessage: String?
    @Published var statusMessage = ""

    @Published var searchText = ""
    /// 结果集突然变大时递增，让 SwiftUI Table 整体重建。
    ///
    /// 逐行插入数百行时，Table 会反复搬运可见行，单次清空搜索可能卡住数秒；
    /// 换成重建表格只需要一次固定的布局开销。
    @Published private(set) var listGeneration = 0
    @Published var sourceFilter: AppSource?
    @Published var platformFilter: AppPlatform?
    @Published var typeFilter: AppTypeFilter = .all
    /// 展示框专用筛选，支持多选。空集合表示「全部」。
    @Published var gallerySourceFilters: Set<AppSource> = []
    @Published var galleryPlatformFilters: Set<AppPlatform> = []
    @Published var galleryTypeFilters: Set<AppTypeFilter> = []
    @Published var galleryStatusFilters: Set<GalleryItem.Status> = []
    /// 展示框时间机器：nil 表示今天，否则查看指定历史快照。
    @Published var gallerySnapshotID: UUID?
    @Published private(set) var collections: [AppCollection] = []
    @Published private(set) var favoriteKeys: Set<String> = []
    /// 旧版本把收藏/合集按 Bundle ID 保存；首次扫描完成后迁移为路径身份。
    private var needsCollectionsMigration = false

    private let repository: SnapshotRepository
    private let scanner: AppScanner
    private var sizeCache: SizeCache
    private var enrichmentTask: Task<Void, Never>?
    private var iconPrefetchTask: Task<Void, Never>?
    private var enrichmentToken = UUID()
    private let liveSnapshotID = UUID()
    private var cachedSidebar: SidebarCache?

    private static let sidebarCacheKey = "sidebarCache.v7"

    init(
        repository: SnapshotRepository = SnapshotRepository(),
        scanner: AppScanner = AppScanner(),
        sizeCache: SizeCache = SizeCache.load()
    ) {
        self.repository = repository
        self.scanner = scanner
        self.sizeCache = sizeCache
        loadSidebarCache()
        loadCollections()
        snapshotLoadTask = Task { [weak self] in
            await self?.loadSnapshots()
        }
    }


    // MARK: - Derived data

    /// 当前界面语言下，按显示偏好取应用名称。
    func displayName(for app: AppRecord) -> String {
        app.name(for: appNameStyle, language: AppLanguage.current.effectiveLanguageCode)
    }

    var activeSelection: SidebarSelection {
        sidebarSelection ?? .source(nil)
    }

    /// 当前页面的选中项是否依赖实时扫描结果。刷新后只有这些页面
    /// 需要校验并清除已经不存在的选择；已卸载列表、历史快照和展示框
    /// 时间机器里的应用本来就不在当前扫描结果中，不能一律清空。
    private var selectionDependsOnLiveApps: Bool {
        switch activeSelection {
        case .own, .source, .newlyInstalled, .updated, .sizeMap:
            return true
        case .gallery, .favorites, .collection:
            // 展示框里可能选中已卸载的历史应用，刷新扫描结果时不能清掉。
            return false
        case .uninstalled, .insights, .brew, .brewSnapshots, .snapshots, .snapshot:
            return false
        }
    }

    /// 扫描完成前使用上一次的侧边栏计数，避免列表逐步刷新。
    private var usesCachedSidebar: Bool {
        !hasScanned && cachedSidebar != nil
    }

    var installedCount: Int {
        if usesCachedSidebar, let cachedSidebar { return cachedSidebar.installedCount }
        return apps.count
    }

    var installedListApps: [AppRecord] {
        guard activeSelection == .source(.steam) else { return apps }
        return apps.filter { $0.source == .steam || $0.managerSource == .steam } + steamLibraryApps
    }

    var steamCategoryCount: Int {
        sourceCounts[.steam, default: 0]
    }

    func isSteamLibraryOnly(_ app: AppRecord) -> Bool {
        app.isSteamLibrary == true
    }
    var systemCount: Int {
        if usesCachedSidebar, let cachedSidebar, let cached = cachedSidebar.systemCount {
            return cached
        }
        return apps.count { $0.isSystemApp }
    }
    var thirdPartyCount: Int {
        if usesCachedSidebar, let cachedSidebar, let cached = cachedSidebar.thirdPartyCount {
            return cached
        }
        return apps.count { !$0.isSystemApp }
    }
    var ownAppCount: Int {
        if usesCachedSidebar, let cachedSidebar { return cachedSidebar.ownAppCount }
        return apps.count { $0.isOwn }
    }

    /// 开发者的应用计入来源统计的数量：只统计仍然属于「手动安装」的项，
    /// Homebrew、App Store 等真实来源优先，避免重复计数。
    var ownManualCount: Int {
        if usesCachedSidebar, let cachedSidebar {
            return cachedSidebar.ownManualCount ?? cachedSidebar.ownAppCount
        }
        return apps.count { $0.isOwn && $0.source == .manual }
    }

    /// 当前浏览的来源分类中，某个应用是否是额外插入的管理工具节点。
    func isManagerNode(_ app: AppRecord) -> Bool {
        guard let managerSource = app.managerSource else { return false }
        return sourceFilter == managerSource && app.source != managerSource
    }

    /// 侧边栏「展示框」计数；扫描前使用缓存值。
    var sidebarGalleryCount: Int {
        if usesCachedSidebar, let cachedSidebar { return cachedSidebar.galleryCount }
        return galleryItems.count
    }

    var ownTotalSizeText: String {
        let ownApps = apps.filter(\.isOwn)
        if isEnriching && ownApps.contains(where: \.needsSizeMeasurement) {
            return L.t("计算中…")
        }
        return AppRecord.totalSizeText(for: ownApps)
    }

    var sourceCounts: [AppSource: Int] {
        if usesCachedSidebar, let cachedSidebar {
            var counts: [AppSource: Int] = [:]
            for (rawValue, count) in cachedSidebar.sourceCounts {
                if let source = AppSource(rawValue: rawValue) {
                    counts[source] = count
                }
            }
            return counts
        }
        var counts = Dictionary(grouping: apps, by: \.source).mapValues(\.count)
        // 开启「开发者的应用」时，手动安装的开发者应用从「手动安装」
        // 中分离出来单独统计；关闭后仍按真实来源计入手动安装。
        let showsDeveloperApps = UserDefaults.standard
            .object(forKey: AppPreferenceKey.showDeveloperApps) as? Bool ?? true
        counts[.manual] = apps.count {
            $0.source == .manual && !(showsDeveloperApps && $0.isOwn)
        }
        return counts
    }

    var totalSize: Int64 {
        if usesCachedSidebar, let cachedSidebar, let cached = cachedSidebar.totalSizeBytes {
            return cached
        }
        return apps.compactMap(\.inventorySizeInBytes).reduce(0, +)
    }

    var totalSizeText: String {
        if usesCachedSidebar, let cachedSidebar {
            if let cached = cachedSidebar.totalSizeBytes {
                return cached.formatted(.byteCount(style: .file))
            }
            return L.t("未知")
        }
        if isEnriching && apps.contains(where: \.needsSizeMeasurement) {
            return L.t("计算中…")
        }
        return AppRecord.totalSizeText(for: apps)
    }

    var liveSnapshot: AppSnapshot? {
        guard hasScanned else { return nil }
        var snapshot = AppSnapshot(
            id: liveSnapshotID,
            name: L.t("当前状态"),
            createdAt: lastScanAt ?? Date(),
            apps: apps
        )
        snapshot.unreadableScanPaths = unreadableScanPaths
        snapshot.scanRoots = scanRoots
        return snapshot
    }

    var comparisonSnapshots: [AppSnapshot] {
        var result: [AppSnapshot] = []
        if let liveSnapshot { result.append(liveSnapshot) }
        result.append(contentsOf: snapshots)
        return result
    }

    /// 用于判断比较视图里的一侧是否来自「当前状态」。
    func isLiveSnapshot(_ snapshot: AppSnapshot?) -> Bool {
        snapshot?.id == liveSnapshotID
    }

    var selectedSnapshot: AppSnapshot? {
        switch activeSelection {
        case .snapshot(let id):
            return snapshots.first { $0.id == id }
        case .snapshots:
            guard let browserSnapshotID else { return nil }
            return snapshots.first { $0.id == browserSnapshotID }
        default:
            return nil
        }
    }

    var selectedAppContext: SelectedAppContext? {
        guard let selectedAppID else { return nil }

        switch activeSelection {
        case .own, .source, .sizeMap:
            guard let app = installedListApps.first(where: { $0.id == selectedAppID }) else { return nil }
            return SelectedAppContext(app: app, galleryItem: nil, snapshot: nil)

        case .newlyInstalled:
            guard let app = newlyInstalledApps.first(where: { $0.id == selectedAppID }) else { return nil }
            return SelectedAppContext(app: app, galleryItem: nil, snapshot: nil)

        case .updated:
            guard let app = updatedApps.first(where: { $0.id == selectedAppID }) else { return nil }
            let old = latestAppMatches?.previousByPath[app.path]
            return SelectedAppContext(
                app: app,
                galleryItem: nil,
                snapshot: nil,
                previousVersion: old.flatMap { normalized($0.version) != normalized(app.version) ? $0.displayVersion : nil },
                previousBuild: old.flatMap { normalized($0.build) != normalized(app.build) ? ($0.build ?? L.t("未知")) : nil },
                previousSource: old.flatMap { app.hasSourceChange(from: $0) ? $0.source : nil }
            )

        case .uninstalled:
            guard let snapshot = latestSnapshot,
                  let app = snapshot.apps.first(where: { $0.id == selectedAppID }) else { return nil }
            return SelectedAppContext(app: app, galleryItem: nil, snapshot: snapshot)

        case .insights:
            return nil

        case .brew, .brewSnapshots:
            return nil

        case .gallery, .favorites, .collection:
            if let item = galleryScopedItems.first(where: { $0.app.id == selectedAppID }) {
                return SelectedAppContext(app: item.app, galleryItem: item, snapshot: nil)
            }
            guard gallerySnapshot == nil,
                  let app = apps.first(where: { $0.id == selectedAppID }) else { return nil }
            return SelectedAppContext(app: app, galleryItem: nil, snapshot: nil)

        case .snapshot(let id):
            guard let snapshot = snapshots.first(where: { $0.id == id }),
                  let app = snapshot.apps.first(where: { $0.id == selectedAppID }) else {
                return nil
            }
            return SelectedAppContext(app: app, galleryItem: nil, snapshot: snapshot)

        case .snapshots:
            guard let snapshot = selectedSnapshot,
                  let app = snapshot.apps.first(where: { $0.id == selectedAppID }) else {
                return nil
            }
            return SelectedAppContext(app: app, galleryItem: nil, snapshot: snapshot)
        }
    }

    /// 实时应用 + 历史快照中出现过、但当前已不存在的应用。
    var galleryItems: [GalleryItem] {
        var items: [GalleryItem] = []

        for app in apps {
            items.append(GalleryItem(
                id: app.path,
                app: app,
                status: .installed,
                lastSeenAt: lastScanAt,
                snapshotName: nil
            ))
        }

        var seenHistoricalKeys = Set<String>()
        var seenPaths = Set(apps.map(\.path) + steamLibraryApps.map(\.path))

        for snapshot in snapshots {
            let installedPaths = Set(previousAppsForLiveHistory(in: snapshot).values.map(\.path))
            for app in snapshot.apps {
                let key = comparisonKey(for: app)
                guard !installedPaths.contains(app.path), !seenPaths.contains(app.path) else { continue }
                guard seenHistoricalKeys.insert(key).inserted else { continue }
                seenPaths.insert(app.path)

                items.append(GalleryItem(
                    id: app.path,
                    app: app,
                    status: missingAppStatus(app),
                    lastSeenAt: snapshot.createdAt,
                    snapshotName: snapshot.name
                ))
            }
        }

        return items.sorted {
            if $0.isInstalled != $1.isInstalled {
                return $0.isInstalled
            }
            return displayName(for: $0.app).localizedStandardCompare(displayName(for: $1.app)) == .orderedAscending
        }
    }

    /// 时间机器当前选中的历史快照。
    var gallerySnapshot: AppSnapshot? {
        guard let gallerySnapshotID else { return nil }
        return snapshots.first { $0.id == gallerySnapshotID }
    }

    /// 展示框实际显示的内容：今天或某个历史快照。
    var galleryDisplayItems: [GalleryItem] {
        guard let snapshot = gallerySnapshot else { return galleryItems }

        let liveByOldPath = Dictionary(
            previousAppsForLiveHistory(in: snapshot).map { ($0.value.path, $0.key) },
            uniquingKeysWith: { first, _ in first }
        )
        return snapshot.apps.map { app in
            GalleryItem(
                id: app.path,
                app: app,
                status: liveByOldPath[app.path] != nil ? .installed : missingAppStatus(app),
                lastSeenAt: snapshot.createdAt,
                snapshotName: snapshot.name,
                currentPath: liveByOldPath[app.path]
            )
        }
        .sorted {
            if $0.isInstalled != $1.isInstalled {
                return $0.isInstalled
            }
            return displayName(for: $0.app).localizedStandardCompare(displayName(for: $1.app)) == .orderedAscending
        }
    }

    private func missingAppStatus(_ app: AppRecord) -> GalleryItem.Status {
        if !hasScanned || !unreadableScanPaths.isEmpty || !AppScanner.covers(path: app.path, roots: scanRoots)
            || isSteamLibraryOnly(app)
            || app.isInstalled || FileManager.default.fileExists(atPath: app.resolvedPath) {
            return .unverified
        }
        return .uninstalled
    }

    /// 展示框当前作用域内的应用：展示框、收藏或某个合集。
    var galleryScopedItems: [GalleryItem] {
        let items = galleryDisplayItems
        switch activeSelection {
        case .favorites:
            return (items + currentSteamLibraryCollectionItems).filter { isFavorite($0.app) }
        case .collection(let id):
            guard let collection = collection(id) else { return [] }
            return (items + currentSteamLibraryCollectionItems).filter {
                collectionContains(collection.appKeys, app: $0.app)
            }
        default:
            return items
        }
    }

    private var currentSteamLibraryCollectionItems: [GalleryItem] {
        gallerySnapshotID == nil ? steamLibraryCollectionItems : []
    }

    private var steamLibraryCollectionItems: [GalleryItem] {
        steamLibraryApps.map {
            GalleryItem(id: $0.id, app: $0, status: .installed, lastSeenAt: lastScanAt, snapshotName: nil)
        }
    }

    var isGalleryFavorites: Bool {
        if case .favorites = activeSelection { return true }
        return false
    }

    var galleryActiveCollection: AppCollection? {
        guard case .collection(let id) = activeSelection else { return nil }
        return collection(id)
    }

    var galleryScopeTitle: String {
        if isGalleryFavorites { return L.t("收藏") }
        if let collection = galleryActiveCollection { return collection.name }
        return L.t("展示框")
    }

    var galleryScopeHelp: String {
        if isGalleryFavorites { return L.t("收藏的应用") }
        if galleryActiveCollection != nil { return L.t("自定义合集") }
        return L.t("像收藏柜一样浏览所有软件，包括已经卸载、但仍保存在历史快照中的应用。")
    }

    // MARK: - 收藏与合集

    /// 收藏/合集使用应用安装路径作为身份。同一个 Bundle ID 的多份应用
    /// （例如正式版和 RC 版）因此可以分别收藏、分别加入合集。
    func collectionKey(for app: AppRecord) -> String {
        Self.pathIdentityPrefix + app.path
    }

    private static let pathIdentityPrefix = "path:"

    private func collectionContains(_ keys: Set<String>, app: AppRecord) -> Bool {
        if keys.contains(collectionKey(for: app)) { return true }
        guard needsCollectionsMigration else { return false }
        // 迁移前的旧数据：Bundle ID 或裸路径。
        if keys.contains(app.path) { return true }
        if let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
           keys.contains(bundleID) {
            return true
        }
        return false
    }

    func isFavorite(_ app: AppRecord) -> Bool {
        collectionContains(favoriteKeys, app: app)
    }

    func toggleFavorite(_ app: AppRecord) {
        migrateCollectionsIfNeeded()
        let key = collectionKey(for: app)
        if favoriteKeys.contains(key) {
            favoriteKeys.remove(key)
        } else {
            favoriteKeys.insert(key)
        }
        saveCollections()
    }

    var favoriteCount: Int { (galleryItems + steamLibraryCollectionItems).count { isFavorite($0.app) } }

    @discardableResult
    func createCollection(named name: String, containing app: AppRecord? = nil) -> UUID {
        var trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            trimmed = L.t("新合集")
        }

        var collection = AppCollection(name: trimmed)
        if let app {
            collection.appKeys.insert(collectionKey(for: app))
        }
        collections.append(collection)
        saveCollections()
        return collection.id
    }

    func renameCollection(id: UUID, name: String) {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        collections[index].name = trimmed
        saveCollections()
    }

    func deleteCollection(id: UUID) {
        collections.removeAll { $0.id == id }
        if case .collection(let selectedID) = activeSelection, selectedID == id {
            sidebarSelection = .gallery
            selectedAppID = nil
        }
        saveCollections()
    }

    func add(_ app: AppRecord, toCollection id: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        migrateCollectionsIfNeeded()
        collections[index].appKeys.insert(collectionKey(for: app))
        saveCollections()
    }

    func remove(_ app: AppRecord, fromCollection id: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        migrateCollectionsIfNeeded()
        collections[index].appKeys.remove(collectionKey(for: app))
        saveCollections()
    }

    func collection(_ id: UUID) -> AppCollection? {
        collections.first { $0.id == id }
    }

    func isInCollection(_ app: AppRecord, collectionID: UUID) -> Bool {
        guard let collection = collection(collectionID) else { return false }
        return collectionContains(collection.appKeys, app: app)
    }

    /// 指定应用所属的合集，用于列表里的归属提示。
    func collections(containing app: AppRecord) -> [AppCollection] {
        collections.filter { collectionContains($0.appKeys, app: app) }
    }

    func collectionItems(_ collection: AppCollection, from items: [GalleryItem]) -> [GalleryItem] {
        items.filter { collectionContains(collection.appKeys, app: $0.app) }
    }

    /// 侧边栏合集徽章：按实际能展示的应用计数。
    func collectionItemCount(_ collection: AppCollection) -> Int {
        (galleryItems + steamLibraryCollectionItems).count { collectionContains(collection.appKeys, app: $0.app) }
    }

    private static var collectionsFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appendingPathComponent("Custocub", isDirectory: true)
            .appendingPathComponent("collections.json")
    }

    private struct CollectionsDocument: Codable {
        /// 2 = 使用路径身份；旧文件没有这个字段。
        var version: Int? = nil
        var favorites: Set<String> = []
        var collections: [AppCollection] = []
    }

    private func loadCollections() {
        guard let data = try? Data(contentsOf: Self.collectionsFileURL),
              let document = try? JSONDecoder().decode(CollectionsDocument.self, from: data) else {
            return
        }
        favoriteKeys = document.favorites
        collections = document.collections
        needsCollectionsMigration = (document.version ?? 1) < 2
    }

    /// 把旧的 Bundle ID / 裸路径键迁移为 "path:<安装路径>"。
    /// 同一 Bundle ID 的多个变体会各自获得一个键，之后可以独立收藏和移出。
    private func migrateCollectionsIfNeeded() {
        guard needsCollectionsMigration, hasScanned, !isLoadingSnapshots else { return }

        var livePathsByBundle: [String: Set<String>] = [:]
        for app in apps {
            guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { continue }
            livePathsByBundle[bundleID, default: []].insert(app.path)
        }

        var newestSnapshotPathsByBundle: [String: Set<String>] = [:]
        for snapshot in snapshots {
            var pathsByBundle: [String: Set<String>] = [:]
            for app in snapshot.apps {
                guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { continue }
                pathsByBundle[bundleID, default: []].insert(app.path)
            }
            for (bundleID, paths) in pathsByBundle
            where newestSnapshotPathsByBundle[bundleID] == nil {
                newestSnapshotPathsByBundle[bundleID] = paths
            }
        }

        var mapping: [String: [String]] = [:]
        let legacyKeys = favoriteKeys.union(collections.flatMap { $0.appKeys })
        for key in legacyKeys where !key.hasPrefix(Self.pathIdentityPrefix) {
            if duplicateBundleIDs.contains(key) {
                // 变体：迁移到所有已知路径，保持迁移前的收藏状态。
                let paths = (livePathsByBundle[key] ?? [])
                    .union(newestSnapshotPathsByBundle[key] ?? [])
                if !paths.isEmpty {
                    mapping[key] = paths.map { Self.pathIdentityPrefix + $0 }
                }
            } else if let livePath = livePathsByBundle[key]?.first {
                mapping[key] = [Self.pathIdentityPrefix + livePath]
            } else if let snapshotPath = newestSnapshotPathsByBundle[key]?.first {
                mapping[key] = [Self.pathIdentityPrefix + snapshotPath]
            } else if key.hasPrefix("/") || key.hasPrefix("~") {
                mapping[key] = [Self.pathIdentityPrefix + key]
            }
        }

        favoriteKeys = Set(favoriteKeys.flatMap { mapping[$0] ?? [$0] })
        for index in collections.indices {
            collections[index].appKeys = Set(
                collections[index].appKeys.flatMap { mapping[$0] ?? [$0] }
            )
        }
        needsCollectionsMigration = false
        saveCollections()
    }

    private func saveCollections() {
        do {
            let url = Self.collectionsFileURL
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let document = CollectionsDocument(
                version: 2,
                favorites: favoriteKeys,
                collections: collections
            )
            let data = try JSONEncoder().encode(document)
            try data.write(to: url, options: .atomic)
        } catch {
            // 收藏数据写入失败不应影响浏览。
        }
    }

    var uninstalledCount: Int {
        if usesCachedSidebar, let cachedSidebar { return cachedSidebar.uninstalledCount }
        guard hasScanned else { return 0 }
        return galleryItems.count { $0.status == .uninstalled }
    }

    // MARK: - 与最近快照对比

    /// 最近一次本机快照。导入记录仍可在快照对比中手动选择。
    var latestSnapshot: AppSnapshot? {
        let hostName = Host.current().localizedName ?? "Mac"
        return snapshots.first { snapshot in
            guard snapshot.isImported != true else { return false }
            return snapshot.captureDeviceID.map { $0 == Self.captureDeviceID } ?? (snapshot.hostName == hostName)
        }
    }

    private static let captureDeviceID: UUID = {
        let key = "snapshotCaptureDeviceID"
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: key), let id = UUID(uuidString: value) {
            return id
        }
        let id = UUID()
        defaults.set(id.uuidString, forKey: key)
        return id
    }()

    /// 跨快照匹配同一个应用。
    ///
    /// Bundle ID 唯一时继续用它，这样应用被移动位置也能识别为同一个；
    /// 同一 Bundle ID 同时存在多份（例如正式版和 RC 版）时改用路径，
    /// 把它们当成两个独立的变体。
    private func comparisonKey(for app: AppRecord) -> String {
        if let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
           !duplicateBundleIDs.contains(bundleID) {
            return "id:\(bundleID)"
        }
        return "path:\(app.path)"
    }

    /// 在任意一次扫描或快照中，同一 Bundle ID 对应多个路径时视为变体。
    /// 只比较单个列表内部，避免把「应用被移动过」误判成两个变体。
    private var duplicateBundleIDs: Set<String> {
        if let duplicateBundleCache { return duplicateBundleCache }

        var result = Set<String>()

        func scan(_ list: [AppRecord]) {
            var pathsByBundle: [String: Set<String>] = [:]
            for app in list {
                guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { continue }
                pathsByBundle[bundleID, default: []].insert(app.path)
            }
            result.formUnion(pathsByBundle.filter { $0.value.count > 1 }.keys)
        }

        scan(apps)
        for snapshot in snapshots {
            scan(snapshot.apps)
        }
        duplicateBundleCache = result
        return result
    }

    private func invalidateIdentityCaches() {
        duplicateBundleCache = nil
        iconHistoryCache.removeAllObjects()
        iconHistoryCountCache.removeAll()
    }

    private var latestAppMatches: AppChange.Matches? {
        guard hasScanned, let snapshot = latestSnapshot else { return nil }
        if let latestMatchesCache { return latestMatchesCache }
        let matches = AppChange.match(snapshot.apps, apps)
        latestMatchesCache = matches
        return matches
    }

    /// 最近快照之后新安装的应用：当前有、快照里没有。
    var newlyInstalledApps: [AppRecord] {
        guard let snapshot = latestSnapshot, !snapshot.scanWasIncomplete else { return [] }
        return (latestAppMatches?.added ?? []).filter { snapshot.covers(path: $0.path) }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// 最近快照里记录过、版本或安装来源已经变化、且当前仍在的应用。
    var updatedApps: [AppRecord] {
        guard let previous = latestAppMatches?.previousByPath else { return [] }
        return apps.filter { app in
            guard let old = previous[app.path] else { return false }
            return normalized(old.version) != normalized(app.version)
                || normalized(old.build) != normalized(app.build)
                || app.hasSourceChange(from: old)
        }
    }

    private func previousApps(in older: AppSnapshot, before newer: AppSnapshot) -> [String: AppRecord] {
        let key = HistoryPair(older: older.id, newer: newer.id)
        if let matches = historicalMatches[key] { return matches }
        let matches = AppChange.match(older.apps, newer.apps).previousByPath
        historicalMatches[key] = matches
        return matches
    }

    // Walk captures so a moved variant stays connected when its sibling can be matched by path.
    private func historicalAppearances(for app: AppRecord) -> [(AppSnapshot, AppRecord)] {
        let ordered = snapshots.sorted { $0.createdAt < $1.createdAt }
        let anchor = app.iconSnapshotID.flatMap { id in ordered.firstIndex { $0.id == id } }
        let historicalAnchor = anchor ?? (apps.contains(where: { $0.path == app.path && $0.lastSeenAt == app.lastSeenAt })
            ? nil : ordered.lastIndex { $0.apps.contains(app) })
        var following = app
        var newer = historicalAnchor.map { ordered[$0] }
        var result: [(AppSnapshot, AppRecord)] = []
        if let newer { result.append((newer, app)) }

        for snapshot in ordered.prefix(historicalAnchor ?? ordered.count).reversed() {
            let matches = newer.map { previousApps(in: snapshot, before: $0) }
                ?? previousAppsForLiveHistory(in: snapshot)
            guard let previous = matches[following.path] else { continue }
            result.append((snapshot, previous))
            following = previous
            newer = snapshot
        }
        result.reverse()
        if let anchor = historicalAnchor {
            following = app
            var older = ordered[anchor]
            for snapshot in ordered.dropFirst(anchor + 1) {
                let matches = previousApps(in: older, before: snapshot)
                guard let next = snapshot.apps.first(where: { matches[$0.path]?.path == following.path }) else { continue }
                result.append((snapshot, next))
                following = next
                older = snapshot
            }
        }
        return result
    }

    private func previousAppsForLiveHistory(in snapshot: AppSnapshot) -> [String: AppRecord] {
        // A live scan has a stable identity until the next scan.
        previousApps(in: snapshot, before: AppSnapshot(id: liveSnapshotID, name: "", apps: apps))
    }

    /// 从历史快照中提取图标变化；连续相同的图标只保留第一次出现的快照。
    func iconHistory(for app: AppRecord) -> [AppIconHistoryEntry] {
        let key = "\(app.path)|\(app.bundleIdentifier ?? "")|\(app.iconSnapshotID?.uuidString ?? "")" as NSString
        if let cached = iconHistoryCache.object(forKey: key) {
            return cached.entries
        }

        var entries: [AppIconHistoryEntry] = []
        var lastFingerprint: String?

        for (snapshot, item) in historicalAppearances(for: app) {
            let fingerprint = item.iconFingerprint
                ?? item.iconData.map { SnapshotIconStore.fingerprint(for: $0) }
            guard let fingerprint, !fingerprint.isEmpty else { continue }
            if lastFingerprint == fingerprint { continue }

            let snapshotID = item.iconSnapshotID ?? snapshot.id
            guard let iconData = item.iconData ?? SnapshotIconStore.iconData(
                snapshotID: snapshotID,
                app: item
            ) else { continue }

            entries.append(
                AppIconHistoryEntry(
                    snapshotID: snapshot.id,
                    snapshotName: snapshot.name,
                    capturedAt: snapshot.createdAt,
                    version: item.version,
                    build: item.build,
                    iconData: iconData
                )
            )
            lastFingerprint = fingerprint
        }

        let cost = entries.reduce(0) { $0 + $1.iconData.count }
        if cost <= Self.iconHistoryCostLimit {
            iconHistoryCache.setObject(CachedIconHistory(entries), forKey: key, cost: cost)
        }
        return entries
    }

    /// 快照里是否出现过不止一个图标版本。
    ///
    /// 只比较指纹，不读取侧车 PNG。展示框每张卡片和洞察页都会调用
    /// 这里，如果顺带加载全部历史图标，懒加载就失去意义了。
    func hasIconHistory(for app: AppRecord) -> Bool {
        iconHistoryFingerprintCount(for: app) > 1
    }

    private func iconHistoryFingerprintCount(for app: AppRecord) -> Int {
        let key = "\(app.path)|\(app.bundleIdentifier ?? "")|\(app.iconSnapshotID?.uuidString ?? "")"
        if let cached = iconHistoryCountCache[key] {
            return cached
        }

        var count = 0
        var lastFingerprint: String?
        for (_, item) in historicalAppearances(for: app) {
            let fingerprint = item.iconFingerprint
                ?? item.iconData.map { SnapshotIconStore.fingerprint(for: $0) }
            guard let fingerprint, !fingerprint.isEmpty else { continue }
            if lastFingerprint == fingerprint { continue }
            count += 1
            lastFingerprint = fingerprint
        }

        iconHistoryCountCache[key] = count
        return count
    }

    /// 汇总一个应用在全部历史快照中的档案。
    func appStory(for app: AppRecord) -> AppStory {
        var firstSeen: AppSnapshot?
        var lastSeen: AppSnapshot?
        var appearances = 0
        var versions: [AppStory.VersionEntry] = []
        var sourceChanges: [AppStory.SourceEntry] = []
        var lastVersion: String?
        var lastBuild: String?
        var lastSource: AppSource?

        for (snapshot, item) in historicalAppearances(for: app) {
            appearances += 1
            if firstSeen == nil { firstSeen = snapshot }
            lastSeen = snapshot

            let version = normalized(item.version)
            let build = normalized(item.build)
            if versions.isEmpty || version != lastVersion || build != lastBuild {
                versions.append(
                    AppStory.VersionEntry(
                        snapshotID: snapshot.id,
                        snapshotName: snapshot.name,
                        capturedAt: snapshot.createdAt,
                        version: item.version,
                        build: item.build,
                        source: item.source,
                        sourceDisplayTitle: item.sourceDisplayTitle,
                        sizeInBytes: item.inventorySizeInBytes
                    )
                )
                lastVersion = version
                lastBuild = build
            }

            if item.hasSourceEvidence, item.source != lastSource {
                sourceChanges.append(
                    AppStory.SourceEntry(
                        snapshotID: snapshot.id,
                        snapshotName: snapshot.name,
                        capturedAt: snapshot.createdAt,
                        source: item.source
                    )
                )
                lastSource = item.source
            }
        }

        let referenceApps = snapshots.first { $0.id == app.iconSnapshotID }?.apps
            ?? snapshots.first { $0.apps.contains(app) }?.apps ?? [app]
        let isCurrentlyInstalled = isSteamLibraryOnly(app)
            || AppChange.match(referenceApps, apps).previousByPath.values.contains { $0.path == app.path }

        return AppStory(
            app: app,
            firstSeen: firstSeen,
            lastSeen: lastSeen,
            appearances: appearances,
            totalSnapshots: snapshots.count,
            versions: versions,
            sourceChanges: sourceChanges,
            iconHistory: iconHistory(for: app),
            installationStatus: isCurrentlyInstalled ? .installed : missingAppStatus(app)
        )
    }

    private func normalized(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// 最近快照里记录过、但当前已经没有安装的应用。
    var uninstalledSinceLastSnapshot: [AppRecord] {
        guard unreadableScanPaths.isEmpty else { return [] }
        return (latestAppMatches?.removed ?? [])
            .filter { missingAppStatus($0) == .uninstalled }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    var newlyInstalledCount: Int { newlyInstalledApps.count }
    var updatedCount: Int { updatedApps.count }
    var uninstalledSinceLastSnapshotCount: Int { uninstalledSinceLastSnapshot.count }

    private static func iconSignature(for app: AppRecord) -> String {
        let updated = app.updatedAt?.timeIntervalSince1970 ?? 0
        return "\(app.version ?? "")|\(app.build ?? "")|\(updated)"
    }

    // MARK: - Filtering

    func filteredApps(_ input: [AppRecord], sortOrder: [KeyPathComparator<AppRecord>]) -> [AppRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return input.filter { app in
            let matchesSource = sourceFilter == nil
                || (app.source == sourceFilter && !(sourceFilter == .manual && app.isOwn))
                || (sourceFilter == app.managerSource && app.source != sourceFilter)
            let matchesPlatform = platformFilter == nil || app.platform == platformFilter
            let matchesType = typeFilter.matches(app)
            let matchesOwn = activeSelection != .own || app.isOwn
            // 同时匹配正在显示的名称和原始名称，切换名称风格后仍能搜到。
            let displayedName = displayName(for: app)
            let matchesSearch = query.isEmpty
                || displayedName.localizedCaseInsensitiveContains(query)
                || app.displayName.localizedCaseInsensitiveContains(query)
                || app.bundleIdentifier?.localizedCaseInsensitiveContains(query) == true
                || app.path.localizedCaseInsensitiveContains(query)
                || app.source.title.localizedCaseInsensitiveContains(query)
            return matchesSource && matchesPlatform && matchesType && matchesOwn && matchesSearch
        }
        .sorted(using: sortOrder)
    }

    func filteredGalleryItems(_ input: [GalleryItem]) -> [GalleryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return input.filter { item in
            let matchesStatus = galleryStatusFilters.isEmpty
                || galleryStatusFilters.contains(item.status)
            let matchesSource = gallerySourceFilters.isEmpty
                || gallerySourceFilters.contains { source in
                    (item.app.source == source && !(source == .manual && item.app.isOwn))
                        || (source == item.app.managerSource && item.app.source != source)
                }
            let matchesPlatform = galleryPlatformFilters.isEmpty
                || galleryPlatformFilters.contains(item.app.platform)
            let matchesType = galleryTypeFilters.isEmpty
                || galleryTypeFilters.contains { $0.matches(item.app) }
            let displayedName = displayName(for: item.app)
            let matchesSearch = query.isEmpty
                || displayedName.localizedCaseInsensitiveContains(query)
                || item.app.displayName.localizedCaseInsensitiveContains(query)
                || item.app.bundleIdentifier?.localizedCaseInsensitiveContains(query) == true
                || item.app.path.localizedCaseInsensitiveContains(query)
                || (item.snapshotName?.localizedCaseInsensitiveContains(query) == true)
            return matchesStatus && matchesSource && matchesPlatform && matchesType && matchesSearch
        }
    }

    /// 应用防抖后的搜索词。
    ///
    /// 追加字符会缩小结果集，逐行删除很快；清空、退格或整体改写会一次
    /// 插入大量行，此时递增 `listGeneration` 让表格整体重建。
    func applySearchText(_ text: String) {
        guard text != searchText else { return }
        let previous = searchText
        searchText = text
        if !text.hasPrefix(previous) {
            listGeneration &+= 1
        }
    }

    func resetFilters() {
        if !searchText.isEmpty {
            searchText = ""
            listGeneration &+= 1
        }
        sourceFilter = nil
        platformFilter = nil
        typeFilter = .all
        gallerySourceFilters = []
        galleryPlatformFilters = []
        galleryTypeFilters = []
        galleryStatusFilters = []
    }

    func syncSourceFilterForSelection() {
        switch activeSelection {
        case .source(let source):
            sourceFilter = source
        case .newlyInstalled, .updated, .uninstalled:
            sourceFilter = nil
        default:
            break
        }
    }

    var isSourceSelection: Bool {
        if case .source = activeSelection { return true }
        return false
    }

    // MARK: - Sidebar cache

    private func loadSidebarCache() {
        guard let data = UserDefaults.standard.data(forKey: Self.sidebarCacheKey),
              let cache = try? JSONDecoder().decode(SidebarCache.self, from: data) else {
            return
        }
        cachedSidebar = cache
        if lastScanAt == nil {
            lastScanAt = cache.lastScanAt
        }
    }

    private func saveSidebarCache() {
        guard let lastScanAt else { return }

        let gallery = galleryItems
        // With size calculation off, do not cache an empty total as if it were measured.
        let sizesComplete = computesAppSizes && !apps.contains(where: \.needsSizeMeasurement)
        let cache = SidebarCache(
            installedCount: apps.count,
            ownAppCount: apps.count { $0.isOwn },
            ownManualCount: apps.count { $0.isOwn && $0.source == .manual },
            galleryCount: gallery.count,
            uninstalledCount: gallery.count { $0.status == .uninstalled },
            sourceCounts: Dictionary(uniqueKeysWithValues: sourceCounts
                .map { ($0.key.rawValue, $0.value) }),
            steamLibraryCount: 0,
            lastScanAt: lastScanAt,
            systemCount: apps.count { $0.isSystemApp },
            thirdPartyCount: apps.count { !$0.isSystemApp },
            totalSizeBytes: sizesComplete ? totalSize : nil
        )

        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: Self.sidebarCacheKey)
        }
    }

    // MARK: - Scanning

    /// 回到应用时的自动刷新间隔。频繁切换应用不应反复重扫整份清单。
    private static let activationScanInterval: TimeInterval = 5 * 60

    static func shouldScanOnActivation(lastScanAt: Date?, now: Date = Date()) -> Bool {
        guard let lastScanAt else { return true }
        return now.timeIntervalSince(lastScanAt) >= activationScanInterval
    }

    /// 扫描应用。
    ///
    /// - Parameters:
    ///   - trigger: 启动和显式操作立即扫描；回到应用时最多每五分钟一次。
    ///   - fullRefresh: 按住 ⌥ 点击刷新时使用。重建应用图标，
    ///     如果启用了体积计算，也会清除体积缓存并重新测量。
    func refresh(trigger: AppScanTrigger = .user, fullRefresh: Bool = false) async {
        guard !isScanning, !isSavingSnapshot else { return }
        if trigger == .activation, !Self.shouldScanOnActivation(lastScanAt: lastScanAt) { return }

        isScanning = true
        errorMessage = nil
        statusMessage = fullRefresh ? L.t("正在全量刷新应用…") : L.t("正在扫描应用…")

        stopSizeEnrichment()
        iconPrefetchTask?.cancel()

        if fullRefresh && computesAppSizes {
            sizeCache.removeFile()
            sizeCache = SizeCache(fileURL: SizeCache.defaultFileURL)
        }
        if fullRefresh {
            IconProvider.shared.clearMemoryCache()
        }

        let scan = await scanner.scan(detectSteamGames: detectsSteamGames)
        var scannedApps = scan.apps + scan.steamLibraryApps
        var cacheHits = 0

        for index in scannedApps.indices {
            if let cachedSize = sizeCache.size(for: scannedApps[index]) {
                scannedApps[index].sizeInBytes = cachedSize
                if index < scan.apps.count { cacheHits += 1 }
            }
        }

        // 应用更新后路径不变，但版本 / 构建号 / 修改时间会变化。
        // 在把新列表交给界面之前先清掉这些应用的图标缓存，
        // 否则复用的表格行和内存缓存会继续显示旧图标。
        let previousByPath = Dictionary(
            (apps + steamLibraryApps).map { ($0.path, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let hadScanned = hasScanned
        var iconChanges: [AppRecord] = []
        for app in scannedApps {
            guard let previous = previousByPath[app.path] else {
                // 首次扫描时相信磁盘缓存；之后扫描中新出现或重装的应用
                // 强制重写图标，避免沿用同 Bundle ID 的旧缓存。
                if hadScanned { iconChanges.append(app) }
                continue
            }
            if Self.iconSignature(for: previous) != Self.iconSignature(for: app) {
                iconChanges.append(app)
            }
        }
        if !iconChanges.isEmpty {
            IconProvider.shared.invalidate(apps: iconChanges)
            for app in iconChanges {
                if let bundleID = app.bundleIdentifier, !bundleID.isEmpty {
                    IconDiskCache.remove(bundleID: bundleID)
                }
            }
        }
        let iconChangePaths = Set(iconChanges.map(\.path))

        apps = Array(scannedApps.prefix(scan.apps.count))
        steamLibraryApps = Array(scannedApps.dropFirst(scan.apps.count))
        unreadableScanPaths = scan.unreadablePaths
        unreadableSteamLibraryPaths = scan.unreadableSteamLibraryPaths
        scanRoots = scan.roots
        historicalMatches.removeAll()
        hasScanned = true
        lastScanAt = Date()
        isScanning = false
        migrateCollectionsIfNeeded()
        statusMessage = cacheHits > 0
            ? L.t("已找到 %d 个应用（缓存 %d）", apps.count, cacheHits)
            : L.t("已找到 %d 个应用", apps.count)
        saveSidebarCache()

        let iconApps = scannedApps
        iconPrefetchTask = Task {
            await IconProvider.shared.prefetch(
                apps: iconApps,
                forceDiskRewrite: fullRefresh,
                forcePaths: iconChangePaths
            )
        }

        // 当前筛选的来源如果已经不存在，自动回到全部来源。
        if let sourceFilter, (sourceFilter == .steam ? steamCategoryCount : sourceCounts[sourceFilter, default: 0]) == 0 {
            self.sourceFilter = nil
            // 侧边栏还停在已消失的来源页时，回到已安装列表，
            // 避免出现“来源行仍选中、列表却显示全部应用”的状态。
            if case .source(let selectedSource) = activeSelection, selectedSource == sourceFilter {
                sidebarSelection = .source(nil)
                selectedAppID = nil
            }
        }

        // 关闭 Steam 检测后，侧边栏可能还停在已经消失的 Steam 分类。
        if case .source(let selectedSource) = activeSelection,
           let selectedSource,
           (selectedSource == .steam ? steamCategoryCount : sourceCounts[selectedSource, default: 0]) == 0 {
            sidebarSelection = .source(nil)
            selectedAppID = nil
        }

        // 「开发者的应用」分类只在 3 个及以上匹配应用时显示。
        if activeSelection == .own && ownAppCount <= 2 {
            sidebarSelection = .source(nil)
            selectedAppID = nil
        }

        if let selectedAppID, selectionDependsOnLiveApps,
           !scannedApps.contains(where: { $0.id == selectedAppID }) {
            self.selectedAppID = nil
        }

        beginSizeEnrichment()
    }

    func refreshIfStale() async {
        // 首次扫描由「启动时自动扫描」控制；这里只刷新已经加载过的清单。
        guard hasScanned, !isScanning else { return }
        await refresh(trigger: .activation)
    }

    func clearSizeCacheAndRefresh() async {
        guard computesAppSizes, !isScanning, !isSavingSnapshot else { return }
        sizeCache.removeFile()
        sizeCache = SizeCache(fileURL: SizeCache.defaultFileURL)
        await refresh(trigger: .user)
    }

    func setDetectsSteamGames(_ enabled: Bool) {
        guard enabled != detectsSteamGames, !isSavingSnapshot else { return }
        UserDefaults.standard.set(enabled, forKey: AppPreferenceKey.detectSteamGames)
        detectsSteamGames = enabled
        if hasScanned && !isScanning {
            Task { await refresh(trigger: .user) }
        }
    }

    func setComputesAppSizes(_ enabled: Bool) {
        guard enabled != computesAppSizes, !isSavingSnapshot else { return }
        UserDefaults.standard.set(enabled, forKey: AppPreferenceKey.computeSizes)
        computesAppSizes = enabled

        if enabled {
            if hasScanned && !isScanning { beginSizeEnrichment() }
        } else {
            stopSizeEnrichment()
            if hasScanned && !isScanning { persistSizeCache() }
            if activeSelection == .sizeMap {
                selectedAppID = nil
                sidebarSelection = .source(nil)
                syncSourceFilterForSelection()
            }
        }
    }

    private func stopSizeEnrichment() {
        enrichmentTask?.cancel()
        enrichmentTask = nil
        enrichmentToken = UUID()
        isEnriching = false
    }

    private func beginSizeEnrichment() {
        guard computesAppSizes else {
            persistSizeCache()
            return
        }

        let records = apps + steamLibraryApps
        let pending = records.indices.filter { records[$0].needsSizeMeasurement }
        guard !pending.isEmpty else {
            isEnriching = false
            persistSizeCache()
            return
        }

        enrichmentDone = 0
        enrichmentTotal = pending.count
        isEnriching = true

        let token = enrichmentToken
        let paths = pending.map { records[$0].sizeMeasurementPath }
        enrichmentTask = Task(priority: .utility) { [weak self] in
            await self?.computeSizes(paths: paths, indices: pending, token: token)
        }
    }

    private func computeSizes(paths: [String], indices: [Int], token: UUID) async {
        guard token == enrichmentToken else { return }
        let inventoryCount = apps.count
        var inventoryUpdates: [(index: Int, size: Int64)] = []
        var steamUpdates: [(index: Int, size: Int64)] = []
        var done = 0
        let clock = ContinuousClock()
        var lastUpdate = clock.now

        await measureSizes(at: paths) { index, size in
            guard token == enrichmentToken, !Task.isCancelled else { return }
            if let size {
                let appIndex = indices[index]
                if appIndex < inventoryCount {
                    inventoryUpdates.append((appIndex, size))
                } else {
                    steamUpdates.append((appIndex - inventoryCount, size))
                }
            }
            done += 1

            // 先显示首条结果，之后合并更新，避免测完一个应用就刷新列表。
            let now = clock.now
            guard done == 1 || done == paths.count || done - enrichmentDone >= 12
                    || lastUpdate.duration(to: now) >= .milliseconds(125) else { return }
            if !inventoryUpdates.isEmpty {
                apps = applyingSizes(inventoryUpdates, to: apps)
                inventoryUpdates.removeAll(keepingCapacity: true)
            }
            if !steamUpdates.isEmpty {
                steamLibraryApps = applyingSizes(steamUpdates, to: steamLibraryApps)
                steamUpdates.removeAll(keepingCapacity: true)
            }
            enrichmentDone = done
            lastUpdate = now
        }

        if token == enrichmentToken {
            isEnriching = false
            enrichmentTask = nil
            persistSizeCache()
            // 体积补齐后刷新侧边栏缓存，下次启动可以直接显示总体积。
            saveSidebarCache()
        }
    }

    private func measureSizes(at paths: [String], onResult: (Int, Int64?) -> Void) async {
        await withTaskGroup(of: (Int, Int64?).self) { group in
            // 一个应用测完就补上下一个，慢目录不会拖住同批的其他应用。
            let maxConcurrent = 6
            for (index, path) in paths.enumerated() {
                let completed = index >= maxConcurrent ? await group.next() : nil
                guard group.addTaskUnlessCancelled(operation: {
                    (index, DirectorySize.appBytes(at: URL(fileURLWithPath: path)))
                }) else { return }
                if let (index, size) = completed { onResult(index, size) }
            }
            for await (index, size) in group {
                guard !Task.isCancelled else { break }
                onResult(index, size)
            }
        }
    }

    private func applyingSizes(_ updates: [(index: Int, size: Int64)], to records: [AppRecord]) -> [AppRecord] {
        var records = records
        for (index, size) in updates {
            records[index].sizeInBytes = size
            sizeCache.update(app: records[index], size: size)
        }
        return records
    }

    private func persistSizeCache() {
        // 不完整的扫描不能证明应用已卸载，保留未出现条目的缓存，等完整扫描再清理。
        if hasScanned && unreadableScanPaths.isEmpty && unreadableSteamLibraryPaths.isEmpty {
            sizeCache.prune(validPaths: Set((apps + steamLibraryApps).lazy.map(\.sizeMeasurementPath)))
        }
        sizeCache.save()
    }

    // MARK: - Snapshots

    func saveSnapshot() async {
        guard hasScanned, !isScanning, !isSavingSnapshot, !isImportingSnapshots else { return }
        guard !apps.isEmpty else {
            errorMessage = L.t("当前扫描结果为空，无法保存快照。")
            return
        }

        isSavingSnapshot = true
        snapshotSavedMessageTask?.cancel()
        snapshotSavedMessage = nil
        TerminationCoordinator.shared.beginSave()
        statusMessage = L.t("正在准备快照…")
        defer {
            TerminationCoordinator.shared.endSave()
            isSavingSnapshot = false
        }
        await waitForSnapshots()

        // Homebrew 功能关闭时不读取，避免执行 brew 命令。
        // 与体积计算并行执行，不增加保存快照的等待时间。
        let brewInventoryTask = Task { () -> BrewInventory? in
            guard BrewStore.isEnabledPreference else { return nil }
            return await BrewService.loadInventory()
        }

        let preparedApps = await prepareSnapshotApps()
        let inventory = await brewInventoryTask.value
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var snapshot = AppSnapshot(
            name: formatter.string(from: now),
            createdAt: now,
            apps: preparedApps,
            casks: inventory?.casks.map(BrewCaskRecord.init(from:)) ?? [],
            brewVersion: inventory?.brewVersion
        )
        snapshot.captureDeviceID = Self.captureDeviceID
        snapshot.unreadableScanPaths = unreadableScanPaths
        snapshot.scanRoots = scanRoots
        snapshot.casksCaptured = inventory?.caskListComplete ?? false

        do {
            let captured = snapshot
            let light = try await Task.detached(priority: .userInitiated) { [repository] in
                try repository.save(captured)
            }.value
            snapshots.append(light)
            snapshots.sort { $0.createdAt > $1.createdAt }
            browserSnapshotID = snapshot.id
            sidebarSelection = .snapshots
            selectedAppID = nil
            let message = L.t("已保存快照 · %@ · %d 个应用", snapshot.name, snapshot.appCount)
            statusMessage = message
            announceSnapshotSaved(message)
        } catch {
            errorMessage = L.t("无法保存快照：%@", error.localizedDescription)
        }
    }

    /// 在页面内显示几秒钟的保存成功提示，随后自动消失。
    private func announceSnapshotSaved(_ message: String) {
        snapshotSavedMessageTask?.cancel()
        snapshotSavedMessage = message
        snapshotSavedMessageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.snapshotSavedMessage = nil
        }
    }

    /// 等待体积计算、尝试补测缺失项，并在写入快照前生成图标。
    private func prepareSnapshotApps() async -> [AppRecord] {
        if let enrichmentTask {
            await enrichmentTask.value
        }

        var result = apps
        let indices = result.indices.filter { result[$0].needsSizeMeasurement }

        if !computesAppSizes {
            for index in result.indices { result[index].sizeInBytes = nil }
        } else if !indices.isEmpty {
            let paths = indices.map { result[$0].resolvedPath }
            var updates: [(index: Int, size: Int64)] = []
            await measureSizes(at: paths) { index, size in
                if let size { updates.append((indices[index], size)) }
            }
            if !updates.isEmpty {
                result = applyingSizes(updates, to: result)
                apps = result
                persistSizeCache()
                saveSidebarCache()
            }
        }

        let missingIconPaths = result.filter { $0.iconData == nil }.map(\.path)
        if !missingIconPaths.isEmpty {
            // 快照图标会长期使用（应用卸载后只剩这份数据），
            // 按 192px 保存，足够在 Retina 列表和详情里清晰显示。
            let icons = await IconProvider.renderPNGs(for: missingIconPaths, pixelSize: 192)
            for index in result.indices where result[index].iconData == nil {
                result[index].iconData = icons[result[index].path]
            }
        }

        return result
    }

    func deleteSnapshot(id: UUID) {
        guard !isLoadingSnapshots else { return }
        do {
            // 先删除磁盘文件，成功后再更新界面。否则删除失败时
            // 快照会从列表里消失，重启后又重新出现。
            try repository.delete(id: id)
            snapshots.removeAll { $0.id == id }

            switch activeSelection {
            case .snapshot(let selectedID) where selectedID == id:
                browserSnapshotID = nil
                sidebarSelection = .snapshots
                selectedAppID = nil
            case .snapshots where browserSnapshotID == id:
                browserSnapshotID = nil
                selectedAppID = nil
            default:
                break
            }
            statusMessage = L.t("已删除快照")
        } catch {
            errorMessage = L.t("无法删除快照文件：%@", error.localizedDescription)
        }
    }

    func renameSnapshot(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isLoadingSnapshots, !trimmed.isEmpty,
              let index = snapshots.firstIndex(where: { $0.id == id }) else { return }
        var updated = snapshots[index]
        updated.name = trimmed
        updateSnapshotMetadata(updated, at: index)
    }

    func updateSnapshotNote(id: UUID, note: String) {
        guard !isLoadingSnapshots, let index = snapshots.firstIndex(where: { $0.id == id }) else { return }
        var updated = snapshots[index]
        updated.note = note
        updateSnapshotMetadata(updated, at: index)
    }

    private func updateSnapshotMetadata(_ updated: AppSnapshot, at index: Int) {
        do {
            try repository.updateMetadata(for: updated)
            snapshots[index] = updated
        } catch {
            errorMessage = L.t("无法保存快照：%@", error.localizedDescription)
        }
    }

    func importSnapshots(from url: URL) async {
        guard !isImportingSnapshots, !isSavingSnapshot else { return }
        isImportingSnapshots = true
        TerminationCoordinator.shared.beginSave()
        defer {
            TerminationCoordinator.shared.endSave()
            isImportingSnapshots = false
        }
        await waitForSnapshots()
        do {
            let existingIDs = Set(snapshots.map(\.id))
            let (count, saved) = try await Task.detached(priority: .userInitiated) { [repository] in
                let imported = try repository.decodeImport(from: url)
                let saved = try repository.importNew(imported, excluding: existingIDs)
                return (imported.count, saved)
            }.value
            guard count > 0 else {
                errorMessage = L.t("所选文件中没有可导入的快照。")
                return
            }

            let skipped = count - saved.count
            snapshots.append(contentsOf: saved)
            snapshots.sort { $0.createdAt > $1.createdAt }

            if let first = saved.max(by: { $0.createdAt < $1.createdAt }) {
                browserSnapshotID = first.id
                sidebarSelection = .snapshots
                selectedAppID = nil
            }
            statusMessage = skipped == 0
                ? L.t("已导入 %d 个快照", saved.count)
                : L.t("已导入 %d 个快照，跳过 %d 个重复快照", saved.count, skipped)
        } catch {
            await loadSnapshots()
            errorMessage = L.t("无法导入快照：%@", error.localizedDescription)
        }
    }

    func exportSnapshot(_ snapshot: AppSnapshot, to url: URL) async {
        do {
            try await Task.detached(priority: .userInitiated) { [repository] in
                try repository.export(snapshot, to: url)
            }.value
            statusMessage = L.t("已导出快照 · %@", snapshot.name)
        } catch {
            errorMessage = L.t("无法导出快照：%@", error.localizedDescription)
        }
    }

    // MARK: - Persistence

    func waitForSnapshots() async {
        await snapshotLoadTask?.value
    }

    private func loadSnapshots() async {
        isLoadingSnapshots = true
        defer {
            isLoadingSnapshots = false
            if hasScanned { migrateCollectionsIfNeeded() }
        }
        do {
            let result = try await Task.detached(priority: .userInitiated) { [repository] in
                var result = try repository.loadWithIssues()
                result.snapshots.sort { $0.createdAt > $1.createdAt }
                Self.deduplicateSnapshotIcons(in: &result.snapshots)
                return result
            }.value
            snapshots = result.snapshots
            unreadableSnapshotFiles = result.unreadableFiles.sorted()
        } catch {
            errorMessage = L.t("无法读取快照：%@", error.localizedDescription)
        }
    }

    /// 多个快照里未变化的图标通常是同一份 PNG 数据。JSON 解码会为
    /// 每个快照各生成一份 Data；这里按内容合并成同一个存储，四个快照
    /// 的 40MB 图标数据通常可以降到十几 MB，同时保留 192px 清晰度。
    nonisolated private static func deduplicateSnapshotIcons(in snapshots: inout [AppSnapshot]) {
        guard snapshots.count > 1 else { return }
        var canonical: [Data: Data] = [:]
        canonical.reserveCapacity(1024)

        for snapshotIndex in snapshots.indices {
            for appIndex in snapshots[snapshotIndex].apps.indices {
                guard let data = snapshots[snapshotIndex].apps[appIndex].iconData,
                      !data.isEmpty else { continue }
                if let existing = canonical[data] {
                    snapshots[snapshotIndex].apps[appIndex].iconData = existing
                } else {
                    canonical[data] = data
                }
            }
        }
    }
}
