import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: CustocubStore
    @EnvironmentObject private var brew: BrewStore
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("autoScanOnLaunch") private var autoScanOnLaunch = true
    @AppStorage("refreshOnActivate") private var refreshOnActivate = true
    /// 应用详情面板默认收起，展开后可由工具栏按钮再次关闭。
    @AppStorage("showsAppDetailPane") private var showsAppDetailPane = false

    /// 按住 ⌥ 时刷新按钮切换成「全量刷新」样式，给用户明确反馈。
    @State private var optionHeld = false

    @State private var showingComparison = false
    @State private var snapshotToDelete: AppSnapshot?
    @State private var showingBrewConsole = false
    @State private var showingCommandPalette = false

    var body: some View {
        // 两列结构：侧边栏 + 右侧工作区。
        //
        // 右侧工作区内部再用 HSplitView 分成「列表」和「详情」。
        // 之前用三列 NavigationSplitView，中间列和详情列会各自拥有
        // 独立的标题栏段，标题栏被一条竖线切成两块，看起来像三列。
        // 合并成一列后，标题、统计和工具栏是同一个 header。
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(
                    min: WorkspaceLayoutStore.sidebarMinWidth,
                    ideal: WorkspaceLayoutStore.sidebarWidth(),
                    max: WorkspaceLayoutStore.sidebarMaxWidth
                )
                .background(SidebarWidthMemory())
        } detail: {
            detailArea
        }
        .navigationSplitViewStyle(.balanced)
        .background(WindowWidthMemory())
        .toolbar {
            if store.activeSelection != .brew, store.activeSelection != .brewSnapshots {
                appToolbar
            }
        }
        .task {
            guard autoScanOnLaunch, !store.hasScanned else { return }
            await store.refresh(trigger: .launch)
        }
        .task {
            // 侧边栏需要 Homebrew 包数量，启动后后台读取一次。
            // 功能关闭或未安装时直接跳过，不派生任何 brew 进程。
            guard brew.detectedVersion == nil else { return }
            await brew.refreshVersion()
        }
        .onReceive(NotificationCenter.default.publisher(for: .custocubShowBrewConsole)) { _ in
            showingBrewConsole = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .custocubShowCommandPalette)) { _ in
            showingCommandPalette = true
        }
        .onChange(of: brew.lastSavedSnapshotID) { _, newID in
            // 保存成功后统一跳到 Homebrew 快照页，并让新快照保持选中。
            guard newID != nil else { return }
            store.sidebarSelection = .brewSnapshots
            store.selectedAppID = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                optionHeld = false
            }
            guard phase == .active, refreshOnActivate else { return }
            Task { await store.refreshIfStale() }
        }
        .onModifierKeysChanged(mask: .option) { _, modifiers in
            optionHeld = modifiers.contains(.option)
        }
        .onChange(of: store.sidebarSelection) { _, selection in
            guard selection == .own else { return }
            // 进入「开发者的应用」时清除会限制结果的筛选条件。
            store.applySearchText("")
            store.sourceFilter = nil
            store.platformFilter = nil
            store.typeFilter = .all
            store.gallerySourceFilters = []
            store.galleryPlatformFilters = []
            store.galleryTypeFilters = []
            store.galleryStatusFilters = []
        }
        .sheet(isPresented: $showingComparison) {
            ComparisonView()
                .environmentObject(store)
                .environmentObject(brew)
        }
        .sheet(isPresented: $showingBrewConsole) {
            BrewConsoleView()
                .environmentObject(brew)
        }
        .sheet(isPresented: $showingCommandPalette) {
            CommandPaletteView()
                .environmentObject(store)
                .environmentObject(brew)
        }
        .confirmSnapshotDeletion($snapshotToDelete, name: \.name) { snapshot in
            store.deleteSnapshot(id: snapshot.id)
        }
        .alert("发生错误", isPresented: errorPresented) {
            Button("好") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? L.t("未知错误"))
        }
        .alert("Homebrew 出错", isPresented: brewErrorPresented) {
            Button("好") { brew.errorMessage = nil }
        } message: {
            Text(brew.errorMessage ?? L.t("未知错误"))
        }
    }

    @ToolbarContentBuilder
    private var appToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showsAppDetailPane.toggle()
                }
            } label: {
                Label(
                    L.t(showsAppDetailPane ? "隐藏详情面板" : "显示详情面板"),
                    systemImage: "rectangle.righthalf.inset.filled"
                )
            }
            .help(Text(L.t(showsAppDetailPane ? "隐藏详情面板" : "显示详情面板")))

            Button {
                showingComparison = true
            } label: {
                Label("比较快照", systemImage: "arrow.left.arrow.right")
            }
            .help("将当前状态或两个历史快照进行比较")
            .disabled(store.comparisonSnapshots.count < 2)

            Button {
                // 按住 ⌥ 点击时做全量刷新。
                let fullRefresh = optionHeld || NSEvent.modifierFlags.contains(.option)
                Task { await store.refresh(trigger: .user, fullRefresh: fullRefresh) }
            } label: {
                Label(
                    L.t(optionHeld ? "全量刷新" : "扫描应用"),
                    systemImage: optionHeld ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.clockwise"
                )
                .foregroundStyle(optionHeld ? Color.orange : Color.primary)
            }
            .help(Text(L.t(scanHelp)))
            .disabled(store.isScanning || store.isSavingSnapshot)

            Button {
                Task { await store.saveSnapshot() }
            } label: {
                Label("保存快照", systemImage: "camera.fill")
            }
            .help("把当前应用清单保存为历史快照")
            .disabled(store.isScanning || store.isSavingSnapshot || store.isImportingSnapshots || !store.hasScanned || store.apps.isEmpty)

            Menu {
                Button("导入快照…") {
                    FileActions.importSnapshots(into: store)
                }
                Button("导出当前快照…") {
                    FileActions.exportSelected(from: store)
                }
                .disabled(store.selectedSnapshot == nil)

                Divider()

                Menu("导出报告") {
                    ForEach(InventoryReportFormat.allCases) { format in
                        Button(format.menuTitle) {
                            exportReport(format)
                        }
                    }
                }
                .disabled(reportSource == nil)

                Divider()

                Button("删除当前快照…", role: .destructive) {
                    snapshotToDelete = store.selectedSnapshot
                }
                .disabled(store.selectedSnapshot == nil)
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
            }
            .help(Text(L.t("导入、导出快照与报告")))
        }
    }

    private var scanHelp: String {
        switch (optionHeld, store.computesAppSizes) {
        case (true, true): "全量刷新所有应用图标和体积"
        case (true, false): "全量刷新所有应用图标"
        case (false, true): "重新扫描这台 Mac 上的应用（按住 ⌥ 全量刷新图标和体积）"
        case (false, false): "重新扫描这台 Mac 上的应用（按住 ⌥ 全量刷新图标）"
        }
    }

    /// 右侧工作区：列表单独铺满，或按需和详情并排。
    @ViewBuilder
    private var detailArea: some View {
        if showsDetailPane {
            if store.activeSelection == .brew {
                brewDetailSplit
            } else if showsAppDetailPane {
                appDetailSplit
            } else {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            // 快照、服务、清理和诊断分区自己就是整页内容，
            // 不需要额外的详情列，直接铺满右侧工作区。
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Homebrew 的列表与详情。详情宽度可拖动并单独记忆。
    private var brewDetailSplit: some View {
        ResizableDetailSplit(
            initialWidth: BrewDetailPaneWidth.load(),
            clamp: BrewDetailPaneWidth.clamp,
            save: BrewDetailPaneWidth.save
        ) {
            content
        } detail: {
            detailColumn
        }
    }

    /// 应用列表与详情：默认收起详情，展开后宽度可拖动并记住。
    private var appDetailSplit: some View {
        ResizableDetailSplit(
            initialWidth: DetailPaneWidth.load(),
            clamp: DetailPaneWidth.clamp,
            save: DetailPaneWidth.save
        ) {
            content
        } detail: {
            detailColumn
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.activeSelection {
        case .own, .source:
            InstalledAppsView()
        case .newlyInstalled:
            NewlyInstalledAppsView()
        case .updated:
            UpdatedAppsView()
        case .uninstalled:
            UninstalledAppsView()
        case .insights:
            InsightsView()
        case .sizeMap:
            // 关闭体积计算后，即使侧边栏状态尚未同步也不显示体积地图。
            if store.computesAppSizes {
                AppSizeMapView()
            } else {
                InstalledAppsView()
            }
        case .brew:
            HomebrewView()
        case .brewSnapshots:
            BrewSnapshotsView()
        case .snapshots:
            SnapshotsView(snapshotToDelete: $snapshotToDelete)
        case .gallery, .favorites, .collection:
            GalleryView()
        case .snapshot(let id):
            if let snapshot = store.snapshots.first(where: { $0.id == id }) {
                SnapshotAppsView(snapshot: snapshot)
            } else {
                ContentUnavailableView(
                    "找不到这个快照",
                    systemImage: "camera.badge.ellipsis",
                    description: Text("它可能已经被删除。")
                )
            }
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if store.activeSelection == .brew {
            if brew.section == .explore || brew.section == .latest {
                BrewCatalogDetailView(
                    entry: brew.selectedCatalogEntry,
                    ranking: brew.selectedCatalogEntry.flatMap { entry in
                        brew.section == .latest
                            ? brew.ranking(for: entry.kind)?.catalogRanking(for: entry)
                            : brew.catalogRanking(for: entry)
                    }
                )
            } else {
                BrewPackageDetailView(package: brew.selectedPackage)
            }
        } else {
            AppDetailView(context: store.selectedAppContext)
        }
    }

    /// 右侧是否需要「列表 + 详情」两栏。
    ///
    /// Homebrew 的快照、服务分区在视图内部已经有自己的左右分栏，
    /// 清理和诊断则是单页内容，多出来的详情列只会显示一个空状态。
    private var showsDetailPane: Bool {
        switch store.activeSelection {
        case .brew:
            switch brew.section {
            case .packages, .explore, .latest, .upgrade:
                return true
            case .taps, .services, .cleanup, .health:
                return false
            }
        case .brewSnapshots, .snapshots:
            // 这两个快照页面内部已经自带「列表 + 详情」分栏，
            // 再套一层详情列会把快照列表挤到零宽。
            return false
        case .newlyInstalled, .updated, .uninstalled:
            // 没有快照时整页显示提示，不保留空的详情列。
            return store.latestSnapshot != nil
        case .insights:
            return false
        default:
            return true
        }
    }

    /// 报告导出的数据源：优先当前展示的历史快照（含展示框时间机器），
    /// 否则用当前扫描结果。
    private var reportSource: InventoryReportSource? {
        if isGallerySelection, let snapshot = store.gallerySnapshot {
            return .snapshot(snapshot)
        }
        if let snapshot = store.selectedSnapshot {
            return .snapshot(snapshot)
        }
        if store.hasScanned {
            return .currentScan(apps: store.apps, lastScanAt: store.lastScanAt, unreadableScanPaths: store.unreadableScanPaths)
        }
        if let latest = store.latestSnapshot {
            return .snapshot(latest)
        }
        return nil
    }

    private var isGallerySelection: Bool {
        switch store.activeSelection {
        case .gallery, .favorites, .collection:
            return true
        default:
            return false
        }
    }

    private func exportReport(_ format: InventoryReportFormat) {
        guard let source = reportSource else { return }
        FileActions.exportReport(source: source, format: format, store: store)
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    private var brewErrorPresented: Binding<Bool> {
        Binding(
            get: { brew.errorMessage != nil },
            set: { if !$0 { brew.errorMessage = nil } }
        )
    }
}

/// 左侧列表 + 右侧详情的可拖动分栏。
///
/// 列表里的 `NSTableView` 在拖动着改变宽度时，需要重新排版几十个可见行，
/// 逐帧重排会明显卡顿。因此拖动过程中只绘制一条预览线，松手后才一次性
/// 应用新宽度：拖动本身几乎不触发布局，列表和详情都不会跟着抖。
private struct ResizableDetailSplit<Content: View, Detail: View>: View {
    private let clampWidth: (CGFloat) -> CGFloat
    private let saveWidth: (CGFloat) -> Void

    /// 已应用的详情宽度。
    @State private var width: CGFloat
    /// 本次拖动起点的宽度。
    @State private var dragStartWidth: CGFloat?
    /// 拖动过程中的预览宽度；非 nil 时只画预览线，不改布局。
    @State private var proposedWidth: CGFloat?
    /// 分隔条悬停状态，用来高亮居中握把。
    @State private var isHoveringDivider = false

    private let content: Content
    private let detail: Detail

    init(
        initialWidth: CGFloat,
        clamp: @escaping (CGFloat) -> CGFloat,
        save: @escaping (CGFloat) -> Void,
        @ViewBuilder content: () -> Content,
        @ViewBuilder detail: () -> Detail
    ) {
        _width = State(initialValue: initialWidth)
        clampWidth = clamp
        saveWidth = save
        self.content = content()
        self.detail = detail()
    }

    var body: some View {
        GeometryReader { geometry in
            // 详情宽度不能把列表挤到负空间或推到详情下面。
            // 窗口变窄时先收缩详情，保证列表至少保留一段可用宽度。
            let minimumContentWidth: CGFloat = 620
            let available = max(0, geometry.size.width)
            let detailWidth = min(width, max(0, available - minimumContentWidth))
            let contentWidth = max(0, available - detailWidth)

            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    content
                        // 固定列宽并裁切，列表内容不会溢出到详情面板下面。
                        .frame(width: contentWidth, alignment: .topLeading)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                        .clipped()

                    detail
                        // 详情背景保持不透明，盖住列表边缘可能多出的几个点。
                        .frame(width: detailWidth, alignment: .leading)
                        .frame(maxHeight: .infinity, alignment: .leading)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .clipped()
                }

                // 分隔条只占 1pt 视觉宽度，12pt 拖动区域叠在边界上，
                // 不再作为 HStack 的布局元素在左右留下空隙或背景带。
                divider
                    .frame(width: 12)
                    .offset(x: max(0, contentWidth - 6))
                    .zIndex(1)
            }
            .overlay(alignment: .topLeading) {
                if let proposedWidth {
                    dragGuide(proposedWidth: proposedWidth, size: geometry.size)
                }
            }
        }
    }

    /// 列表与详情之间的分隔条。
    ///
    /// 除了 1px 分隔线，还在中间画一个常驻的小握把，避免分隔线太细、
    /// 或者因为背景颜色接近而看起来「没有手柄」。
    private var divider: some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
                .frame(maxHeight: .infinity)

            // 用三个小圆点而不是胶囊，避免和列表滚动条混淆。
            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(
                            isHoveringDivider
                                ? Color.accentColor
                                : Color(nsColor: .secondaryLabelColor).opacity(0.55)
                        )
                        .frame(width: 3, height: 3)
                }
            }
            .animation(.easeInOut(duration: 0.12), value: isHoveringDivider)
        }
        .frame(width: 12)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringDivider = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .help(Text(L.t("拖动调整详情面板宽度")))
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = width
                    }
                    guard let start = dragStartWidth else { return }
                    proposedWidth = clampWidth(start - value.translation.width)
                }
                .onEnded { _ in
                    if let proposedWidth {
                        width = proposedWidth
                        saveWidth(width)
                    }
                    dragStartWidth = nil
                    proposedWidth = nil
                }
        )
    }

    /// 拖动时的预览线：一条独立的强调色竖线和宽度提示。
    ///
    /// 原来的分隔线和握把保持不动，这条线只表示松手后分隔条会落到哪里。
    private func dragGuide(proposedWidth: CGFloat, size: CGSize) -> some View {
        let x = size.width - proposedWidth - 6

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 2, height: size.height)
                .offset(x: x - 1)

            Text("\(Int(proposedWidth))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(.separator, lineWidth: 0.5)
                }
                .offset(x: max(8, x - 46), y: size.height / 2 - 14)
        }
        .allowsHitTesting(false)
    }
}

