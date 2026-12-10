import AppKit
import Foundation

/// 命令日志中的一条记录。
struct BrewLogEntry: Identifiable, Sendable {
    enum Level: Sendable {
        case command
        case info
        case success
        case failure
        case output
    }

    let id = UUID()
    var level: Level
    var text: String
    var date: Date = Date()

    var timeText: String {
        date.formatted(date: .omitted, time: .standard)
    }
}

/// Homebrew 管理界面的分区。
enum BrewSection: String, CaseIterable, Identifiable {
    case packages
    case explore
    case latest
    case upgrade
    case taps
    case services
    case cleanup
    case health

    var id: String { rawValue }

    var title: String {
        switch self {
        case .packages: L.t("包")
        case .explore: L.t("探索")
        case .latest: L.t("最新上架")
        case .upgrade: L.t("升级")
        case .taps: L.t("Tap")
        case .services: L.t("服务")
        case .cleanup: L.t("清理")
        case .health: L.t("配置与诊断")
        }
    }

    var symbol: String {
        switch self {
        case .packages: "shippingbox"
        case .explore: "safari"
        case .latest: "sparkles"
        case .upgrade: "arrow.triangle.2.circlepath"
        case .taps: "link.badge.plus"
        case .services: "gearshape.2"
        case .cleanup: "trash"
        case .health: "stethoscope"
        }
    }
}

/// 一条可撤销/可重试的历史命令。
struct BrewCommandHistoryItem: Identifiable, Sendable {
    let id = UUID()
    var title: String
    var commandLine: String
    var arguments: [String]
    var succeeded: Bool
    var date: Date
    var duration: TimeInterval
}

/// 目录加载的当前阶段，用来区分首次下载和后续读取。
enum BrewCatalogLoadPhase: Sendable {
    case firstDownload
    case readingCache
    case updating
}

/// Homebrew 独立管理界面和命令执行的状态中心。
@MainActor
final class BrewStore: ObservableObject {
    @Published private(set) var inventory: BrewInventory?
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false
    /// 是否真正发起过一次清单读取，用于区分「还没开始」和「读取失败」。
    @Published private(set) var hasAttemptedLoad = false
    @Published private(set) var lastLoadedAt: Date?

    @Published private(set) var snapshots: [BrewSnapshot] = []
    @Published private(set) var isLoadingSnapshots = true
    @Published private(set) var unreadableSnapshotFiles: [String] = []
    private var snapshotLoadTask: Task<Void, Never>?
    @Published private(set) var isSavingSnapshot = false
    /// 保存完成后的短暂提示，供 Homebrew 页面就地展示。
    @Published private(set) var snapshotSavedMessage: String?
    private var snapshotSavedMessageTask: Task<Void, Never>?
    /// 最近一次保存成功的快照 ID，界面据此跳到快照页并选中新快照。
    @Published private(set) var lastSavedSnapshotID: UUID?
    /// Homebrew 快照页当前选中的快照。
    @Published var selectedSnapshotID: UUID?

    @Published private(set) var isRunningCommand = false
    @Published var logEntries: [BrewLogEntry] = []
    @Published private(set) var history: [BrewCommandHistoryItem] = []
    @Published var selectedPackageID: String?
    @Published var errorMessage: String?

    /// 清理分析结果（缓存、旧版本、无用依赖等）。
    @Published private(set) var cleanupReport: BrewCleanupReport?
    @Published private(set) var isAnalyzingCleanup = false
    @Published private(set) var lastCleanupAnalyzedAt: Date?
    /// 上次清理释放的空间，用于在界面上反馈结果。
    @Published private(set) var lastCleanupFreedBytes: Int64?

    /// `brew config` 的解析结果。
    @Published private(set) var configInfo: BrewConfigInfo?
    @Published private(set) var isLoadingConfig = false
    private var configTask: Task<Void, Never>?
    /// `brew doctor` 的诊断结果。
    @Published private(set) var doctorReport: BrewDoctorReport?
    @Published private(set) var isRunningDoctor = false
    private var doctorTask: Task<Void, Never>?

    /// 可被 `brew services` 管理的后台服务。
    @Published private(set) var serviceEntries: [BrewServiceInfo] = []
    @Published private(set) var isLoadingServices = false
    @Published private(set) var lastServicesLoadedAt: Date?
    private var servicesTask: Task<Void, Never>?

    @Published var searchText = ""
    @Published var kindFilter: BrewPackageKind?
    @Published var showsOutdatedOnly = false
    @Published var showsPinnedOnly = false
    /// 是否显示「只作为依赖安装」的 formula。默认显示，取消勾选后只看主动安装的包。
    @Published var showsDependencyPackages = true

    @Published var section: BrewSection = .packages

    // MARK: - 探索

    /// Homebrew 全量目录（所有可安装的 Formula 与 Cask，不只是本机已安装的）。
    @Published private(set) var catalog: [BrewCatalogEntry] = []
    /// 三档下载量统计。
    @Published private(set) var popularity: BrewPopularitySnapshot?
    @Published private(set) var isLoadingCatalog = false
    @Published private(set) var isLoadingPopularity = false
    @Published private(set) var hasLoadedCatalog = false
    /// 是否至少尝试过一次读取目录，用于区分「还没开始」和「加载失败」。
    @Published private(set) var hasAttemptedCatalogLoad = false
    @Published private(set) var lastCatalogLoadedAt: Date?
    @Published private(set) var lastPopularityLoadedAt: Date?
    /// 本次目录读取是首次下载、读取缓存还是更新过期缓存。
    @Published private(set) var catalogLoadPhase: BrewCatalogLoadPhase = .readingCache
    /// 是否至少尝试过一次读取下载量统计。
    @Published private(set) var hasAttemptedPopularityLoad = false
    private var catalogTask: Task<Void, Never>?
    private var popularityTask: Task<Void, Never>?

    /// 探索界面的筛选条件。
    @Published var exploreSearchText = ""
    @Published var exploreKindFilter: BrewPackageKind?
    @Published var exploreRange: BrewAnalyticsRange = .month
    @Published var exploreSort: BrewCatalogSort = .popularity
    @Published var exploreLimit: BrewCatalogLimit = .hundred
    /// 探索列表是否显示已安装的包。默认开启。
    @Published var exploreShowsInstalled = true
    /// 是否显示已弃用（deprecated / disabled）的包。
    @Published var exploreShowsDeprecated = true
    /// 探索列表中选中的包。
    @Published var selectedCatalogEntryID: String?

    // MARK: - Tap

    /// 已经通过 `brew tap` 安装到本机的 Tap。
    @Published private(set) var taps: [BrewTapInfo] = []
    @Published private(set) var isLoadingTaps = false
    @Published private(set) var hasLoadedTaps = false
    @Published private(set) var lastTapsLoadedAt: Date?
    /// Tap 列表或操作失败时的提示。
    @Published private(set) var tapError: String?
    /// 当前选中的 Tap。
    @Published var selectedTapName: String?
    /// 每个 Tap 的本地目录，添加后读一次即可反复展示。
    @Published private(set) var tapPackages: [String: [BrewCatalogEntry]] = [:]
    /// 正在读取目录的 Tap 名称。
    @Published private(set) var loadingTapPackageNames: Set<String> = []
    private var tapsTask: Task<Void, Never>?
    private var tapPackageTasks: [String: Task<Void, Never>] = [:]

    /// 通过 Homebrew 安装统计发现的第三方 Tap。
    @Published private(set) var discoveredTaps: [BrewDiscoveredTap] = []
    @Published private(set) var isLoadingDiscoveredTaps = false
    @Published private(set) var hasLoadedDiscoveredTaps = false
    @Published private(set) var tapDiscoveryError: String?
    @Published private(set) var tapDiscoveryFetchedAt: Date?
    private var tapDiscoveryTask: Task<Void, Never>?

    /// 本地目录历史中记录的新上架包，按首次出现时间倒序。
    @Published private(set) var newCatalogEntries: [BrewCatalogEntry] = []
    /// 新增包里属于重命名的包 ID -> 旧名称。
    @Published private(set) var newCatalogRenamedFrom: [String: String] = [:]
    /// 开始记录新上架的时间。
    @Published private(set) var newCatalogStartedAt: Date?
    /// 是否正在读取 Git 历史。
    @Published private(set) var isReadingGitHistory = false
    /// Git 历史读取失败时的提示。
    @Published private(set) var gitHistoryError: String?
    private var newCatalogFirstSeen: [String: Date] = [:]
    private var catalogHistory: BrewCatalogHistory?

    /// 是否启用「最新上架」分区。默认关闭；没有 Git 时不能开启。
    @Published var isLatestAdditionsEnabled: Bool = false {
        didSet {
            guard isLatestAdditionsEnabled != oldValue else { return }

            if isLatestAdditionsEnabled && !BrewGitHistoryService.isAvailable {
                isLatestAdditionsEnabled = false
                return
            }

            UserDefaults.standard.set(
                isLatestAdditionsEnabled,
                forKey: Self.latestEnabledKey
            )

            if isLatestAdditionsEnabled {
                // 目录已经在内存时立即补一次历史，让分区打开后就有内容。
                if !catalog.isEmpty {
                    updateCatalogHistory(with: catalog, at: lastCatalogLoadedAt ?? Date())
                }
            } else {
                if section == .latest {
                    section = .explore
                }
                gitHistoryError = nil
            }
        }
    }

    /// 当前显示的分区。没有 Git 时不提供「最新上架」。
    var visibleSections: [BrewSection] {
        isLatestAdditionsEnabled
            ? BrewSection.allCases
            : BrewSection.allCases.filter { $0 != .latest }
    }

    /// Homebrew 整体开关。默认开启，关闭后不执行任何 brew 命令。
    /// 只影响 Homebrew 管理功能，应用清单中的 Homebrew 来源保持不变。
    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                Task { await refreshVersion() }
            } else {
                deactivate()
            }
        }
    }

    /// 当前升级策略。切换后会重新读取清单，
    /// 让「可更新」数量和升级列表立刻反映新的范围。
    @Published var upgradePolicy: BrewUpgradePolicy {
        didSet {
            guard upgradePolicy != oldValue else { return }
            UserDefaults.standard.set(upgradePolicy.rawValue, forKey: BrewUpgradePolicy.defaultsKey)
            guard isAvailable else { return }
            Task { await load(force: true) }
        }
    }

    /// 启动时解析一次 brew 路径，避免在视图 body 中反复访问文件系统。
    /// 关闭开关时保持路径不变，重新开启可以立刻复用。
    @Published private(set) var executableURL = BrewService.locateExecutable()

    private var runningProcess: BrewProcess?
    private let snapshotRepository = BrewSnapshotRepository()

    private static let enabledKey = "homebrewEnabled"
    private static let latestEnabledKey = "brewLatestAdditionsEnabled"

    /// 读取保存的开关状态，供其他组件在不持有 store 时判断。
    /// 默认开启；用户显式关闭后为 false。
    static var isEnabledPreference: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    init() {
        isEnabled = Self.isEnabledPreference
        upgradePolicy = BrewUpgradePolicy.current

        let latestPreference = UserDefaults.standard
            .object(forKey: Self.latestEnabledKey) as? Bool ?? false
        if latestPreference && BrewGitHistoryService.isAvailable {
            isLatestAdditionsEnabled = true
        } else {
            isLatestAdditionsEnabled = false
            if latestPreference {
                UserDefaults.standard.set(false, forKey: Self.latestEnabledKey)
            }
        }

        catalogHistory = BrewCatalogHistoryStore.load()
        newCatalogStartedAt = catalogHistory?.startedAt
        snapshotLoadTask = Task { [weak self] in
            await self?.loadSnapshots()
        }

    }

    // MARK: - 状态

    /// 是否检测到 Homebrew 可执行文件。
    var isInstalled: Bool { executableURL != nil }

    /// 检测到的 Homebrew 版本。尚未检测时为 nil。
    @Published private(set) var detectedVersion: BrewVersion?

    /// 功能是否可用：开关开启、已安装、且版本满足最低要求。
    var isAvailable: Bool { isEnabled && isInstalled && isVersionSupported }

    /// 用户主动关闭时为 true。
    var isDisabledByUser: Bool { !isEnabled }

    /// 开启开关但本机未安装 Homebrew。
    var isMissingInstallation: Bool { isEnabled && !isInstalled }

    /// 已安装但版本低于最低要求。
    var isVersionUnsupported: Bool {
        isEnabled && isInstalled && detectedVersion != nil && !isVersionSupported
    }

    /// 版本是否满足最低要求。尚未检测完成时先按可用处理，避免闪烁。
    var isVersionSupported: Bool {
        detectedVersion?.isSupported ?? true
    }

    /// 展示用的版本字符串。
    var versionText: String {
        detectedVersion?.description ?? inventory?.brewVersion ?? L.t("未知")
    }

    var executablePath: String {
        executableURL?.path ?? L.t("未找到 Homebrew")
    }

    var formulae: [BrewPackage] { inventory?.formulae ?? [] }
    var casks: [BrewPackage] { inventory?.casks ?? [] }
    var packages: [BrewPackage] { inventory?.all ?? [] }

    var packageCount: Int { inventory?.packageCount ?? 0 }
    var formulaCount: Int { inventory?.formulae.count ?? 0 }
    var caskCount: Int { inventory?.casks.count ?? 0 }
    var outdatedCount: Int { inventory?.outdatedCount ?? 0 }
    var pinnedCount: Int { inventory?.pinnedCount ?? 0 }

    var brewVersion: String {
        detectedVersion?.description ?? inventory?.brewVersion ?? L.t("未知")
    }

    var prefix: String {
        inventory?.prefix ?? L.t("未知")
    }

    var dependencyCount: Int {
        formulae.count(where: \.isDependency)
    }

    // MARK: - 版本检测

    private var versionTask: Task<Void, Never>?
    private var inventoryTask: Task<Void, Never>?
    private var cleanupTask: Task<BrewCleanupReport?, Never>?

    /// 重新检测版本，用于用户升级 Homebrew 后手动刷新。
    func refreshVersion() async {
        guard isEnabled, isInstalled else { return }
        if let versionTask {
            await versionTask.value
            return
        }
        let task = Task {
            let version = await BrewService.runQuiet(arguments: ["--version"], separatesStandardError: true)
            guard !Task.isCancelled, isEnabled else { return }
            detectedVersion = version.result.succeeded ? BrewVersion(output: version.output) : nil
            versionTask = nil
            if isAvailable { await load(force: true) }
        }
        versionTask = task
        await task.value
    }

    /// 当前筛选后的已安装包。
    ///
    /// Homebrew 的清单把 Formula 和 Cask 分成两个数组，直接拼接会让
    /// 所有 Cask 排在末尾。这里按名称混排，查找时不需要先判断类型。
    var filteredPackages: [BrewPackage] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return packages
            .filter { package in
                let matchesKind = kindFilter == nil || package.kind == kindFilter
                let matchesOutdated = !showsOutdatedOnly || package.isOutdated
                let matchesPinned = !showsPinnedOnly || package.isPinned
                let matchesDependency = showsDependencyPackages || !package.isDependency
                let matchesSearch = query.isEmpty
                    || package.name.localizedCaseInsensitiveContains(query)
                    || package.title.localizedCaseInsensitiveContains(query)
                    || (package.summary?.localizedCaseInsensitiveContains(query) == true)
                    || (package.tap?.localizedCaseInsensitiveContains(query) == true)
                    || (package.installedVersion?.localizedCaseInsensitiveContains(query) == true)
                return matchesKind && matchesOutdated && matchesPinned && matchesDependency && matchesSearch
            }
            .sorted(by: Self.packageOrder)
    }

    /// 已安装包的默认排序：Formula 与 Cask 混排。
    ///
    /// 先按显示名称升序，同名时再按命令名；仍相同则让 Formula 在前，
    /// 保证顺序稳定。
    private static func packageOrder(_ lhs: BrewPackage, _ rhs: BrewPackage) -> Bool {
        let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }

        let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }

        return lhs.kind == .formula && rhs.kind != .formula
    }

    func package(id: String?) -> BrewPackage? {
        guard let id else { return nil }
        return inventory?.package(id: id)
    }

    /// 按名称查找已安装的包。依赖名可能带 tap 前缀，比较时忽略它。
    /// 同名时优先 Formula，因为 Cask 不会作为 Formula 的依赖出现。
    func package(named name: String) -> BrewPackage? {
        let key = BrewPackage.dependencyKey(for: name)
        return packages.first { $0.kind == .formula && $0.dependencyKey == key }
            ?? packages.first { $0.dependencyKey == key }
    }

    var selectedPackage: BrewPackage? {
        package(id: selectedPackageID)
    }

    /// 直接依赖指定包的所有已安装包。
    func dependents(of package: BrewPackage) -> [BrewPackage] {
        let key = package.dependencyKey
        return packages
            .filter { candidate in
                guard candidate.id != package.id else { return false }
                return candidate.dependencies.contains {
                    BrewPackage.dependencyKey(for: $0) == key
                }
            }
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind == .formula }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    /// 在详情面板里跳到另一个已安装包；能保留当前筛选时就保留。
    func focusPackage(_ package: BrewPackage) {
        if filteredPackages.contains(where: { $0.id == package.id }) {
            selectedPackageID = package.id
        } else {
            revealPackage(package)
        }
    }

    /// 当前是否有任何筛选条件处于非默认状态。
    var hasActivePackageFilter: Bool {
        kindFilter != nil
            || showsOutdatedOnly
            || showsPinnedOnly
            || !showsDependencyPackages
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func resetFilters() {
        searchText = ""
        kindFilter = nil
        showsOutdatedOnly = false
        showsPinnedOnly = false
        showsDependencyPackages = true
    }

    // MARK: - 探索

    /// 当前时间范围、指定包类型的下载量统计。
    ///
    /// 用于单类型筛选：排名与占比都在该类型内部计算。
    func ranking(for kind: BrewPackageKind) -> BrewPopularityRanking? {
        popularity?.ranking(for: exploreRange, kind: kind)
    }

    /// 当前时间范围、Formula 与 Cask 合并后的全局统计。
    ///
    /// 「全部」列表用它在混合排列中给出连续的排名与占比。
    var combinedRanking: BrewCombinedPopularity? {
        guard let popularity else { return nil }
        let stamp = popularity.fetchedAt
        if let cached = combinedRankingCache,
           cached.range == exploreRange,
           cached.stamp == stamp {
            return cached.ranking
        }
        let ranking = popularity.combinedRanking(for: exploreRange)
        combinedRankingCache = (exploreRange, stamp, ranking)
        return ranking
    }

    /// 一行包在当前筛选模式下应展示的下载量信息。
    ///
    /// 「全部」使用合并后的全局排名；单类型筛选使用该类型自己的统计。
    func catalogRanking(for entry: BrewCatalogEntry) -> BrewCatalogRanking? {
        if exploreKindFilter == nil {
            return combinedRanking?.catalogRanking(for: entry)
        }
        return ranking(for: entry.kind)?.catalogRanking(for: entry)
    }

    /// 新上架包首次出现在目录中的时间。
    func firstSeenDate(for entry: BrewCatalogEntry) -> Date? {
        newCatalogFirstSeen[entry.id]
    }

    /// 新上架包由哪个旧名称重命名而来；不是重命名时为 nil。
    func renamedFrom(for entry: BrewCatalogEntry) -> String? {
        newCatalogRenamedFrom[entry.id]
    }

    /// 从本地 Homebrew Git 历史读取最近一段时间新增的包并并入本地索引。
    ///
    /// 优先使用已有的 tap 仓库；没有 tap 时由服务创建 blobless 浅克隆。
    /// `force` 用于用户手动刷新，跳过 fetch 冷却。
    func readGitHistory(days: Int = BrewGitHistoryService.historyDays, force: Bool = false) async {
        guard isLatestAdditionsEnabled, !isReadingGitHistory else { return }
        isReadingGitHistory = true
        gitHistoryError = nil
        defer { isReadingGitHistory = false }

        if catalogHistory == nil {
            await loadCatalog()
        }
        guard var history = catalogHistory else {
            gitHistoryError = L.t("请先读取 Homebrew 目录。")
            return
        }

        let additions = await Task.detached(priority: .userInitiated) {
            await BrewGitHistoryService.recentAdditions(days: days, force: force)
        }.value

        guard let additions else {
            gitHistoryError = L.t("无法读取 Git 历史。请检查本地 Homebrew tap 或网络连接。")
            return
        }

        var changed = history.merge(additions: additions)
        changed = pruneCatalogHistory(&history) || changed
        if changed {
            catalogHistory = history
            BrewCatalogHistoryStore.save(history)
            newCatalogStartedAt = history.startedAt
            rebuildNewCatalogEntries()
        }
    }

    /// 读取 Homebrew 本地更新记录，把最近一次 `brew update` 新增的包补进历史。
    ///
    /// 目录缓存可能还没过期，因此打开「最新上架」时单独调用一次，
    /// 不需要为了发现新包强制下载整个目录。
    func refreshLocalUpdateIndex() {
        guard isLatestAdditionsEnabled,
              var history = catalogHistory else { return }

        var changed = history.merge(additions: BrewLocalUpdateIndex.latestAdditions())
        changed = pruneCatalogHistory(&history) || changed
        guard changed else { return }
        catalogHistory = history
        BrewCatalogHistoryStore.save(history)
        rebuildNewCatalogEntries()
    }

    /// 用最新目录更新本地历史，并刷新「最新上架」列表。
    private func updateCatalogHistory(with entries: [BrewCatalogEntry], at date: Date) {
        // 功能关闭时不维护历史；空目录也不建立基线，避免把全部包误判为新增。
        guard isLatestAdditionsEnabled, !entries.isEmpty else { return }

        var (history, changed) = BrewCatalogHistoryStore.updating(
            catalogHistory,
            entries: entries,
            at: date
        )

        // Homebrew 自己的 update 记录能补齐最近一次 brew update 新增的包，
        // 即使本应用是在那次更新之后才第一次建立目录基线。
        if history.merge(additions: BrewLocalUpdateIndex.latestAdditions()) {
            changed = true
        }

        if pruneCatalogHistory(&history) {
            changed = true
        }

        if catalogHistory == nil || changed {
            catalogHistory = history
            newCatalogStartedAt = history.startedAt
            BrewCatalogHistoryStore.save(history)
        }
        rebuildNewCatalogEntries()
    }

    /// 只保留可选时间范围内的新增记录，避免历史超出范围后继续累积。
    private func pruneCatalogHistory(_ history: inout BrewCatalogHistory) -> Bool {
        let cutoff = Calendar.current.date(
            byAdding: .day,
            value: -BrewGitHistoryService.historyDays,
            to: Date()
        ) ?? Date()
        return history.pruneAdditions(olderThan: cutoff)
    }

    /// 把历史里的新增包映射回当前目录。
    ///
    /// 已经下架或改名的包不会出现在列表里，但 ID 仍保留在历史中，
    /// 避免下次重新出现时被当成新包。
    private func rebuildNewCatalogEntries() {
        guard let history = catalogHistory, !history.additions.isEmpty else {
            newCatalogEntries = []
            newCatalogFirstSeen = [:]
            newCatalogRenamedFrom = [:]
            return
        }

        let entriesByID = Dictionary(
            catalog.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let sorted = history.additions.sorted { lhs, rhs in
            if lhs.firstSeen != rhs.firstSeen { return lhs.firstSeen > rhs.firstSeen }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        newCatalogEntries = sorted.compactMap { entriesByID[$0.id] }
        newCatalogFirstSeen = Dictionary(
            uniqueKeysWithValues: sorted.map { ($0.id, $0.firstSeen) }
        )
        newCatalogRenamedFrom = Dictionary(
            sorted.compactMap { addition in
                addition.renamedFrom.map { (addition.id, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// 缓存合并排名：一次 body 求值里每一行都会读取它。
    private var combinedRankingCache: (range: BrewAnalyticsRange, stamp: Date?, ranking: BrewCombinedPopularity?)?

    /// 当前筛选类型对应的下载量统计，用于顶部指标与时间范围说明。
    var activeRanking: BrewPopularityRanking? {
        ranking(for: exploreKindFilter ?? .formula)
    }

    /// 当前时间范围的总下载量。类型筛选为「全部」时，把 Formula 与 Cask 相加。
    var activeTotalDownloads: Int {
        if let kind = exploreKindFilter {
            return popularity?.ranking(for: exploreRange, kind: kind)?.totalCount ?? 0
        }
        return BrewPackageKind.allCases.reduce(0) { total, kind in
            total + (popularity?.ranking(for: exploreRange, kind: kind)?.totalCount ?? 0)
        }
    }

    /// 探索列表：按关键词、类型、弃用状态筛选，再按下载量或名称排序并截断。
    ///
    /// 默认按下载量排序，只显示范围内下载量最大的若干个包；
    /// 输入搜索关键词时总是返回全部匹配项。
    var filteredCatalog: [BrewCatalogEntry] {
        let query = catalogQuery
        let revision = catalogRevision
        let installedRevision = inventoryRevision
        let stamp = popularity?.fetchedAt

        if let cached = exploreResultsCache,
           cached.query == query,
           cached.revision == revision,
           cached.installedRevision == installedRevision,
           cached.stamp == stamp {
            return cached.result
        }

        let result = query.apply(
            to: catalog,
            popularity: popularity,
            installedKeys: installedCatalogKeys
        )
        exploreResultsCache = (query, revision, installedRevision, stamp, result)
        return result
    }

    /// 缓存筛选结果：一次 body 求值里 `filteredCatalog` 会被读取多次。
    private var exploreResultsCache: (
        query: BrewCatalogQuery,
        revision: Int,
        installedRevision: Int,
        stamp: Date?,
        result: [BrewCatalogEntry]
    )?
    /// 目录每次重新载入时递增，用于让筛选缓存失效。
    private var catalogRevision = 0
    /// 已安装清单每次变化时递增，用于让探索结果与已安装状态同步。
    private var inventoryRevision = 0

    /// 当前的探索筛选条件，供界面与测试共用。
    var catalogQuery: BrewCatalogQuery {
        BrewCatalogQuery(
            searchText: exploreSearchText,
            kind: exploreKindFilter,
            range: exploreRange,
            sort: exploreSort,
            limit: exploreLimit,
            showsDeprecated: exploreShowsDeprecated,
            showsInstalled: exploreShowsInstalled
        )
    }

    /// 探索结果里的 Formula / Cask 数量，用于顶部指标。
    var catalogFormulaCount: Int { catalog.count { $0.kind == .formula } }
    var catalogCaskCount: Int { catalog.count { $0.kind == .cask } }

    /// 已安装包的匹配键集合，供探索过滤与行内状态判断复用。
    private var installedCatalogKeys: Set<String> {
        if let cached = installedKeysCache, cached.revision == inventoryRevision {
            return cached.keys
        }
        let keys = Set(packages.map { "\($0.kind.rawValue):\($0.name.lowercased())" })
        installedKeysCache = (inventoryRevision, keys)
        return keys
    }

    private var installedKeysCache: (revision: Int, keys: Set<String>)?

    func isInstalled(_ entry: BrewCatalogEntry) -> Bool {
        installedCatalogKeys.contains(entry.installedKey)
    }

    /// 目录条目对应的已安装包。用于在探索详情里补齐安装版本和时间。
    func installedPackage(for entry: BrewCatalogEntry) -> BrewPackage? {
        packages.first {
            $0.kind == entry.kind && $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
        }
    }

    /// 已安装的版本。探索列表里显示出来，方便对比最新版本。
    func installedVersion(for entry: BrewCatalogEntry) -> String? {
        installedPackage(for: entry)?.installedVersion
    }

    var selectedCatalogEntry: BrewCatalogEntry? {
        guard let selectedCatalogEntryID else { return nil }
        return catalog.first { $0.id == selectedCatalogEntryID }
    }

    func catalogEntry(id: String?) -> BrewCatalogEntry? {
        guard let id else { return nil }
        return catalog.first { $0.id == id }
    }

    /// 当前是否有任何探索筛选条件处于非默认状态。
    var hasActiveExploreFilter: Bool {
        catalogQuery.isActive
    }

    func resetExploreFilters() {
        exploreSearchText = ""
        exploreKindFilter = nil
        exploreSort = .popularity
        exploreLimit = .hundred
        exploreShowsDeprecated = true
        exploreShowsInstalled = true
    }

    /// 读取 Homebrew 全量目录。
    ///
    /// 与已安装清单分开：这里的数据量更大（约 1.6 万个包），
    /// 只有打开「探索」分区时才会加载，且命中磁盘缓存时不会联网。
    func loadCatalog(force: Bool = false) async {
        guard isAvailable else { return }
        guard !isLoadingCatalog else {
            _ = await catalogTask?.value
            return
        }

        // 第一次使用时优先用磁盘上的旧目录建立基线。
        // 这样即使旧缓存已经过期，本次下载也能把期间新增的包识别出来。
        if isLatestAdditionsEnabled,
           catalogHistory == nil,
           let previous = BrewCatalogService.cachedCatalog(),
           previous.version == BrewCatalogCache.currentVersion,
           !previous.entries.isEmpty {
            let (history, _) = BrewCatalogHistoryStore.updating(
                nil,
                entries: previous.entries,
                at: Date()
            )
            catalogHistory = history
            newCatalogStartedAt = history.startedAt
            BrewCatalogHistoryStore.save(history)
        }

        if !force, catalogLoadedRecently {
            return
        }

        updateCatalogLoadPhase(force: force)

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoadingCatalog = true
            defer {
                self.isLoadingCatalog = false
                self.hasAttemptedCatalogLoad = true
            }

            let cached = await BrewCatalogService.loadCatalog(force: force)
            guard !Task.isCancelled, self.isEnabled else { return }
            if let cached {
                self.catalog = cached.entries
                self.catalogRevision &+= 1
                self.lastCatalogLoadedAt = cached.fetchedAt
                self.hasLoadedCatalog = true
                self.updateCatalogHistory(with: cached.entries, at: cached.fetchedAt)
            } else {
                self.errorMessage = L.t("无法读取 Homebrew 目录，请检查网络连接。")
            }
        }

        catalogTask = task
        await task.value
    }

    /// 读取下载量统计。
    func loadPopularity(force: Bool = false) async {
        guard isAvailable else { return }
        guard !isLoadingPopularity else {
            _ = await popularityTask?.value
            return
        }
        if !force, popularityLoadedRecently {
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoadingPopularity = true
            defer {
                self.isLoadingPopularity = false
                self.hasAttemptedPopularityLoad = true
            }

            let snapshot = await BrewCatalogService.loadPopularity(force: force)
            guard !Task.isCancelled, self.isEnabled else { return }
            if let snapshot {
                self.popularity = snapshot
                self.lastPopularityLoadedAt = snapshot.fetchedAt
            }
        }

        popularityTask = task
        await task.value
    }

    /// 清除探索目录的内存缓存。磁盘缓存由设置页单独删除；
    /// 下次打开「探索」时会重新读取，而不是继续显示旧列表。
    func clearCatalogCache() {
        catalog = []
        catalogRevision &+= 1
        hasLoadedCatalog = false
        hasAttemptedCatalogLoad = false
        lastCatalogLoadedAt = nil
        popularity = nil
        lastPopularityLoadedAt = nil
        hasAttemptedPopularityLoad = false
        exploreResultsCache = nil
        selectedCatalogEntryID = nil
    }

    private var catalogLoadedRecently: Bool {
        guard hasLoadedCatalog, let lastCatalogLoadedAt else { return false }
        return Date().timeIntervalSince(lastCatalogLoadedAt) < BrewCatalogService.catalogTTL
    }

    /// 根据磁盘缓存判断这次读取需要做什么，供加载提示区分文案。
    private func updateCatalogLoadPhase(force: Bool) {
        guard let cached = BrewCatalogService.cachedCatalog(),
              cached.version == BrewCatalogCache.currentVersion,
              !cached.entries.isEmpty else {
            catalogLoadPhase = .firstDownload
            return
        }
        let fresh = Date().timeIntervalSince(cached.fetchedAt) < BrewCatalogService.catalogTTL
        catalogLoadPhase = force || !fresh ? .updating : .readingCache
    }

    private var popularityLoadedRecently: Bool {
        guard let lastPopularityLoadedAt else { return false }
        return Date().timeIntervalSince(lastPopularityLoadedAt) < BrewCatalogService.popularityTTL
    }

    /// 强制重新下载目录与下载量统计。
    ///
    /// 不清空磁盘缓存：下载失败时仍可退回过期数据，
    /// 用户也可以在设置里单独清除缓存。
    func reloadCatalog() async {
        await loadCatalog(force: true)
        await loadPopularity(force: true)
    }

    // MARK: - Tap

    var selectedTap: BrewTapInfo? {
        guard let selectedTapName else { return nil }
        return taps.first { $0.name == selectedTapName }
    }

    var selectedTapPackages: [BrewCatalogEntry] {
        guard let selectedTapName else { return [] }
        return tapPackages[selectedTapName] ?? []
    }

    var hasLoadedSelectedTapPackages: Bool {
        guard let selectedTapName else { return false }
        return tapPackages[selectedTapName] != nil
    }

    var isLoadingSelectedTapPackages: Bool {
        guard let selectedTapName else { return false }
        return loadingTapPackageNames.contains(selectedTapName)
    }

    /// 读取已安装的 Tap 列表。Tap 的目录只在选中时读取。
    func loadTaps(force: Bool = false) async {
        guard isAvailable else { return }

        if isLoadingTaps {
            _ = await tapsTask?.value
            return
        }

        if !force,
           hasLoadedTaps,
           let lastTapsLoadedAt,
           Date().timeIntervalSince(lastTapsLoadedAt) < 15 {
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoadingTaps = true
            defer { self.isLoadingTaps = false }

            let result = await BrewTapService.loadTaps()
            guard !Task.isCancelled, self.isEnabled else { return }
            guard !result.failed else {
                self.tapError = L.t("无法读取 Tap 列表，请检查 Homebrew 是否正常。")
                return
            }

            self.tapError = nil
            self.taps = result.taps
            self.hasLoadedTaps = true
            self.lastTapsLoadedAt = Date()

            let names = Set(result.taps.map(\.name))
            self.tapPackages = self.tapPackages.filter { names.contains($0.key) }
            if let selected = self.selectedTapName, !names.contains(selected) {
                self.selectedTapName = nil
            }

            if let name = self.selectedTapName {
                await self.loadTapPackages(for: name, force: force)
            }
        }

        tapsTask = task
        await task.value
    }

    /// 读取指定 Tap 的本地 Formula / Cask 目录。
    func loadTapPackages(for name: String, force: Bool = false) async {
        guard let tap = taps.first(where: { $0.name == name }) else { return }
        if !force, tapPackages[name] != nil { return }
        if let running = tapPackageTasks[name] {
            _ = await running.value
            return
        }

        loadingTapPackageNames.insert(name)
        let task = Task { @MainActor [weak self] in
            let entries = await BrewTapService.loadPackages(for: tap)
            guard let self else { return }
            defer {
                self.loadingTapPackageNames.remove(name)
                self.tapPackageTasks[name] = nil
            }
            guard !Task.isCancelled, self.isEnabled, self.taps.contains(where: { $0.name == name }) else { return }
            self.tapPackages[name] = entries
        }
        tapPackageTasks[name] = task
        await task.value
    }

    /// 添加第三方 Tap。支持 `user/repo` 与 GitHub 仓库地址。
    @discardableResult
    func addTap(_ input: String) async -> Bool {
        guard let request = BrewTapRequest.parse(input) else {
            tapError = L.t("请输入 user/repo、GitHub 地址，或「Tap 名 + Git 地址」。")
            return false
        }
        guard isAvailable else {
            tapError = L.t("Homebrew 当前不可用。")
            return false
        }

        let succeeded = await runCommand(
            request.arguments,
            title: L.t("添加 Tap %@", request.name),
            refreshAfter: false
        )
        guard succeeded else {
            tapError = L.t("添加 Tap 失败。请检查名称、网络或代理设置。")
            return false
        }

        tapError = nil
        await loadTaps(force: true)
        if taps.contains(where: { $0.name == request.name }) {
            selectedTapName = request.name
            await loadTapPackages(for: request.name, force: true)
        }
        return true
    }

    /// 移除第三方 Tap。官方 Tap 不允许在这里移除。
    func removeTap(_ tap: BrewTapInfo) async {
        guard !tap.isOfficial else {
            tapError = L.t("不能移除 Homebrew 官方 Tap。")
            return
        }

        let succeeded = await runCommand(
            ["untap", tap.name],
            title: L.t("移除 Tap %@", tap.name),
            refreshAfter: false
        )
        guard succeeded else {
            tapError = L.t("无法移除 Tap，请查看命令日志了解原因。")
            return
        }

        tapPackages[tap.name] = nil
        tapError = nil
        await loadTaps(force: true)
    }

    /// 信任或取消信任一个第三方 Tap。
    ///
    /// Homebrew 7 默认拒绝加载未信任 Tap 中的 Formula / Cask；
    /// 信任只写入 Homebrew 自己的 trust.json，不执行 Tap 里的代码。
    func setTapTrust(_ tap: BrewTapInfo, trusted: Bool) async {
        guard !tap.isOfficial else { return }

        let arguments = trusted
            ? ["trust", "--tap", tap.name]
            : ["untrust", "--tap", tap.name]
        let title = trusted
            ? L.t("信任 Tap %@", tap.name)
            : L.t("取消信任 Tap %@", tap.name)

        let succeeded = await runCommand(arguments, title: title, refreshAfter: false)
        guard succeeded else {
            tapError = trusted
                ? L.t("无法信任该 Tap。")
                : L.t("无法取消信任该 Tap。")
            return
        }

        tapError = nil
        await loadTaps(force: true)
    }

    func clearTapError() {
        tapError = nil
    }

    // MARK: - Tap 发现

    /// 读取按最近 30 天安装量排序的第三方 Tap 列表。
    ///
    /// 数据来自 Homebrew 官方匿名统计，包含 Tap 级别的下载量汇总；
    /// 没有安装记录的 Tap 不会出现，可以在 GitHub 的 homebrew-tap
    /// 主题里继续查找。
    func loadDiscoveredTaps(force: Bool = false) async {
        guard isAvailable else { return }

        if isLoadingDiscoveredTaps {
            _ = await tapDiscoveryTask?.value
            return
        }

        if !force,
           hasLoadedDiscoveredTaps,
           let tapDiscoveryFetchedAt,
           Date().timeIntervalSince(tapDiscoveryFetchedAt) < BrewTapDiscoveryService.ttl {
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoadingDiscoveredTaps = true
            defer { self.isLoadingDiscoveredTaps = false }

            let discovered = await BrewTapDiscoveryService.load(force: force)
            guard !Task.isCancelled, self.isEnabled else { return }
            guard let snapshot = discovered else {
                self.tapDiscoveryError = L.t("无法加载可添加的 Tap，请检查网络连接。")
                return
            }

            self.tapDiscoveryError = nil
            self.discoveredTaps = snapshot.taps
            self.tapDiscoveryFetchedAt = snapshot.fetchedAt
            self.hasLoadedDiscoveredTaps = true
        }

        tapDiscoveryTask = task
        await task.value
    }

    func clearTapDiscoveryError() {
        tapDiscoveryError = nil
    }

    /// 清除 Tap 发现列表的内存缓存；磁盘缓存由设置页一起删除。
    func clearTapDiscoveryCache() {
        discoveredTaps = []
        hasLoadedDiscoveredTaps = false
        tapDiscoveryError = nil
        tapDiscoveryFetchedAt = nil
    }

    /// 跳到「包」分区并选中指定包。
    func revealPackage(_ package: BrewPackage) {
        section = .packages
        searchText = ""
        kindFilter = nil
        showsOutdatedOnly = false
        showsPinnedOnly = false
        showsDependencyPackages = true
        selectedPackageID = package.id
    }

    /// 跳到「包」分区并选中对应的已安装条目。
    func revealInstalled(_ entry: BrewCatalogEntry) {
        section = .packages
        searchText = entry.name
        kindFilter = nil
        showsOutdatedOnly = false
        showsPinnedOnly = false
        showsDependencyPackages = true

        guard let package = packages.first(where: {
            $0.kind == entry.kind && $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
        }) else { return }
        selectedPackageID = package.id
    }

    /// 复制探索条目的安装命令。
    func copyInstallCommand(_ entry: BrewCatalogEntry) {
        BrewExport.copy(entry.installCommand)
    }

    /// 安装探索到的包。安装完成后列表里的「已安装」标记会自动更新。
    func install(_ entry: BrewCatalogEntry) async {
        _ = await runCommand(
            ["install"] + (entry.kind.commandFlag.map { [$0] } ?? []) + [entry.commandName],
            title: L.t("安装 %@", entry.name)
        )
    }

    // MARK: - 加载

    func load(force: Bool = false) async {
        guard isAvailable, !isRunningCommand else { return }
        if let inventoryTask {
            await inventoryTask.value
            guard inventoryTask.isCancelled, isAvailable, !isRunningCommand else { return }
            if self.inventoryTask != nil { return }
        }
        if !force, let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 15 {
            return
        }

        isLoading = true
        hasAttemptedLoad = true
        let task = Task {
            defer {
                isLoading = false
                inventoryTask = nil
            }
            let result = await BrewService.loadInventory()
            guard !Task.isCancelled, isEnabled else { return }
            if let loaded = result {
                inventory = loaded
                inventoryRevision &+= 1
                lastLoadedAt = Date()
                hasLoaded = true
                let validIDs = Set(loaded.all.map(\.id))
                if let selectedPackageID, !validIDs.contains(selectedPackageID) {
                    self.selectedPackageID = nil
                }
            } else {
                errorMessage = L.t("无法读取 Homebrew 包列表。")
            }
        }
        inventoryTask = task
        await task.value
    }

    // MARK: - 命令执行

    /// 执行一条 brew 命令，并把输出实时写入日志。
    ///
    /// 注意：这里只校验「开关开启 + 已安装」，不校验版本。
    /// 版本过低时仍需要允许执行 `brew update && brew upgrade` 来完成升级。
    @discardableResult
    func runCommand(
        _ arguments: [String],
        title: String,
        refreshAfter: Bool = true
    ) async -> Bool {
        guard isEnabled else {
            errorMessage = L.t("Homebrew 功能已关闭。可在设置中重新开启。")
            return false
        }
        guard isInstalled else {
            errorMessage = L.t("找不到 Homebrew。请确认已经安装 Homebrew。")
            return false
        }
        guard !isRunningCommand else {
            appendLog(.info, L.t("已有命令正在执行，请稍候。"))
            return false
        }

        let commandLine = (["brew"] + arguments).joined(separator: " ")
        isRunningCommand = true
        inventoryTask?.cancel()
        appendLog(.command, "$ " + commandLine)

        let started = Date()
        let session = BrewService.start(arguments: arguments)
        runningProcess = session.handle

        var buffer = Data()
        var pendingLines: [String] = []

        // 将输出按行聚合，避免每条 chunk 都触发一次 UI 刷新。
        func flushBuffer(force: Bool = false) {
            while let index = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<index], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...index)
                pendingLines.append(line)
            }
            if force, !buffer.isEmpty {
                pendingLines.append(String(decoding: buffer, as: UTF8.self))
                buffer.removeAll()
            }
            guard !pendingLines.isEmpty else { return }
            let text = pendingLines.joined(separator: "\n")
            pendingLines.removeAll()
            if !text.isEmpty {
                appendLog(.output, text)
            }
        }

        var result = BrewCommandResult(exitCode: -1, wasCancelled: false)
        for await event in session.stream {
            switch event {
            case .output(let chunk, _):
                buffer.append(chunk)
                flushBuffer()
            case .finished(let finished):
                result = finished
                flushBuffer(force: true)
            }
        }

        runningProcess = nil
        let duration = Date().timeIntervalSince(started)

        if result.wasCancelled {
            appendLog(.failure, L.t("命令已取消（%.1f 秒）", duration))
        } else if result.succeeded {
            appendLog(.success, L.t("命令完成（%.1f 秒）", duration))
        } else {
            appendLog(.failure, L.t("命令失败，退出码 %d（%.1f 秒）", Int(result.exitCode), duration))
        }

        history.insert(BrewCommandHistoryItem(
            title: title,
            commandLine: commandLine,
            arguments: arguments,
            succeeded: result.succeeded,
            date: Date(),
            duration: duration
        ), at: 0)
        if history.count > 50 {
            history.removeLast(history.count - 50)
        }

        isRunningCommand = false

        if refreshAfter {
            await load(force: true)
        }

        return result.succeeded
    }

    func cancelRunningCommand() {
        runningProcess?.cancel()
        appendLog(.info, L.t("正在停止命令…"))
    }

    /// 关闭开关时停止正在执行的命令并清空运行时状态。
    /// Homebrew 快照与日志保留，方便重新开启后继续使用。
    private func deactivate() {
        runningProcess?.cancel()
        runningProcess = nil
        versionTask?.cancel()
        versionTask = nil
        inventoryTask?.cancel()
        tapsTask?.cancel()
        servicesTask?.cancel()
        configTask?.cancel()
        doctorTask?.cancel()
        cleanupTask?.cancel()
        catalogTask?.cancel()
        popularityTask?.cancel()
        tapDiscoveryTask?.cancel()
        for task in tapPackageTasks.values { task.cancel() }
        inventory = nil
        inventoryRevision &+= 1
        hasLoaded = false
        hasAttemptedLoad = false
        lastLoadedAt = nil
        selectedPackageID = nil

        // 探索目录是网络数据，与 Homebrew 开关状态保持一致：关闭后不保留。
        catalog = []
        catalogRevision &+= 1
        hasLoadedCatalog = false
        hasAttemptedCatalogLoad = false
        lastCatalogLoadedAt = nil
        popularity = nil
        lastPopularityLoadedAt = nil
        hasAttemptedPopularityLoad = false
        exploreResultsCache = nil
        selectedCatalogEntryID = nil
        newCatalogEntries = []
        newCatalogFirstSeen = [:]
        newCatalogRenamedFrom = [:]

        taps = []
        hasLoadedTaps = false
        lastTapsLoadedAt = nil
        tapError = nil
        selectedTapName = nil
        tapPackages = [:]
        loadingTapPackageNames = []

        discoveredTaps = []
        hasLoadedDiscoveredTaps = false
        tapDiscoveryError = nil
        tapDiscoveryFetchedAt = nil

        appendLog(.info, L.t("Homebrew 功能已关闭，不再执行任何 brew 命令。"))
    }

    /// 重新检测本机是否安装了 Homebrew，并刷新版本。
    func rediscover() {
        executableURL = BrewService.locateExecutable()
        if !isInstalled { detectedVersion = nil }
        Task { await refreshVersion() }
    }

    func clearLog() {
        logEntries.removeAll()
    }

    func rerun(_ item: BrewCommandHistoryItem) {
        Task {
            await runCommand(item.arguments, title: item.title)
        }
    }

    private func appendLog(_ level: BrewLogEntry.Level, _ text: String) {
        logEntries.append(BrewLogEntry(level: level, text: text))
        if logEntries.count > 2000 {
            logEntries.removeFirst(logEntries.count - 2000)
        }
    }

    // MARK: - 包操作

    func install(_ names: [String], kind: BrewPackageKind) async {
        guard !names.isEmpty else { return }
        _ = await runCommand(
            ["install"] + (kind.commandFlag.map { [$0] } ?? []) + names,
            title: L.t("安装 %@", names.joined(separator: ", "))
        )
    }

    func uninstall(_ packages: [BrewPackage]) async {
        let formulae = packages.filter { $0.kind == .formula }.map(\.commandName)
        let casks = packages.filter { $0.kind == .cask }.map(\.commandName)

        if !formulae.isEmpty {
            _ = await runCommand(
                ["uninstall"] + formulae,
                title: L.t("卸载 %@", formulae.joined(separator: ", "))
            )
        }
        if !casks.isEmpty {
            _ = await runCommand(
                ["uninstall", "--cask"] + casks,
                title: L.t("卸载 %@", casks.joined(separator: ", "))
            )
        }
    }

    func upgrade(_ packages: [BrewPackage]) async {
        guard !packages.isEmpty else { return }
        let names = packages.map(\.commandName)

        // 传进来的包都已经由当前策略判定为可更新（`brew info` 与界面用同一套环境变量），
        // 因此这里只需要在贪婪模式下补上 `--greedy`，保证命令与列表一致。
        _ = await runCommand(
            ["upgrade"] + upgradePolicy.arguments(for: "upgrade") + names,
            title: L.t("升级 %@", names.joined(separator: ", "))
        )
    }

    func upgradeAll() async {
        _ = await runCommand(
            ["upgrade"] + upgradePolicy.arguments(for: "upgrade"),
            title: L.t("升级全部可更新包")
        )
    }

    func reinstall(_ package: BrewPackage) async {
        _ = await runCommand(
            ["reinstall"] + (package.kind == .cask ? ["--cask"] : []) + [package.commandName],
            title: L.t("重新安装 %@", package.name)
        )
    }

    func pin(_ package: BrewPackage) async {
        _ = await runCommand(
            ["pin"] + (package.kind == .cask ? ["--cask"] : []) + [package.commandName],
            title: L.t("固定 %@", package.name)
        )
    }

    func unpin(_ package: BrewPackage) async {
        _ = await runCommand(
            ["unpin"] + (package.kind == .cask ? ["--cask"] : []) + [package.commandName],
            title: L.t("取消固定 %@", package.name)
        )
    }

    func run(_ title: String, arguments: [String]) async {
        _ = await runCommand(arguments, title: title)
    }

    // MARK: - 快照

    private func loadSnapshots() async {
        defer { isLoadingSnapshots = false }
        do {
            let result = try await Task.detached(priority: .userInitiated) { [snapshotRepository] in
                try snapshotRepository.load()
            }.value
            snapshots = result.snapshots.sorted { $0.createdAt > $1.createdAt }
            unreadableSnapshotFiles = result.unreadableFiles.sorted()
        } catch {
            errorMessage = L.t("无法读取 Homebrew 快照：%@", error.localizedDescription)
        }
    }

    /// 保存 Homebrew 快照前读取清单；刷新失败时不把旧缓存写成新快照。
    func saveSnapshot() async {
        guard isAvailable else {
            errorMessage = L.t("Homebrew 功能当前不可用，无法保存快照。")
            return
        }
        guard !isSavingSnapshot, !isRunningCommand else { return }
        isSavingSnapshot = true
        snapshotSavedMessageTask?.cancel()
        snapshotSavedMessage = nil
        TerminationCoordinator.shared.beginSave()
        defer {
            TerminationCoordinator.shared.endSave()
            isSavingSnapshot = false
        }
        await snapshotLoadTask?.value
        let requestedAt = Date()
        await load(force: true)
        guard let inventory, let lastLoadedAt, lastLoadedAt >= requestedAt else {
            errorMessage = L.t("当前没有可保存的 Homebrew 包列表。")
            return
        }

        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var snapshot = BrewSnapshot(
            name: formatter.string(from: Date()),
            brewVersion: inventory.brewVersion,
            prefix: inventory.prefix,
            formulae: inventory.formulae,
            casks: inventory.casks
        )
        snapshot.caskListComplete = inventory.caskListComplete

        do {
            let captured = snapshot
            try await Task.detached(priority: .userInitiated) { [snapshotRepository] in
                try snapshotRepository.save(captured)
            }.value
            snapshots.insert(snapshot, at: 0)
            selectedSnapshotID = snapshot.id
            lastSavedSnapshotID = snapshot.id
            announceSnapshotSaved(
                L.t(
                    "已保存 Homebrew 快照 · %@ · F %d · C %d",
                    snapshot.name,
                    snapshot.formulaCount,
                    snapshot.caskCount
                )
            )
        } catch {
            errorMessage = L.t("无法保存 Homebrew 快照：%@", error.localizedDescription)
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

    func deleteSnapshot(id: UUID) {
        do {
            try snapshotRepository.delete(id: id)
            snapshots.removeAll { $0.id == id }
            if selectedSnapshotID == id {
                selectedSnapshotID = nil
            }
        } catch {
            errorMessage = L.t("无法删除 Homebrew 快照：%@", error.localizedDescription)
        }
    }

    func renameSnapshot(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = snapshots.firstIndex(where: { $0.id == id }) else { return }
        var updated = snapshots[index]
        updated.name = trimmed
        updateSnapshotMetadata(updated, at: index)
    }

    func updateSnapshotNote(id: UUID, note: String) {
        guard let index = snapshots.firstIndex(where: { $0.id == id }) else { return }
        var updated = snapshots[index]
        updated.note = note
        updateSnapshotMetadata(updated, at: index)
    }

    private func updateSnapshotMetadata(_ updated: BrewSnapshot, at index: Int) {
        do {
            try snapshotRepository.updateMetadata(for: updated)
            snapshots[index] = updated
        } catch {
            errorMessage = L.t("无法保存 Homebrew 快照：%@", error.localizedDescription)
        }
    }

    // MARK: - 导出

    /// 导出当前已安装包为 Brewfile。
    func exportCurrentBrewfile() {
        guard let inventory else {
            errorMessage = L.t("Homebrew 清单尚未加载。")
            return
        }
        let text = BrewfileBuilder.text(
            formulae: inventory.formulae.map(\.commandName),
            casks: inventory.casks.map(\.commandName),
            header: L.t("由 Custocub 生成 · %@", Date().formatted(date: .abbreviated, time: .shortened)),
            caskListComplete: inventory.caskListComplete != false
        )
        BrewExport.save(
            text: text,
            suggestedName: "Brewfile",
            contentType: .brewfile
        )
    }

    func exportSnapshotBrewfile(_ snapshot: BrewSnapshot) {
        let text = BrewfileBuilder.text(
            formulae: snapshot.formulaNames,
            casks: snapshot.caskTokens,
            header: L.t("Custocub Homebrew 快照 · %@", snapshot.name),
            caskListComplete: snapshot.hasCompleteCaskList
        )
        BrewExport.save(
            text: text,
            suggestedName: "Brewfile-\(snapshot.name)",
            contentType: .brewfile
        )
    }

    /// 只导出 Formula 部分，便于单独备份命令行工具。
    func exportSnapshotFormulae(_ snapshot: BrewSnapshot) {
        let text = BrewfileBuilder.text(
            formulae: snapshot.formulaNames,
            casks: [],
            header: L.t("Custocub Homebrew 快照 · %@ · Formula", snapshot.name)
        )
        BrewExport.save(
            text: text,
            suggestedName: "Brewfile-Formula-\(snapshot.name)",
            contentType: .brewfile
        )
    }

    /// 只导出 Cask 部分，作为一份独立的应用列表。
    func exportSnapshotCasks(_ snapshot: BrewSnapshot) {
        let text = BrewfileBuilder.text(
            formulae: [],
            casks: snapshot.caskTokens,
            header: L.t("Custocub Homebrew 快照 · %@ · Cask", snapshot.name),
            caskListComplete: snapshot.hasCompleteCaskList
        )
        BrewExport.save(
            text: text,
            suggestedName: "Brewfile-Cask-\(snapshot.name)",
            contentType: .brewfile
        )
    }

    func exportCurrentFormulae() {
        guard let inventory else { return }
        let text = BrewfileBuilder.text(
            formulae: inventory.formulae.map(\.commandName),
            casks: [],
            header: L.t("由 Custocub 生成 · %@ · Formula", Date().formatted(date: .abbreviated, time: .shortened))
        )
        BrewExport.save(text: text, suggestedName: "Brewfile-Formula", contentType: .brewfile)
    }

    func exportCurrentCasks() {
        guard let inventory else { return }
        let text = BrewfileBuilder.text(
            formulae: [],
            casks: inventory.casks.map(\.commandName),
            header: L.t("由 Custocub 生成 · %@ · Cask", Date().formatted(date: .abbreviated, time: .shortened)),
            caskListComplete: inventory.caskListComplete != false
        )
        BrewExport.save(text: text, suggestedName: "Brewfile-Cask", contentType: .brewfile)
    }

    func exportSnapshotInstallScript(_ snapshot: BrewSnapshot) {
        let script = BrewfileBuilder.installScript(
            formulae: snapshot.formulaNames,
            casks: snapshot.caskTokens,
            caskListComplete: snapshot.hasCompleteCaskList
        )
        BrewExport.save(
            text: script,
            suggestedName: "install-\(snapshot.name).sh",
            contentType: .shellScript
        )
    }

    func copyInstallCommand(_ package: BrewPackage) {
        BrewExport.copy(package.installCommand)
    }

    // MARK: - 维护命令

    /// 更新 Homebrew 索引。升级完成后会重新检测版本，
    /// 以便版本过低时界面能自动解除限制。
    func updateIndex() async {
        guard await runCommand(["update"], title: L.t("更新 Homebrew 索引"), refreshAfter: false) else { return }
        await refreshVersion()
    }

    // MARK: - 清理

    /// 分析可清理的内容。只执行只读命令，不修改任何文件。
    func analyzeCleanup(force: Bool = false) async {
        guard isAvailable, !isAnalyzingCleanup else { return }
        if !force, let lastCleanupAnalyzedAt,
           Date().timeIntervalSince(lastCleanupAnalyzedAt) < 60 {
            return
        }

        isAnalyzingCleanup = true
        defer {
            isAnalyzingCleanup = false
            cleanupTask = nil
        }
        let task = Task { await BrewCleanupService.analyze() }
        cleanupTask = task
        let report = await task.value
        guard !task.isCancelled, isEnabled else { return }
        cleanupReport = report
        lastCleanupAnalyzedAt = Date()
    }

    /// 标准清理：等价于 `brew cleanup`。
    /// 移除过期下载、旧版本 keg、残留锁文件和日志。
    /// 无用依赖需要单独运行 autoremove。
    func cleanupStandard() async {
        await runCleanup(["cleanup"], title: L.t("清理缓存与旧版本"))
    }

    /// 深度清理：等价于 `brew cleanup --prune=all`。
    /// 删除所有缓存下载（包括最新版本），能释放最多空间。
    func cleanupAll() async {
        await runCleanup(["cleanup", "--prune=all"], title: L.t("清理全部缓存"))
    }

    /// 彻底清空下载缓存目录，等价于删除 `$(brew --cache)`。
    /// 下次安装或升级时会重新下载。
    func cleanupEverything() async {
        await runCleanup(["cleanup", "--prune=all", "--scrub"], title: L.t("清空下载缓存"))
    }

    /// 执行清理命令，并在成功后用清理前后可释放空间的差值
    /// 估算实际释放量。失败或被取消时不再显示上一次的估算值。
    private func runCleanup(_ arguments: [String], title: String) async {
        let before = cleanupReport?.estimatedFreeBytes
        let succeeded = await runCommand(arguments, title: title)
        await analyzeCleanup(force: true)

        guard succeeded else {
            lastCleanupFreedBytes = nil
            return
        }
        guard let before else { return }
        lastCleanupFreedBytes = max(0, before - (cleanupReport?.estimatedFreeBytes ?? 0))
    }

    /// 试运行清理，只显示会删除什么。
    func cleanupDryRun() async {
        await runCommand(["cleanup", "-n"], title: L.t("预览清理内容"), refreshAfter: false)
    }

    /// 只清理某个包的旧版本。
    func cleanupPackage(_ package: BrewPackage) async {
        await runCommand(
            ["cleanup", package.commandName],
            title: L.t("清理 %@ 的旧版本", package.name)
        )
        await analyzeCleanup(force: true)
    }

    /// 移除不再被需要的依赖。Homebrew 会保留仍被其他包依赖的 formula。
    func autoremove() async {
        await runCommand(["autoremove"], title: L.t("移除不再需要的依赖"))
        await analyzeCleanup(force: true)
    }

    /// 试运行 autoremove，只看会移除哪些包。
    func autoremoveDryRun() async {
        await runCommand(["autoremove", "-n"], title: L.t("预览无用依赖"), refreshAfter: false)
    }

    /// 检查已安装包的依赖是否完整。
    func checkMissing() async {
        await runCommand(["missing"], title: L.t("检查缺失依赖"), refreshAfter: false)
    }

    /// 清理残留的锁文件。
    func cleanupLockfiles() async {
        await runCommand(["cleanup", "-s"], title: L.t("清理残留锁文件"))
        await analyzeCleanup(force: true)
    }

    /// 修复安装前缀里的符号链接和空目录，等价于 `brew cleanup --prune-prefix`。
    func prunePrefix() async {
        await runCommand(["cleanup", "--prune-prefix"], title: L.t("修复安装前缀链接"), refreshAfter: false)
    }

    // MARK: - 后台服务

    /// 读取 `brew services` 的服务列表。
    ///
    /// 使用独立任务：切换分区时 SwiftUI 会取消 `.task`，
    /// 跟随视图生命周期会导致读取被中断、列表为空。
    func loadServices(force: Bool = false) async {
        guard isAvailable else { return }
        if !force, let lastServicesLoadedAt,
           Date().timeIntervalSince(lastServicesLoadedAt) < 10 {
            return
        }
        if isLoadingServices {
            _ = await servicesTask?.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoadingServices = true
            defer { self.isLoadingServices = false }

            let entries = await BrewServicesService.load()
            guard !Task.isCancelled, self.isEnabled else { return }
            if let entries {
                self.serviceEntries = entries
                self.lastServicesLoadedAt = Date()
            } else {
                self.errorMessage = L.t("无法读取 brew services 的服务列表。")
            }
        }

        servicesTask = task
        await task.value
    }

    /// 启动服务，并注册为登录（或开机）自动启动，等价于 `brew services start`。
    func startService(_ service: BrewServiceInfo) async {
        await runServicesCommand(
            ["start", service.name],
            title: L.t("启动服务 %@", service.name)
        )
    }

    /// 停止服务并取消自动启动注册，等价于 `brew services stop`。
    func stopService(_ service: BrewServiceInfo) async {
        await runServicesCommand(
            ["stop", service.name],
            title: L.t("停止服务 %@", service.name)
        )
    }

    /// 重启服务，等价于 `brew services restart`。
    func restartService(_ service: BrewServiceInfo) async {
        await runServicesCommand(
            ["restart", service.name],
            title: L.t("重启服务 %@", service.name)
        )
    }

    /// 只运行一次、不注册自动启动，等价于 `brew services run`。
    func runServiceOnce(_ service: BrewServiceInfo) async {
        await runServicesCommand(
            ["run", service.name],
            title: L.t("运行服务 %@（不自动启动）", service.name)
        )
    }

    /// 立即停止但保留注册，等价于 `brew services kill`。
    func killService(_ service: BrewServiceInfo) async {
        await runServicesCommand(
            ["kill", service.name],
            title: L.t("立即停止服务 %@", service.name)
        )
    }

    /// 停止时保留自动启动注册，等价于 `brew services stop --keep`。
    func stopServiceKeepingRegistration(_ service: BrewServiceInfo) async {
        await runServicesCommand(
            ["stop", "--keep", service.name],
            title: L.t("停止服务 %@（保留自动启动）", service.name)
        )
    }

    /// 启动全部已注册的服务，等价于 `brew services start --all`。
    func startAllServices() async {
        await runServicesCommand(["start", "--all"], title: L.t("启动全部服务"))
    }

    /// 停止全部已注册的服务，等价于 `brew services stop --all`。
    func stopAllServices() async {
        await runServicesCommand(["stop", "--all"], title: L.t("停止全部服务"))
    }

    /// 清理无用服务，等价于 `brew services cleanup`。
    func cleanupServices() async {
        await runServicesCommand(["cleanup"], title: L.t("清理无用服务"))
    }

    private func runServicesCommand(_ arguments: [String], title: String) async {
        await runCommand(["services"] + arguments, title: title, refreshAfter: false)
        await loadServices(force: true)
    }

    // MARK: - 配置与诊断

    /// 读取 `brew config`。
    ///
    /// 同样使用独立任务，避免切换分区时被取消而留下空配置。
    func loadConfig(force: Bool = false) async {
        guard isAvailable else { return }
        if !force, configInfo != nil { return }
        if isLoadingConfig {
            _ = await configTask?.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoadingConfig = true
            defer { self.isLoadingConfig = false }
            let info = await BrewHealthService.loadConfig()
            guard !Task.isCancelled, self.isEnabled else { return }
            self.configInfo = info
        }

        configTask = task
        await task.value
    }

    /// 运行 `brew doctor` 并把结果结构化展示；同时写入命令日志。
    ///
    /// 使用独立的 unstructured 任务执行：SwiftUI 切换分区时 `.task` 会被取消，
    /// 若跟随视图生命周期，命令会被中途打断并留下不完整的结果。
    func runDoctor(force: Bool = false) async {
        guard isAvailable else { return }
        if !force, doctorReport != nil { return }
        if isRunningDoctor {
            // 已有检查在跑，等它结束即可。
            _ = await doctorTask?.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRunningDoctor = true
            defer { self.isRunningDoctor = false }

            self.logEntries.append(BrewLogEntry(level: .command, text: "$ brew doctor --json"))
            let started = Date()

            let report = await BrewHealthService.loadDoctor()
            guard !Task.isCancelled, self.isEnabled else { return }
            self.doctorReport = report

            let duration = Date().timeIntervalSince(started)
            guard let report else {
                self.logEntries.append(BrewLogEntry(
                    level: .failure,
                    text: L.t("无法读取 brew doctor 输出（%.1f 秒）", duration)
                ))
                return
            }

            if !report.isComplete {
                self.logEntries.append(BrewLogEntry(
                    level: .failure,
                    text: L.t("诊断输出不完整（%.1f 秒）", duration)
                ))
            } else if report.isHealthy {
                self.logEntries.append(BrewLogEntry(
                    level: .success,
                    text: L.t("未发现问题（%.1f 秒）", duration)
                ))
            } else {
                self.logEntries.append(BrewLogEntry(
                    level: .failure,
                    text: L.t("发现 %d 个问题（%.1f 秒）", report.findings.count, duration)
                ))
            }
        }

        doctorTask = task
        await task.value
    }

    func showOutdated() async {
        _ = await runCommand(
            ["outdated", "--verbose"] + upgradePolicy.arguments(for: "outdated"),
            title: L.t("查看可更新的包"),
            refreshAfter: false
        )
    }
}

/// 判断使用哪种导出文件类型。
enum BrewExportContentType {
    case brewfile
    case shellScript
    case plainText
}

/// 简单的文本导出/复制辅助。
@MainActor
enum BrewExport {
    static func save(text: String, suggestedName: String, contentType: BrewExportContentType) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true

        switch contentType {
        case .brewfile:
            // Brewfile 通常没有扩展名，因此不限制文件类型，避免系统自动追加后缀。
            panel.nameFieldStringValue = suggestedName
        case .shellScript:
            panel.nameFieldStringValue = suggestedName.hasSuffix(".sh") ? suggestedName : suggestedName + ".sh"
            panel.allowedContentTypes = [.shellScript]
        case .plainText:
            panel.nameFieldStringValue = suggestedName
            panel.allowedContentTypes = [.plainText]
        }

        panel.message = L.t("导出后可交给 homebrew-bundle 或直接执行")
        panel.prompt = L.t("导出")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSSound.beep()
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
