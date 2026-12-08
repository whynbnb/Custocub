import AppKit
import SwiftUI

/// 应用图标圆角裁切开关。默认关闭，保持图标原始外观。
enum AppIconClipPreference {
    static let key = "clipAppIcons"
}

private struct AppIconClipModifier: ViewModifier {
    let cornerRadius: CGFloat
    @AppStorage(AppIconClipPreference.key) private var clipsIcons = false

    func body(content: Content) -> some View {
        if clipsIcons {
            content.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
        }
    }
}

extension View {
    /// 仅在用户开启「将应用图标裁切为圆角」时裁切。
    func clipAppIcon(cornerRadius: CGFloat) -> some View {
        modifier(AppIconClipModifier(cornerRadius: cornerRadius))
    }
}

struct AppIconView: View {
    let app: AppRecord
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 9

    @State private var image: NSImage?

    init(app: AppRecord, size: CGFloat = 40, cornerRadius: CGFloat = 9) {
        self.app = app
        self.size = size
        self.cornerRadius = cornerRadius
        // 带 iconData 的记录一定来自快照（实时扫描不保存图标）。
        // 即使缓存构建失败、没有 iconSnapshotID，也必须优先显示
        // 快照里保存的历史图标，而不是当前磁盘上的新图标。
        let stored = app.iconData.flatMap { NSImage(data: $0) }
        if stored != nil {
            _image = State(initialValue: stored)
        } else if let snapshotID = app.iconSnapshotID {
            _image = State(initialValue: SnapshotIconStore.cachedIcon(snapshotID: snapshotID, app: app))
        } else {
            let cached = IconProvider.shared.cachedIcon(forPath: app.path)
                ?? app.bundleIdentifier.flatMap { IconProvider.shared.cachedIcon(forBundleID: $0) }
            _image = State(initialValue: cached)
        }
    }

    /// 应用更新后 path 不变，但版本、构建号或更新时间会变化。
    /// 把它作为 task 的 id，让复用中的行重新读取新图标。
    private var iconCacheKey: String {
        let updated = app.updatedAt?.timeIntervalSince1970 ?? 0
        let snapshot = app.iconSnapshotID?.uuidString ?? ""
        return "\(app.path)|\(snapshot)|\(app.iconFingerprint ?? "")|\(app.version ?? "")|\(app.build ?? "")|\(updated)"
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else if let iconData = app.iconData, let stored = NSImage(data: iconData) {
                Image(nsImage: stored)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.22)
                    .foregroundStyle(.secondary)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: cornerRadius))
            }
        }
        .frame(width: size, height: size)
        // 圆角裁切由设置里的开关决定；关闭时保留应用图标的原始外观。
        .clipAppIcon(cornerRadius: cornerRadius)
        .task(id: iconCacheKey) {
            if let stored = app.iconData.flatMap({ NSImage(data: $0) }) {
                if image == nil {
                    image = stored
                }
                return
            }
            if let snapshotID = app.iconSnapshotID {
                if let loaded = await SnapshotIconStore.iconAsync(snapshotID: snapshotID, app: app) {
                    image = loaded
                }
                return
            }
            if let cached = IconProvider.shared.cachedIcon(forPath: app.path) {
                image = cached
                return
            }
            if let loaded = await IconProvider.shared.iconAsync(forPath: app.path) {
                image = loaded
                return
            }
            // 应用已卸载：先用扫描时缓存的图标，再退回快照里存的那份。
            if let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
               let cached = await IconProvider.shared.iconAsync(forBundleID: bundleID) {
                image = cached
                return
            }
            if image == nil, let iconData = app.iconData, let stored = NSImage(data: iconData) {
                image = stored
            }
        }
        .onChange(of: app.path) {
            guard app.iconSnapshotID == nil, app.iconData == nil else { return }
            image = IconProvider.shared.cachedIcon(forPath: app.path)
                ?? app.bundleIdentifier.flatMap { IconProvider.shared.cachedIcon(forBundleID: $0) }
        }
    }
}

struct SourceBadge: View {
    let source: AppSource
    var compact = false
    private var displayTitle: String? = nil

    init(source: AppSource, compact: Bool = false, displayTitle: String? = nil) {
        self.source = source
        self.compact = compact
        self.displayTitle = displayTitle
    }

    init(app: AppRecord, compact: Bool = false) {
        self.init(source: app.source, compact: compact, displayTitle: app.sourceDisplayTitle)
    }

    var body: some View {
        let title = displayTitle ?? source.title
        let showsUncertainty = title != source.title
        Label(compact ? source.shortTitle : source.title, systemImage: showsUncertainty ? "questionmark.circle" : source.symbol)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(source.color)
            .padding(.horizontal, compact ? 6 : 8)
            .frame(height: 22)
            .background(source.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .help(Text("\(L.t("来源")): \(title)"))
            .accessibilityLabel(Text(title))
    }
}

struct PlatformBadge: View {
    let platform: AppPlatform

    var body: some View {
        Label(platform.shortTitle, systemImage: platform.symbol)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(platform.color)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(platform.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .help(Text(platform == .universal ? L.t("通用二进制：arm64 + x86_64") : platform.title))
    }
}

struct TypeBadge: View {
    let isSystem: Bool

    var body: some View {
        Text(isSystem ? L.t("系统") : L.t("第三方"))
            .font(.caption.weight(.medium))
            .foregroundStyle(isSystem ? Color.secondary : Color.green)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(
                (isSystem ? Color.secondary : Color.green).opacity(0.1),
                in: RoundedRectangle(cornerRadius: 6)
            )
    }
}

struct GalleryStatusBadge: View {
    let status: GalleryItem.Status

    private var color: Color {
        switch status {
        case .installed: .green
        case .uninstalled: .red
        case .unverified: .secondary
        }
    }

    var body: some View {
        Label(status.title, systemImage: status.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .frame(height: 23)
            .background(
                color.opacity(0.12),
                in: Capsule()
            )
    }
}

struct ManagerBadge: View {
    var body: some View {
        Text(L.t("管理工具"))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(height: 17)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .fixedSize()
            .help(Text(L.t("该应用是此来源的管理工具，显示在该分类中，但不重复计数。")))
    }
}

/// 标记只在 Steam 库中发现、不在应用目录里的项目。
struct SteamLibraryOnlyBadge: View {
    var body: some View {
        Text(L.t("非应用目录"))
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(AppSource.steam.color)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(
                AppSource.steam.color.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 5)
            )
            .fixedSize()
            .help(Text(L.t("位于 Steam 游戏库中，不在应用目录里，体积按游戏安装目录计算。")))
            .accessibilityLabel(Text(L.t("非应用目录")))
    }
}

struct OwnAppBadge: View {
    var body: some View {
        Label("开发者的应用", systemImage: "chevron.left.forwardslash.chevron.right")
            .font(.caption.weight(.medium))
            .foregroundStyle(.purple)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct DetailRow: View {
    let label: String
    let value: String
    var monospaced = false
    /// 元数据（例如 Tap 名称）保持单行，空间不足时轻微缩小而不是换行。
    var singleLine = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(LocalizedStringKey(label))
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .leading)
            Text(value)
                .font(monospaced ? .callout.monospaced() : .callout)
                .lineLimit(singleLine ? 1 : 2)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension View {
    /// macOS 26 会在滚动内容上方自动叠一层玻璃背景；详情页不需要这条色带。
    @ViewBuilder
    func hidesTopScrollEdgeEffect() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }
}

/// 徽章悬浮提示：分类 + 完整值，与详情行保持同一套说法。
func brewBadgeHelp(_ category: String, _ value: String) -> Text {
    Text(L.t("%@：%@", L.t(category), value))
}

/// 分类标签对应的悬浮说明。
func brewTagHelp(_ tag: BrewPackageTag) -> Text {
    if tag.id.hasPrefix("format:") {
        return brewBadgeHelp("分发格式", tag.title)
    }
    if tag.id.hasPrefix("artifact:") {
        return brewBadgeHelp("内容", tag.title)
    }
    return brewBadgeHelp("功能", tag.title)
}

/// 详情页里的可点击链接行。
///
/// 显示文本可以比完整地址短（例如只显示 `.rb` 路径）；悬停时用 `help`
/// 展示完整地址，右侧按钮复制完整链接。
struct DetailLinkRow: View {
    let label: String
    let url: URL
    var text: String? = nil
    var monospaced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(LocalizedStringKey(label))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 0)

                Button {
                    BrewExport.copy(url.absoluteString)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(Text(L.t("复制链接")))
            }

            Link(destination: url) {
                Text(text ?? Self.displayText(for: url))
                    .font(monospaced ? .caption.monospaced() : .callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .help(url.absoluteString)
        }
    }

    /// 去掉协议，让长地址在窄侧栏里更容易阅读。
    static func displayText(for url: URL) -> String {
        var text = url.absoluteString
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            break
        }
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    var minHeight: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LocalizedStringKey(title))
                .font(.headline)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: minHeight ?? 0, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }
}

struct FilterBar: View {
    @EnvironmentObject private var store: CustocubStore

    private var sourcePickerSelection: Binding<AppSource?> {
        Binding(
            get: { store.sourceFilter },
            set: { newValue in
                store.sourceFilter = newValue

                // 在来源列表中操作时，让侧边栏选择保持同步。
                if store.isSourceSelection {
                    let target = SidebarSelection.source(newValue)
                    if store.sidebarSelection != target {
                        store.sidebarSelection = target
                    }
                }
            }
        )
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            DebouncedSearchField()

            if !store.searchText.isEmpty {
                Button {
                    store.applySearchText("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("清除搜索")
            }

            Divider().frame(height: 18)

            Picker("来源", selection: sourcePickerSelection) {
                Text("全部来源").tag(AppSource?.none)
                ForEach(AppSource.allCases) { source in
                    Label(source.title, systemImage: source.symbol).tag(Optional(source))
                }
            }
            .labelsHidden()
            .frame(width: 150)

            Picker("平台", selection: $store.platformFilter) {
                Text("全部平台").tag(AppPlatform?.none)
                ForEach(AppPlatform.allCases) { platform in
                    Text(platform.title).tag(Optional(platform))
                }
            }
            .labelsHidden()
            .frame(width: 118)

            Picker("类型", selection: $store.typeFilter) {
                ForEach(AppTypeFilter.allCases) { type in
                    Text(type.title).tag(type)
                }
            }
            .labelsHidden()
            .frame(width: 118)

            if store.sourceFilter != nil || store.platformFilter != nil
                || store.typeFilter != .all || !store.searchText.isEmpty {
                Button {
                    store.resetFilters()
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("清除筛选")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(.bar)
    }
}

/// 带防抖的搜索框。
///
/// 长列表在每次按键后立即重建会很卡。输入框本身保持即时反馈，
/// 停顿一小段时间后再把搜索词交给 store；清空按钮仍然立即生效。
struct DebouncedSearchField: View {
    @EnvironmentObject private var store: CustocubStore
    private let placeholder: LocalizedStringKey

    @State private var draft = ""
    @State private var pendingCommit: Task<Void, Never>?

    init(_ placeholder: LocalizedStringKey = "搜索应用、Bundle ID 或路径") {
        self.placeholder = placeholder
    }

    var body: some View {
        TextField(placeholder, text: $draft)
            .textFieldStyle(.plain)
            .onAppear {
                draft = store.searchText
            }
            .onChange(of: draft) { _, value in
                pendingCommit?.cancel()
                pendingCommit = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(160))
                    guard !Task.isCancelled else { return }
                    store.applySearchText(value)
                }
            }
            .onChange(of: store.searchText) { _, value in
                // 清空筛选或从其他页面重置搜索时，让输入框跟随 store。
                if draft != value {
                    draft = value
                }
            }
            .onDisappear {
                pendingCommit?.cancel()
            }
    }
}

/// 快照保存过程的统一反馈：保存中显示进度，完成后短暂显示成功。
///
/// 快照保存可能包含图标生成或 Homebrew 清单读取，耗时并不固定；
/// 只在侧边栏底部提示容易被忽略，因此快照页面和 Homebrew 标题栏共用这一行。
struct SnapshotSaveStatusLabel: View {
    let isSaving: Bool
    let savingText: String
    let savedMessage: String?

    var body: some View {
        if isSaving {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(savingText)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if let savedMessage {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(savedMessage)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.caption)
            .help(Text(savedMessage))
            .transition(.opacity)
        }
    }
}

struct ScanStatusView: View {
    @EnvironmentObject private var store: CustocubStore
    @EnvironmentObject private var brew: BrewStore

    var body: some View {
        HStack(spacing: 8) {
            if store.isScanning {
                ProgressView().controlSize(.small)
                Text("正在扫描…")
            } else if store.isEnriching {
                ProgressView(
                    value: Double(store.enrichmentDone),
                    total: Double(max(store.enrichmentTotal, 1))
                )
                .controlSize(.small)
                .frame(width: 54)
                Text(L.t("计算体积 %d/%d", store.enrichmentDone, store.enrichmentTotal))
            } else if store.isSavingSnapshot {
                ProgressView().controlSize(.small)
                Text("正在保存快照…")
            } else if brew.isSavingSnapshot {
                ProgressView().controlSize(.small)
                Text(L.t("正在保存 Homebrew 快照…"))
            } else if let message = brew.snapshotSavedMessage {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(message)
                    .lineLimit(1)
                    .help(Text(message))
            } else if !store.statusMessage.isEmpty {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(store.statusMessage)
                    .lineLimit(1)
                    .help(Text(store.statusMessage))
            } else {
                Image(systemName: "clock")
                Text(store.lastScanAt.map {
                    L.t("上次扫描 %@", $0.formatted(date: .omitted, time: .shortened))
                } ?? L.t("尚未扫描"))
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// 简单的自适应换行布局：子视图按行排列，放不下时自动换到下一行。
///
/// 用于依赖标签、清理项等小胶囊。
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rows: [CGFloat] = [0]
        var rowHeights: [CGFloat] = [0]

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let current = rows[rows.count - 1]
            let needed = current == 0 ? size.width : current + spacing + size.width
            if needed > maxWidth, current > 0 {
                rows.append(size.width)
                rowHeights.append(size.height)
            } else {
                rows[rows.count - 1] = needed
                rowHeights[rowHeights.count - 1] = max(rowHeights[rowHeights.count - 1], size.height)
            }
        }

        let height = rowHeights.reduce(0, +) + spacing * CGFloat(max(0, rowHeights.count - 1))
        return CGSize(width: maxWidth.isFinite ? maxWidth : rows.max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
