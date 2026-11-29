import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: CustocubStore
    @EnvironmentObject private var brew: BrewStore
    @AppStorage(AppPreferenceKey.showDeveloperApps) private var showDeveloperApps = true

    @State private var showingNewCollection = false
    @State private var newCollectionName = ""
    @State private var showingRenameCollection = false
    @State private var renameTargetID: UUID?
    @State private var renameName = ""

    private static let sourceOrder: [AppSource] = [
        .homebrew,
        .appStore,
        .appStoreIOS,
        .steam,
        .jetbrainsToolbox,
        .system,
        .manual
    ]

    /// 侧边栏选择使用自定义 Binding：只有用户点击侧边栏时才清除
    /// 当前应用选择。命令面板、详情页和新建合集等操作会先切换分区、
    /// 再选中某个应用，如果继续用 onChange 清空，会在事后把选择清掉。
    private var sidebarSelectionBinding: Binding<SidebarSelection?> {
        Binding(
            get: { store.sidebarSelection },
            set: { newValue in
                store.selectedAppID = nil
                store.sidebarSelection = newValue
                store.syncSourceFilterForSelection()
            }
        )
    }

    var body: some View {
        List(selection: sidebarSelectionBinding) {
            Section("应用") {
                SidebarRow(
                    title: "已安装应用",
                    symbol: "square.grid.2x2.fill",
                    count: store.installedCount,
                    tint: .accentColor,
                    isSelected: store.sidebarSelection == .installed
                )
                .tag(SidebarSelection.installed)

                SidebarRow(
                    title: "展示框",
                    symbol: "photo.stack.fill",
                    count: store.sidebarGalleryCount,
                    tint: .purple,
                    isSelected: store.sidebarSelection == .gallery
                )
                .tag(SidebarSelection.gallery)
                .help(Text(L.t("像收藏柜一样浏览所有软件，包括已经卸载、但仍保存在历史快照中的应用。")))

                SidebarRow(
                    title: "新安装",
                    symbol: "plus.app.fill",
                    count: store.newlyInstalledCount,
                    tint: .teal,
                    isSelected: store.sidebarSelection == .newlyInstalled
                )
                .tag(SidebarSelection.newlyInstalled)
                .help(Text(L.t("最近一次快照之后新安装的应用")))

                SidebarRow(
                    title: "已更新",
                    symbol: "arrow.up.circle.fill",
                    count: store.updatedCount,
                    tint: .blue,
                    isSelected: store.sidebarSelection == .updated
                )
                .tag(SidebarSelection.updated)
                .help(Text(L.t("与最近一次快照对比，版本发生变化的应用")))

                SidebarRow(
                    title: "已卸载",
                    symbol: "archivebox.fill",
                    count: store.uninstalledSinceLastSnapshotCount,
                    tint: .red,
                    isSelected: store.sidebarSelection == .uninstalled
                )
                .tag(SidebarSelection.uninstalled)
                .help(Text(L.t("最近一次快照里记录过、但当前没有安装的应用")))

                SidebarRow(
                    title: "洞察",
                    symbol: "chart.xyaxis.line",
                    count: 0,
                    tint: .indigo,
                    isSelected: store.sidebarSelection == .insights
                )
                .tag(SidebarSelection.insights)
                .help(Text(L.t("基于当前扫描和历史快照的只读统计")))
            }

            Section("合集") {
                SidebarRow(
                    title: "收藏",
                    symbol: "star.fill",
                    count: store.favoriteCount,
                    tint: .yellow,
                    isSelected: store.sidebarSelection == .favorites
                )
                .tag(SidebarSelection.favorites)
                .help(Text(L.t("收藏的应用")))

                ForEach(store.collections) { collection in
                    SidebarRow(
                        title: collection.name,
                        symbol: "square.stack.3d.up.fill",
                        count: store.collectionItemCount(collection),
                        tint: .indigo,
                        isSelected: store.sidebarSelection == .collection(collection.id),
                        localizesTitle: false
                    )
                    .tag(SidebarSelection.collection(collection.id))
                    .help(Text(L.t("自定义合集")))
                    .contextMenu {
                        Button(L.t("重命名合集…")) {
                            renameTargetID = collection.id
                            renameName = collection.name
                            showingRenameCollection = true
                        }
                        Button(L.t("删除合集"), role: .destructive) {
                            store.deleteCollection(id: collection.id)
                        }
                    }
                }

                Button {
                    newCollectionName = ""
                    showingNewCollection = true
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "plus.circle")
                            .frame(width: 18)
                        Text("新建合集…")
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }

            // 功能关闭或未安装时不显示入口，彻底关闭 Homebrew 相关界面。
            if brew.isAvailable {
                Section("Homebrew") {
                    SidebarRow(
                        title: "Homebrew 包",
                        symbol: "mug.fill",
                        count: brew.packageCount,
                        tint: AppSource.homebrew.color,
                        isSelected: store.sidebarSelection == .brew
                    )
                    .tag(SidebarSelection.brew)
                    .help(Text(L.t("独立管理 Formula、Cask、服务和清理。")))

                    SidebarRow(
                        title: "Homebrew 快照",
                        symbol: "camera.fill",
                        count: brew.snapshots.count,
                        tint: .orange,
                        isSelected: store.sidebarSelection == .brewSnapshots
                    )
                    .tag(SidebarSelection.brewSnapshots)
                    .help(Text(L.t("记录和比较 Formula、Cask 的历史快照。")))
                }
            }

            Section("来源") {
                SidebarRow(
                    title: "全部来源",
                    symbol: "tray.full.fill",
                    count: store.installedCount,
                    tint: .accentColor,
                    isSelected: store.sidebarSelection == .source(nil)
                )
                .tag(SidebarSelection.source(nil))

                ForEach(Self.sourceOrder, id: \.self) { source in
                    if source == .system, showDeveloperApps, store.ownAppCount > 2 {
                        SidebarRow(
                            title: "开发者的应用",
                            symbol: "chevron.left.forwardslash.chevron.right",
                            count: store.ownManualCount,
                            tint: .purple,
                            isSelected: store.sidebarSelection == .own
                        )
                        .tag(SidebarSelection.own)
                        .help(Text(L.t("开发者的应用筛选说明")))
                    }

                    if store.sourceCounts[source, default: 0] > 0 {
                        SidebarRow(
                            title: source.title,
                            symbol: source.symbol,
                            count: store.sourceCounts[source, default: 0],
                            tint: source.color,
                            isSelected: store.sidebarSelection == .source(source)
                        )
                        .tag(SidebarSelection.source(source))
                    }
                }
            }

            Section("快照") {
                ForEach(store.snapshots) { snapshot in
                    SnapshotSidebarRow(snapshot: snapshot)
                        .tag(SidebarSelection.snapshot(snapshot.id))
                        .contextMenu {
                            Button("导出快照…") {
                                FileActions.export(snapshot: snapshot, store: store)
                            }
                            Divider()
                            Button("删除快照", role: .destructive) {
                                store.deleteSnapshot(id: snapshot.id)
                            }
                        }
                }

                if store.snapshots.isEmpty {
                    Text("尚未保存快照")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Custocub")
        .safeAreaInset(edge: .bottom) {
            ScanStatusView()
        }
        .onChange(of: brew.isAvailable) { _, available in
            // Homebrew 入口被隐藏时，避免停留在已不可见的页面。
            if !available && (store.activeSelection == .brew || store.activeSelection == .brewSnapshots) {
                store.sidebarSelection = .installed
                store.selectedAppID = nil
            }
        }
        .onChange(of: showDeveloperApps) { _, isVisible in
            if !isVisible && store.activeSelection == .own {
                store.sidebarSelection = .installed
                store.selectedAppID = nil
            }
        }
        .alert("新建合集", isPresented: $showingNewCollection) {
            TextField("合集名称", text: $newCollectionName)
            Button("创建") {
                let id = store.createCollection(named: newCollectionName)
                store.sidebarSelection = .collection(id)
                store.selectedAppID = nil
                newCollectionName = ""
            }
            Button("取消", role: .cancel) {
                newCollectionName = ""
            }
        } message: {
            Text("给这个合集起一个名字，例如「开发工具」或「必装应用」。")
        }
        .alert("重命名合集", isPresented: $showingRenameCollection) {
            TextField("合集名称", text: $renameName)
            Button("保存") {
                if let renameTargetID {
                    store.renameCollection(id: renameTargetID, name: renameName)
                }
                renameTargetID = nil
            }
            Button("取消", role: .cancel) {
                renameTargetID = nil
            }
        }
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let count: Int
    let tint: Color
    var isSelected = false
    var localizesTitle = true

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
                .frame(width: 18)
                .fixedSize()
                .foregroundStyle(isSelected ? Color.white : tint)
            if localizesTitle {
                Text(LocalizedStringKey(title))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(verbatim: title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if count > 0 {
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .clipped()
    }
}

private struct SnapshotSidebarRow: View {
    let snapshot: AppSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "camera.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(snapshot.name)
                    .lineLimit(1)
                    .fontWeight(.medium)
            }
            HStack(spacing: 5) {
                Text(snapshot.createdAt, format: .dateTime.month().day().hour().minute())
                Text("·")
                Text(L.t("%d 个", snapshot.appCount))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
        .clipped()
    }
}
