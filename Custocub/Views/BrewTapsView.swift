import AppKit
import SwiftUI

/// Homebrew Tap 管理：添加第三方 Tap、查看信任状态与本地目录。
struct BrewTapsView: View {
    @EnvironmentObject private var brew: BrewStore

    @State private var newTap = ""
    @State private var searchText = ""
    @State private var kindFilter: BrewPackageKind?
    @State private var selectedPackageID: String?
    @State private var pendingAction: TapAction?
    @State private var showsTerminal = false
    @State private var showsDiscovery = false

    private enum TapAction: Identifiable {
        case install(BrewCatalogEntry)
        case remove(BrewTapInfo)
        case trust(BrewTapInfo)
        case untrust(BrewTapInfo)

        var id: String {
            switch self {
            case .install(let entry): "install:\(entry.id)"
            case .remove(let tap): "remove:\(tap.name)"
            case .trust(let tap): "trust:\(tap.name)"
            case .untrust(let tap): "untrust:\(tap.name)"
            }
        }

        var title: String {
            switch self {
            case .install(let entry): L.t("安装 %@？", entry.name)
            case .remove(let tap): L.t("移除 Tap %@？", tap.name)
            case .trust(let tap): L.t("信任 Tap %@？", tap.name)
            case .untrust(let tap): L.t("取消信任 Tap %@？", tap.name)
            }
        }

        var message: String {
            switch self {
            case .install(let entry):
                L.t("会执行 %@。已安装的包不受影响。", entry.installCommand)
            case .remove(let tap):
                L.t("会执行 brew untap %@，删除本地克隆的 Tap 仓库。已安装的包不会被卸载。", tap.name)
            case .trust(let tap):
                L.t("信任「%@」后，Homebrew 会允许加载其中的 Formula、Cask 和命令。此操作只写入 Homebrew 的信任记录，不会执行 Tap 中的脚本。", tap.name)
            case .untrust(let tap):
                L.t("取消信任后，Homebrew 7 将拒绝加载「%@」中的包。已安装的包不受影响。", tap.name)
            }
        }

        var buttonTitle: String {
            switch self {
            case .install: L.t("安装")
            case .remove: L.t("移除 Tap")
            case .trust: L.t("信任")
            case .untrust: L.t("取消信任")
            }
        }

        var isDestructive: Bool {
            if case .remove = self { return true }
            return false
        }
    }

    private var trimmedInput: String {
        newTap.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canAdd: Bool {
        !trimmedInput.isEmpty && brew.isAvailable && !brew.isRunningCommand
    }

    private var selectedTap: BrewTapInfo? { brew.selectedTap }

    private var filteredPackages: [BrewCatalogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return brew.selectedTapPackages
            .filter { entry in
                (kindFilter == nil || entry.kind == kindFilter)
                    && (query.isEmpty || entry.matches(query: query))
            }
            .sorted {
                let order = $0.title.localizedStandardCompare($1.title)
                if order != .orderedSame { return order == .orderedAscending }
                let nameOrder = $0.name.localizedStandardCompare($1.name)
                if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                return $0.kind == .formula && $1.kind != .formula
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if let error = brew.tapError {
                errorBanner(error)
                Divider()
            }

            if !brew.isAvailable {
                ContentUnavailableView(
                    L.t("Homebrew 功能当前不可用"),
                    systemImage: "link.badge.plus",
                    description: Text(L.t("开启 Homebrew 功能后才能添加和管理 Tap。"))
                )
            } else if !brew.hasLoadedTaps && brew.tapError == nil {
                loadingView
            } else if brew.taps.isEmpty {
                emptyView
            } else {
                GeometryReader { geometry in
                    HSplitView {
                        tapList
                            .frame(minWidth: 220, idealWidth: 270, maxWidth: 340, maxHeight: .infinity)
                        tapDetail
                            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Homebrew Tap")
        .task {
            await brew.loadTaps()
            if let name = brew.selectedTapName {
                await brew.loadTapPackages(for: name)
            }
        }
        .onChange(of: brew.selectedTapName) { _, name in
            guard let name else { return }
            searchText = ""
            kindFilter = nil
            selectedPackageID = nil
            Task { await brew.loadTapPackages(for: name) }
        }
        .sheet(isPresented: $showsTerminal) {
            BrewConsoleView()
                .environmentObject(brew)
        }
        .sheet(isPresented: $showsDiscovery) {
            BrewTapDiscoveryView()
                .environmentObject(brew)
        }
        .confirmationDialog(
            pendingAction?.title ?? "",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let action = pendingAction {
                Button(action.buttonTitle, role: action.isDestructive ? .destructive : nil) {
                    pendingAction = nil
                    Task { await perform(action) }
                }
            }
            Button(L.t("取消"), role: .cancel) { pendingAction = nil }
        } message: {
            Text(pendingAction?.message ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.rectangle.on.folder")
                .foregroundStyle(.secondary)

            TextField(L.t("输入 user/repo 或 GitHub 仓库地址"), text: $newTap)
                .textFieldStyle(.plain)
                .font(.callout)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .frame(minWidth: 180, idealWidth: 260, maxWidth: 320)
                .onSubmit(addTap)

            Button {
                addTap()
            } label: {
                Label(L.t("添加 Tap"), systemImage: "plus")
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .disabled(!canAdd)
            .help(Text(L.t("添加后会克隆 Tap 仓库，并在右侧列出其中的 Formula 与 Cask。需要使用自定义远端时，输入 Tap 名和 Git 地址（用空格分隔）。")))

            if brew.isLoadingTaps {
                ProgressView().controlSize(.small)
            }

            Button {
                Task { await brew.loadTaps(force: true) }
            } label: {
                Label(L.t("刷新"), systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .disabled(brew.isLoadingTaps || brew.isRunningCommand)
            .help(Text(L.t("重新读取已安装的 Tap 列表和本地目录。")))

            Button {
                showsDiscovery = true
            } label: {
                Label(L.t("发现 Tap"), systemImage: "sparkles")
            }
            .controlSize(.small)
            .disabled(!brew.isAvailable || brew.isRunningCommand)
            .help(Text(L.t("按最近 30 天安装量查找可添加的第三方 Tap。")))

            Button {
                showsTerminal = true
            } label: {
                Label(L.t("命令日志"), systemImage: "terminal")
            }
            .controlSize(.small)

            Spacer()

            HStack(spacing: 10) {
                Label(L.t("%d 个 Tap", brew.taps.count), systemImage: "link")
                Label(
                    L.t("%d 个包", brew.taps.reduce(0) { $0 + $1.packageCount }),
                    systemImage: "shippingbox"
                )
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize()
        }
        .frame(height: 40)
        .padding(.horizontal, 16)
        .background(.bar)
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(error)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                brew.clearTapError()
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(Text(L.t("关闭")))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
    }

    private func addTap() {
        let input = newTap
        Task {
            if await brew.addTap(input) {
                newTap = ""
            }
        }
    }

    private func perform(_ action: TapAction) async {
        switch action {
        case .install(let entry):
            await brew.install(entry)
        case .remove(let tap):
            await brew.removeTap(tap)
        case .trust(let tap):
            await brew.setTapTrust(tap, trusted: true)
        case .untrust(let tap):
            await brew.setTapTrust(tap, trusted: false)
        }
    }

    // MARK: - 状态页面

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(L.t("正在读取已安装的 Tap…"))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label(L.t("还没有添加 Tap"), systemImage: "link.badge.plus")
        } description: {
            Text(L.t("在顶部输入 user/repo 或 GitHub 仓库地址。添加后会克隆仓库，并在这里列出其中的 Formula 与 Cask。"))
        } actions: {
            Button(L.t("刷新列表")) {
                Task { await brew.loadTaps(force: true) }
            }
            .buttonStyle(.bordered)
            .disabled(brew.isLoadingTaps)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tapList: some View {
        List(selection: $brew.selectedTapName) {
            ForEach(brew.taps) { tap in
                TapListRow(tap: tap)
                    .tag(tap.name)
                    .contextMenu {
                        contextMenu(for: tap)
                    }
            }
        }
        .listStyle(.inset)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.caption2)
                Text(L.t("第三方 Tap 需要先信任，才能安装其中的包。"))
                    .font(.caption2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }

    @ViewBuilder
    private func contextMenu(for tap: BrewTapInfo) -> some View {
        Button(L.t("复制 Tap 名称")) {
            BrewExport.copy(tap.name)
        }

        if let url = tap.repositoryURL {
            Button(L.t("打开仓库")) {
                NSWorkspace.shared.open(url)
            }
        }

        if let path = tap.path, FileManager.default.fileExists(atPath: path) {
            Button(L.t("在访达中显示")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }

        Divider()

        Button(L.t("刷新此 Tap 的目录")) {
            Task { await brew.loadTapPackages(for: tap.name, force: true) }
        }

        if !tap.isOfficial {
            if tap.isTrusted {
                Button(L.t("取消信任")) {
                    pendingAction = .untrust(tap)
                }
            } else {
                Button(L.t("信任此 Tap")) {
                    pendingAction = .trust(tap)
                }
            }

            Divider()

            Button(L.t("移除 Tap"), role: .destructive) {
                pendingAction = .remove(tap)
            }
        }
    }

    // MARK: - 详情

    @ViewBuilder
    private var tapDetail: some View {
        if let tap = selectedTap {
            VStack(spacing: 0) {
                tapSummary(tap)
                Divider()
                packageFilterBar(tap)
                Divider()
                packageContent(tap)
            }
        } else {
            ContentUnavailableView(
                L.t("选择一个 Tap"),
                systemImage: "link",
                description: Text(L.t("从左侧选择 Tap，查看信任状态、仓库位置与其中的包。"))
            )
        }
    }

    private func tapSummary(_ tap: BrewTapInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: tap.isOfficial ? "checkmark.seal.fill" : "link")
                    .font(.title3)
                    .foregroundStyle(tap.isOfficial ? .blue : .secondary)

                Text(tap.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tap.name)

                if tap.isOfficial {
                    tag(L.t("官方"), color: .blue)
                }
                tag(
                    tap.isTrusted ? L.t("已信任") : L.t("未信任"),
                    color: tap.isTrusted ? .green : .orange
                )

                Spacer(minLength: 8)

                Menu {
                    Button(L.t("复制 Tap 名称")) {
                        BrewExport.copy(tap.name)
                    }

                    if let url = tap.repositoryURL {
                        Button(L.t("打开仓库")) {
                            NSWorkspace.shared.open(url)
                        }
                    }

                    if let path = tap.path, FileManager.default.fileExists(atPath: path) {
                        Button(L.t("在访达中显示")) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                    }

                    Divider()

                    Button(L.t("刷新此 Tap 的目录")) {
                        Task { await brew.loadTapPackages(for: tap.name, force: true) }
                    }

                    if !tap.isOfficial {
                        if tap.isTrusted {
                            Button(L.t("取消信任")) {
                                pendingAction = .untrust(tap)
                            }
                        } else {
                            Button(L.t("信任此 Tap")) {
                                pendingAction = .trust(tap)
                            }
                        }

                        Divider()

                        Button(L.t("移除 Tap"), role: .destructive) {
                            pendingAction = .remove(tap)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(Text(L.t("更多操作")))
            }

            VStack(alignment: .leading, spacing: 8) {
                if let url = tap.repositoryURL {
                    DetailLinkRow(label: "仓库", url: url)
                } else if let remote = tap.remote {
                    DetailRow(label: "仓库", value: remote, monospaced: true, singleLine: true)
                }

                DetailRow(
                    label: "本地路径",
                    value: tap.path ?? L.t("未知"),
                    monospaced: true,
                    singleLine: true
                )

                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        DetailRow(label: "Formula", value: "\(tap.formulaCount)")
                        DetailRow(label: "Cask", value: "\(tap.caskCount)")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        DetailRow(label: "分支", value: tap.branch ?? "—")
                        DetailRow(
                            label: "最近提交",
                            value: tap.localizedLastCommit(locale: LocalizationManager.shared.locale) ?? "—"
                        )
                        if let head = tap.headShort {
                            DetailRow(label: "HEAD", value: head, monospaced: true, singleLine: true)
                        }
                    }
                }
            }

            if !tap.isOfficial && !tap.isTrusted {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L.t("此 Tap 未受信任"))
                            .font(.callout.weight(.medium))
                        Text(L.t("Homebrew 7 默认拒绝加载未受信任 Tap 中的包。信任后才能安装下方的包。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button(L.t("信任")) {
                        pendingAction = .trust(tap)
                    }
                    .controlSize(.small)
                    .disabled(brew.isRunningCommand)
                }
                .padding(10)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(color.opacity(0.13), in: Capsule())
            .fixedSize()
    }

    private func packageFilterBar(_ tap: BrewTapInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField(L.t("搜索此 Tap 中的包"), text: $searchText)
                .textFieldStyle(.plain)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(Text(L.t("清除搜索")))
            }

            Divider().frame(height: 18)

            Picker(L.t("类型"), selection: $kindFilter) {
                Text(L.t("全部")).tag(Optional<BrewPackageKind>.none)
                ForEach(BrewPackageKind.allCases) { kind in
                    Text(kind.title).tag(Optional(kind))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            Spacer(minLength: 8)

            if brew.isLoadingSelectedTapPackages {
                ProgressView().controlSize(.small)
            }

            Text(L.t("显示 %d / %d", filteredPackages.count, brew.selectedTapPackages.count))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(height: 40)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func packageContent(_ tap: BrewTapInfo) -> some View {
        if !brew.hasLoadedSelectedTapPackages {
            VStack(spacing: 12) {
                ProgressView()
                Text(L.t("正在读取「%@」的本地目录…", tap.name))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredPackages.isEmpty {
            ContentUnavailableView {
                Label(L.t("没有找到包"), systemImage: "shippingbox")
            } description: {
                Text(searchText.isEmpty
                    ? L.t("这个 Tap 的本地目录里没有 Formula 或 Cask。")
                    : L.t("请调整搜索内容或类型筛选。"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            BrewTapPackageTable(
                entries: filteredPackages,
                selection: $selectedPackageID,
                tap: tap,
                isInstalled: { brew.isInstalled($0) },
                canInstall: !brew.isRunningCommand && (tap.isOfficial || tap.isTrusted),
                onInstall: { pendingAction = .install($0) }
            )
            .contextMenu(forSelectionType: String.self) { ids in
                packageContextMenu(ids: ids)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func packageContextMenu(ids: Set<String>) -> some View {
        let selected = filteredPackages.filter { ids.contains($0.id) }
        if let entry = selected.first {
            Button(L.t("复制安装命令")) {
                BrewExport.copy(entry.installCommand)
            }
            Button(L.t("复制包名")) {
                BrewExport.copy(entry.name)
            }

            Divider()

            if brew.isInstalled(entry) {
                Button(L.t("查看已安装详情")) {
                    brew.revealInstalled(entry)
                }
            } else {
                Button(L.t("安装")) {
                    pendingAction = .install(entry)
                }
                .disabled(brew.isRunningCommand || !(selectedTap?.isOfficial ?? false) && !(selectedTap?.isTrusted ?? false))
            }

            if let url = entry.homepageLink {
                Button(L.t("打开主页")) {
                    NSWorkspace.shared.open(url)
                }
            }

            Divider()

            if let url = entry.definitionLink {
                Button(L.t("查看包定义（.rb）")) {
                    NSWorkspace.shared.open(url)
                }
            } else {
                Button(L.t("查看包定义")) {
                    Task {
                        await brew.run(
                            L.t("查看 %@ 详情", entry.name),
                            arguments: ["info", entry.commandName]
                        )
                    }
                }
            }
        } else {
            Text(L.t("未选择包"))
        }
    }
}

// MARK: - Tap 列表行

private struct TapListRow: View {
    let tap: BrewTapInfo

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: tap.isOfficial ? "checkmark.seal.fill" : "link")
                .foregroundStyle(tap.isOfficial ? .blue : .secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tap.name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if tap.isOfficial {
                        Text(L.t("官方"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 5)
                            .frame(height: 16)
                            .background(Color.blue.opacity(0.12), in: Capsule())
                    }
                }

                if let remote = tap.remoteLabel {
                    Text(remote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Text(L.t("%d 个包", tap.packageCount))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)

            if !tap.isOfficial {
                Image(systemName: tap.isTrusted ? "checkmark.shield.fill" : "exclamationmark.shield")
                    .foregroundStyle(tap.isTrusted ? .green : .orange)
                    .help(Text(tap.isTrusted ? L.t("已信任") : L.t("未信任")))
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Tap 包表格

private struct BrewTapPackageTable: View {
    let entries: [BrewCatalogEntry]
    @Binding var selection: String?
    let tap: BrewTapInfo
    let isInstalled: (BrewCatalogEntry) -> Bool
    let canInstall: Bool
    let onInstall: (BrewCatalogEntry) -> Void

    var body: some View {
        Table(of: BrewCatalogEntry.self, selection: $selection) {
            TableColumn("包") { entry in
                HStack(spacing: 9) {
                    Image(systemName: entry.kind.symbol)
                        .foregroundStyle(entry.kind.color)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(entry.title)
                                .lineLimit(1)
                            if entry.isDeprecated {
                                BrewCatalogBadge(text: L.t("已弃用"), color: .orange)
                            }
                            if entry.isDisabled {
                                BrewCatalogBadge(text: L.t("已停用"), color: .red)
                            }
                            if isInstalled(entry) {
                                BrewCatalogBadge(text: L.t("已安装"), color: .green)
                            }
                            ForEach(entry.classificationTags) { tag in
                                BrewCapsuleTag(tag: tag)
                            }
                        }
                        Text(entry.summary ?? entry.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 3)
                }
            }
            .width(min: 240, ideal: 360, max: 560)

            TableColumn("类型") { entry in
                Text(entry.kind.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(entry.kind.color)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(entry.kind.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            }
            .width(min: 70, ideal: 82, max: 110)

            TableColumn("版本") { entry in
                Text(entry.latestVersion ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .width(min: 70, ideal: 90, max: 140)

            TableColumn("操作") { entry in
                if isInstalled(entry) {
                    Label(L.t("已安装"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                } else if !tap.isOfficial && !tap.isTrusted {
                    Label(L.t("未信任"), systemImage: "exclamationmark.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .help(Text(L.t("信任此 Tap 后才能安装。")))
                } else {
                    Button(L.t("安装")) {
                        onInstall(entry)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .disabled(!canInstall)
                    .help(Text(L.t("安装 %@", entry.name)))
                }
            }
            .width(min: 60, ideal: 72, max: 96)
        } rows: {
            ForEach(entries) { entry in
                TableRow(entry)
            }
        }
    }
}
