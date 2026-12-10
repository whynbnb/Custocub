import AppKit
import SwiftUI

/// Homebrew 最新上架：列出首次出现在本地目录历史中的包。
///
/// 数据直接来自已缓存的 Homebrew 目录。每次目录更新时对比包名集合，
/// 把新出现的包记录下来，不额外请求 GitHub 或其他服务。
struct BrewLatestView: View {
    @EnvironmentObject private var brew: BrewStore

    @State private var kindFilter: BrewPackageKind?
    @State private var range: BrewLatestRange = .month
    @State private var renameFilter: BrewLatestRenameFilter = .all
    @State private var confirmInstall: BrewCatalogEntry?
    @State private var confirmGitDownload = false

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()

            if !brew.isAvailable {
                ContentUnavailableView(
                    L.t("Homebrew 功能当前不可用"),
                    systemImage: "sparkles",
                    description: Text(L.t("开启 Homebrew 功能后才能浏览新上架的包。"))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if brew.newCatalogEntries.isEmpty {
                if brew.isLoadingCatalog || !brew.hasAttemptedCatalogLoad {
                    loadingView
                } else {
                    emptyState
                }
            } else if filteredEntries.isEmpty {
                // 空状态必须自己占满剩余空间，否则外层 VStack 会把筛选栏一起居中。
                ContentUnavailableView(
                    L.t("没有符合条件的包"),
                    systemImage: "sparkles",
                    description: Text(noResultsDescription)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Homebrew 最新上架")
        .task {
            // 目录用于发现新包；下载量只用于右侧详情，可并行读取。
            async let catalog: Void = brew.loadCatalog()
            async let popularity: Void = brew.loadPopularity()
            _ = await (catalog, popularity)
            // 目录缓存未过期时也检查一次 brew 自己的更新记录。
            brew.refreshLocalUpdateIndex()

            // 已有本地 tap 或浅克隆时直接读取；fetch 有冷却，避免每次打开都联网。
            if !BrewGitHistoryService.needsDownload {
                await brew.readGitHistory()
            }
        }
        .confirmationDialog(
            L.t("安装 %@？", confirmInstall?.name ?? ""),
            isPresented: Binding(
                get: { confirmInstall != nil },
                set: { if !$0 { confirmInstall = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let entry = confirmInstall {
                Button(L.t("安装")) {
                    confirmInstall = nil
                    Task { await brew.install(entry) }
                }
            }
            Button(L.t("取消"), role: .cancel) { confirmInstall = nil }
        } message: {
            Text(L.t("会执行 %@。已安装的包不受影响。", confirmInstall?.installCommand ?? ""))
        }
        .confirmationDialog(
            L.t("读取 Git 历史？"),
            isPresented: $confirmGitDownload,
            titleVisibility: .visible
        ) {
            Button(L.t("下载并读取")) {
                confirmGitDownload = false
                Task { await brew.readGitHistory(force: true) }
            }
            Button(L.t("取消"), role: .cancel) { confirmGitDownload = false }
        } message: {
            Text(L.t("没有找到本地 Homebrew tap。首次需要下载约 130 MB 的仓库历史，之后只做增量更新。"))
        }
    }

    private var filteredEntries: [BrewCatalogEntry] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -range.days, to: Date()) ?? Date()

        return brew.newCatalogEntries.filter { entry in
            if let kindFilter, entry.kind != kindFilter {
                return false
            }
            switch renameFilter {
            case .all:
                break
            case .only:
                if brew.renamedFrom(for: entry) == nil { return false }
            case .hidden:
                if brew.renamedFrom(for: entry) != nil { return false }
            }
            guard let firstSeen = brew.firstSeenDate(for: entry) else { return false }
            return firstSeen >= cutoff
        }
    }

    private var noResultsDescription: String {
        switch renameFilter {
        case .only:
            L.t("这段时间没有重命名的包。")
        case .all, .hidden:
            L.t("这段时间没有新上架的包。")
        }
    }

    /// 两个复选框互斥：勾选一个会自动取消另一个。
    private var onlyRenamedBinding: Binding<Bool> {
        Binding(
            get: { renameFilter == .only },
            set: { isOn in
                if isOn {
                    renameFilter = .only
                } else if renameFilter == .only {
                    renameFilter = .all
                }
            }
        )
    }

    private var hidesRenamedBinding: Binding<Bool> {
        Binding(
            get: { renameFilter == .hidden },
            set: { isOn in
                if isOn {
                    renameFilter = .hidden
                } else if renameFilter == .hidden {
                    renameFilter = .all
                }
            }
        )
    }

    // MARK: - 顶部筛选

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Text(L.t("类型"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("类型", selection: $kindFilter) {
                    Text(L.t("全部")).tag(BrewPackageKind?.none)
                    ForEach(BrewPackageKind.allCases) { kind in
                        Text(kind.title).tag(Optional(kind))
                    }
                }
                .labelsHidden()
                .frame(width: 90)
            }

            HStack(spacing: 5) {
                Text(L.t("时间"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("时间", selection: $range) {
                    ForEach(BrewLatestRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
                .help(Text(L.t("按首次收录时间筛选")))
            }

            Toggle(L.t("只看重命名"), isOn: onlyRenamedBinding)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help(Text(L.t("只显示由旧名称重命名而来的包。")))
                .fixedSize()

            Toggle(L.t("隐藏重命名"), isOn: hidesRenamedBinding)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help(Text(L.t("隐藏由旧名称重命名而来的包。")))
                .fixedSize()

            if brew.isReadingGitHistory {
                ProgressView().controlSize(.small)
                Text(L.t("正在读取 Git 历史…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Button {
                    if BrewGitHistoryService.needsDownload {
                        confirmGitDownload = true
                    } else {
                        Task { await brew.readGitHistory(force: true) }
                    }
                } label: {
                    Label(L.t("读取 Git 历史"), systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help(Text(L.t("从本地 Homebrew Git 仓库读取最近 60 天的上架记录。没有本地 tap 时首次需要下载约 130 MB。")))
            }

            if brew.gitHistoryError != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help(Text(brew.gitHistoryError ?? ""))
            }

            Text(L.t("日期为首次出现在目录中的时间"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 0)

            Text(L.t("显示 %d 个", filteredEntries.count))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()

            if brew.isLoadingCatalog {
                ProgressView().controlSize(.small)
            }

            Button {
                Task { await brew.loadCatalog(force: true) }
            } label: {
                Label(L.t("刷新目录"), systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.plain)
            .help(Text(L.t("重新下载 Homebrew 目录并检查新上架的包。")))
            .disabled(brew.isLoadingCatalog)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(.bar)
    }

    // MARK: - 状态视图

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(L.t("正在读取 Homebrew 目录…"))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(L.t("还没有记录到新上架的包"), systemImage: "sparkles")
        } description: {
            Text(emptyDescription)
        } actions: {
            Button(L.t("刷新目录")) {
                Task { await brew.loadCatalog(force: true) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(brew.isLoadingCatalog)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyDescription: String {
        if let startedAt = brew.newCatalogStartedAt {
            return L.t(
                "每次更新 Homebrew 目录时，新出现的包会记录在这里。记录开始于 %@。",
                startedAt.formatted(date: .abbreviated, time: .omitted)
            )
        }
        return L.t("每次更新 Homebrew 目录时，新出现的包会记录在这里。")
    }

    // MARK: - 表格

    private var table: some View {
        Table(of: BrewCatalogEntry.self, selection: $brew.selectedCatalogEntryID) {
            TableColumn("包") { entry in
                HStack(spacing: 9) {
                    Image(systemName: entry.kind.symbol)
                        .foregroundStyle(entry.kind.color)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(entry.title)
                                .lineLimit(1)
                            if brew.isInstalled(entry) {
                                BrewCatalogBadge(text: L.t("已安装"), color: .green)
                            }
                            if let oldName = brew.renamedFrom(for: entry) {
                                BrewCatalogBadge(text: L.t("重命名"), color: .purple)
                                    .help(Text(L.t("重命名自 %@", oldName)))
                            }
                            ForEach(entry.classificationTags) { tag in
                                BrewCapsuleTag(tag: tag)
                            }
                            if let tapTag = entry.tapTag {
                                BrewCapsuleTag(tag: tapTag)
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
            .width(min: 260, ideal: 380, max: 560)

            TableColumn("类型") { entry in
                Text(entry.kind.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(entry.kind.color)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(entry.kind.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            }
            .width(min: 70, ideal: 82, max: 110)

            TableColumn("收录时间") { entry in
                if let date = brew.firstSeenDate(for: entry) {
                    Text(date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("—")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .width(min: 100, ideal: 125, max: 160)

            TableColumn("版本") { entry in
                Text(entry.latestVersion ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .width(min: 70, ideal: 90, max: 140)

            TableColumn("操作") { entry in
                if brew.isInstalled(entry) {
                    Label(L.t("已安装"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                } else {
                    Button(L.t("安装")) {
                        confirmInstall = entry
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .disabled(brew.isRunningCommand)
                    .help(Text(L.t("安装 %@", entry.name)))
                }
            }
            .width(min: 58, ideal: 68, max: 88)
        } rows: {
            ForEach(filteredEntries) { entry in
                TableRow(entry)
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            guard let id = ids.first, let entry = brew.catalogEntry(id: id) else { return }
            if brew.isInstalled(entry) {
                brew.revealInstalled(entry)
            } else {
                confirmInstall = entry
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<String>) -> some View {
        if let entry = ids.compactMap({ brew.catalogEntry(id: $0) }).first {
            Button(L.t("复制安装命令")) {
                brew.copyInstallCommand(entry)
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
                    confirmInstall = entry
                }
            }

            if let url = entry.homepage.flatMap(URL.init(string:)) {
                Button(L.t("打开主页")) {
                    NSWorkspace.shared.open(url)
                }
            }
        } else {
            Text(L.t("未选择包"))
        }
    }
}

private enum BrewLatestRenameFilter {
    case all
    case only
    case hidden
}

private enum BrewLatestRange: String, CaseIterable, Identifiable {
    case week
    case month
    case twoMonths

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: L.t("最近 7 天")
        case .month: L.t("最近 30 天")
        case .twoMonths: L.t("最近 60 天")
        }
    }

    var days: Int {
        switch self {
        case .week: 7
        case .month: 30
        case .twoMonths: 60
        }
    }
}
