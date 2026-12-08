import AppKit
import SwiftUI

struct AppDetailView: View {
    @EnvironmentObject private var store: CustocubStore
    let context: SelectedAppContext?

    @State private var storyApp: AppRecord?

    var body: some View {
        Group {
            if let context {
                detail(for: context)
            } else {
                ContentUnavailableView(
                    "选择一个应用",
                    systemImage: "app.dashed",
                    description: Text("从应用列表或展示框中选择一个软件，查看详细信息。")
                )
            }
        }
        .navigationTitle("应用详情")
        .sheet(item: $storyApp) { app in
            AppStorySheet(app: app)
                .environmentObject(store)
        }
    }

    private func detail(for context: SelectedAppContext) -> some View {
        let app = context.app
        let openPath = context.galleryItem?.openPath ?? app.path
        let isInstalled = FileManager.default.fileExists(atPath: openPath)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(app: app, context: context, isInstalled: isInstalled)

                // 只保留最常用的操作；复制、展示框、档案、分享和合集都收进“更多”。
                HStack(spacing: 8) {
                    if isInstalled {
                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: openPath))
                        } label: {
                            Label("打开", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: openPath)])
                        } label: {
                            Label("在访达中显示", systemImage: "folder")
                                .labelStyle(.iconOnly)
                        }
                        .help(Text(L.t("在访达中显示")))
                    }

                    Button {
                        store.toggleFavorite(app)
                    } label: {
                        Label(
                            store.isFavorite(app) ? L.t("取消收藏") : L.t("收藏"),
                            systemImage: store.isFavorite(app) ? "star.fill" : "star"
                        )
                        .labelStyle(.iconOnly)
                        .foregroundStyle(store.isFavorite(app) ? Color.yellow : Color.primary)
                    }
                    .help(Text(L.t(store.isFavorite(app) ? "取消收藏" : "收藏")))

                    Menu {
                        Button {
                            copy(app.displayBundleIdentifier)
                        } label: {
                            Label("复制 Bundle ID", systemImage: "doc.on.doc")
                        }
                        .disabled(app.bundleIdentifier == nil)

                        if (store.activeSelection == .source(nil) || store.activeSelection == .own), isInstalled {
                            Button {
                                store.sidebarSelection = .gallery
                                store.gallerySnapshotID = nil
                                store.applySearchText("")
                                store.gallerySourceFilters = []
                                store.galleryPlatformFilters = []
                                store.galleryTypeFilters = []
                                store.galleryStatusFilters = []
                                store.selectedAppID = app.id
                            } label: {
                                Label("在展示框中查看", systemImage: "rectangle.grid.2x2")
                            }
                        }

                        Button {
                            storyApp = app
                        } label: {
                            Label("应用档案", systemImage: "clock.arrow.circlepath")
                        }

                        Button {
                            FileActions.exportShareCard(
                                app: app,
                                story: store.appStory(for: app),
                                store: store
                            )
                        } label: {
                            Label("分享卡片", systemImage: "square.and.arrow.up")
                        }

                        Divider()

                        Menu {
                            ForEach(store.collections) { collection in
                                Button {
                                    if store.isInCollection(app, collectionID: collection.id) {
                                        store.remove(app, fromCollection: collection.id)
                                    } else {
                                        store.add(app, toCollection: collection.id)
                                    }
                                } label: {
                                    if store.isInCollection(app, collectionID: collection.id) {
                                        Label(collection.name, systemImage: "checkmark")
                                    } else {
                                        Text(collection.name)
                                    }
                                }
                            }

                            if !store.collections.isEmpty {
                                Divider()
                            }

                            Button(L.t("新建合集并添加")) {
                                _ = store.createCollection(named: L.t("新合集"), containing: app)
                            }
                        } label: {
                            Label("添加到合集", systemImage: "plus.rectangle.on.folder")
                        }
                    } label: {
                        Text("更多")
                    }
                    .help(Text(L.t("更多")))

                    Spacer(minLength: 0)
                }
                .controlSize(.small)

                SectionCard(title: "基本信息") {
                    DetailRow(label: "版本", value: app.displayVersion)
                    if let previousVersion = context.previousVersion, !previousVersion.isEmpty {
                        DetailRow(label: "版本变化", value: "\(previousVersion) → \(app.displayVersion)")
                    }
                    DetailRow(label: "构建号", value: app.build ?? L.t("无"))
                    if let previousBuild = context.previousBuild {
                        DetailRow(label: "构建号变化", value: "\(previousBuild) → \(app.build ?? L.t("未知"))")
                    }
                    DetailRow(label: "Bundle ID", value: app.displayBundleIdentifier, monospaced: true)
                    if store.computesAppSizes { DetailRow(label: "大小", value: app.displaySize) }
                    DetailRow(label: "最低系统", value: app.minimumSystemVersion ?? L.t("未声明"))
                }

                SectionCard(title: "来源与平台") {
                    HStack(spacing: 8) {
                        SourceBadge(app: app)
                        PlatformBadge(platform: app.platform)
                        TypeBadge(isSystem: app.isSystemApp)
                        Spacer()
                    }
                    DetailRow(label: "来源", value: app.sourceDisplayTitle)
                    if let previousSource = context.previousSource {
                        DetailRow(
                            label: "安装来源变化",
                            value: "\(previousSource.title) → \(app.source.title)"
                        )
                    }
                    DetailRow(label: "类型", value: app.isSystemApp ? L.t("系统内置应用") : L.t("第三方应用"))
                    DetailRow(label: "架构", value: app.architectureText, monospaced: true)
                    if let steamAppID = app.steamAppID {
                        DetailRow(label: "Steam App ID", value: steamAppID, monospaced: true)
                    }
                    if let steamInstallPath = app.steamInstallPath {
                        DetailRow(label: "游戏目录", value: steamInstallPath, monospaced: true)
                    }
                    if app.source == .steam {
                        Text(!app.isSteamShortcutApp
                            ? L.t("该应用位于 Steam 库中，由 Steam 管理，体积按游戏安装目录计算。")
                            : L.t("这是 Steam 创建的启动快捷方式；游戏本体由 Steam 管理，体积按游戏安装目录计算。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if app.source == .jetbrainsToolbox {
                        Text("该应用由 JetBrains Toolbox 安装和管理。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if app.isIOSApp {
                        DetailRow(label: "运行方式", value: L.t("iPhone / iPad 应用（Apple 芯片）"))
                    }
                    if let wrapped = app.wrappedAppPath {
                        DetailRow(label: "包装路径", value: wrapped, monospaced: true)
                    }
                }

                SectionCard(title: "时间") {
                    DetailRow(label: "安装时间", value: app.installedAtText)
                    DetailRow(label: "更新时间", value: app.updatedAtText)
                    DetailRow(label: "最后扫描", value: app.lastSeenAtText)
                }

                SectionCard(title: "安装位置") {
                    DetailRow(label: "应用路径", value: app.path, monospaced: true)
                    if app.resolvedPath != app.path {
                        DetailRow(label: "实际路径", value: app.resolvedPath, monospaced: true)
                    }
                    if let executable = app.executablePath {
                        DetailRow(label: "可执行文件", value: executable, monospaced: true)
                    }
                }

                if let item = context.galleryItem, item.status == .uninstalled {
                    SectionCard(title: "展示框记录") {
                        HStack(spacing: 8) {
                            GalleryStatusBadge(status: item.status)
                            if let snapshotName = item.snapshotName {
                                Text(L.t("最后出现于快照「%@」", snapshotName))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text("这个应用当前不在磁盘上。Custocub 使用历史快照中的图标和元数据继续展示它。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if let snapshot = context.snapshot {
                    SectionCard(title: "快照信息") {
                        DetailRow(label: "快照", value: snapshot.name)
                        DetailRow(label: "保存时间", value: snapshot.createdAt.formatted(date: .long, time: .shortened))
                        if !snapshot.note.isEmpty {
                            DetailRow(label: "备注", value: snapshot.note)
                        }
                        Text("这是快照中的历史记录，不代表应用当前仍安装在磁盘上。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(18)
        }
        .hidesTopScrollEdgeEffect()
    }

    private func header(app: AppRecord, context: SelectedAppContext, isInstalled: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            AppIconView(app: app, size: 82, cornerRadius: 18)

            VStack(alignment: .leading, spacing: 7) {
                Text(store.displayName(for: app))
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)

                if hasStatusBadges(app: app, context: context) {
                    HStack(spacing: 7) {
                        // 来源/平台/类型在下方“来源与平台”里有完整说明，
                        // 这里只保留不会重复出现的状态标记，避免窄栏里被截断。
                        if store.isManagerNode(app) {
                            ManagerBadge()
                        }
                        if app.isOwn {
                            OwnAppBadge()
                        }
                        if let item = context.galleryItem, !item.isInstalled {
                            GalleryStatusBadge(status: item.status)
                        }
                        Spacer(minLength: 0)
                    }
                }

                Text(app.listSubtitle)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func hasStatusBadges(app: AppRecord, context: SelectedAppContext) -> Bool {
        store.isManagerNode(app)
            || app.isOwn
            || context.galleryItem?.status == .uninstalled
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
