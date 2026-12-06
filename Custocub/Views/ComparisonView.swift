import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ComparisonView: View {
    @EnvironmentObject private var store: CustocubStore
    @EnvironmentObject private var brew: BrewStore
    @Environment(\.dismiss) private var dismiss

    @State private var olderID: UUID?
    @State private var newerID: UUID?
    @State private var kindFilter: AppChange.Kind?
    @State private var sourceFilter: AppSource?
    @State private var searchText = ""
    @State private var showsCasks = false

    private var caskChanges: [BrewCaskChange] {
        guard let older = caskSnapshot(olderSnapshot),
              let newer = caskSnapshot(newerSnapshot) else { return [] }
        return BrewCaskChange.compare(older, newer)
    }

    private var canCompareCasks: Bool {
        guard let olderSnapshot, let newerSnapshot else { return false }
        // 当前状态本身不保存 Cask；Homebrew 清单未加载时无法知道
        // 实时 Cask，宁可隐藏这个页签，也不要显示成全部新增/移除。
        let liveInvolved = store.isLiveSnapshot(olderSnapshot) || store.isLiveSnapshot(newerSnapshot)
        if liveInvolved && brew.inventory == nil { return false }

        guard let older = caskSnapshot(olderSnapshot),
              let newer = caskSnapshot(newerSnapshot) else { return false }
        return older.hasCaskInventory || newer.hasCaskInventory || !older.casks.isEmpty || !newer.casks.isEmpty
    }

    private var hasCompleteCaskComparison: Bool {
        caskSnapshot(olderSnapshot)?.hasCaskInventory == true && caskSnapshot(newerSnapshot)?.hasCaskInventory == true
    }

    /// 比较 Cask 时，用已加载的 Homebrew 清单补全「当前状态」。
    private func caskSnapshot(_ snapshot: AppSnapshot?) -> AppSnapshot? {
        guard let snapshot, store.isLiveSnapshot(snapshot) else { return snapshot }
        guard let inventory = brew.inventory else { return snapshot }
        var enriched = snapshot
        enriched.casks = inventory.casks.map(BrewCaskRecord.init(from:))
        enriched.brewVersion = inventory.brewVersion
        enriched.casksCaptured = inventory.caskListComplete ?? false
        return enriched
    }

    var body: some View {
        let comparison = showsCasks ? nil : appComparison
        let filtered = filteredChanges(comparison?.changes ?? [])
        VStack(spacing: 0) {
            header
            Divider()
            snapshotSelectors
            Divider()
            if !showsCasks, olderSnapshot?.scanWasIncomplete == true || newerSnapshot?.scanWasIncomplete == true {
                Label("部分目录未完成扫描，新增或移除结果可能不完整。", systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
            if let comparison, comparison.unverifiedCount > 0 {
                Label(L.t("%d 条应用记录因扫描覆盖范围无法确认新增或移除。", comparison.unverifiedCount), systemImage: "questionmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
            if showsCasks && hasCompleteCaskComparison {
                caskSummary
            } else if let comparison {
                summary(comparison)
            }
            Divider()
            if showsCasks {
                caskResults
            } else {
                filterBar
                Divider()
                if !filtered.isEmpty {
                    visualComparison(filtered)
                    Divider()
                }
                results(comparison, filtered: filtered)
            }
        }
        .frame(minWidth: 900, minHeight: 650)
        .onAppear(perform: configureInitialSelection)
        .onChange(of: canCompareCasks) { _, canCompare in
            if !canCompare {
                showsCasks = false
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("快照比较")
                    .font(.title2.weight(.semibold))
                Text("检查两个时间点之间应用、来源、架构及元数据的变化。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                exportReport()
            } label: {
                Label("导出报告", systemImage: "square.and.arrow.up")
            }
            .disabled(olderSnapshot == nil || newerSnapshot == nil)

            Button("完成") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(20)
    }

    private var snapshotSelectors: some View {
        HStack(spacing: 12) {
            SnapshotPicker(title: "较早快照", selection: $olderID, snapshots: olderOptions)
            Button(action: swapSnapshots) {
                Image(systemName: "arrow.left.arrow.right")
            }
            .buttonStyle(.bordered)
            .help("交换比较方向")
            SnapshotPicker(title: "较晚快照", selection: $newerID, snapshots: newerOptions)

            if canCompareCasks {
                Picker("比较内容", selection: $showsCasks) {
                    Text(L.t("应用")).tag(false)
                    Text(L.t("Homebrew Cask")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }
        }
        .padding(16)
    }

    private var caskSummary: some View {
        let added = caskChanges.count { $0.kind == .added }
        let removed = caskChanges.count { $0.kind == .removed }
        let updated = caskChanges.count { $0.kind == .updated }

        return HStack(spacing: 0) {
            SummaryMetric(
                title: "全部变更",
                value: caskChanges.count,
                symbol: "list.bullet",
                color: .primary,
                selected: false,
                action: nil
            )
            SummaryMetric(title: "新增", value: added, symbol: "plus.circle.fill", color: .green, selected: false, action: nil)
            SummaryMetric(title: "移除", value: removed, symbol: "minus.circle.fill", color: .red, selected: false, action: nil)
            SummaryMetric(title: "更新", value: updated, symbol: "arrow.triangle.2.circlepath.circle.fill", color: .orange, selected: false, action: nil)
        }
        .frame(height: 74)
    }

    @ViewBuilder
    private var caskResults: some View {
        if !hasCompleteCaskComparison {
            ContentUnavailableView(
                L.t("无法比较 Homebrew Cask"),
                systemImage: "exclamationmark.circle",
                description: Text(L.t("至少一侧没有采集到完整的 Cask 清单。"))
            )
        } else if caskChanges.isEmpty {
            ContentUnavailableView(
                L.t("两个快照的 Homebrew Cask 列表相同"),
                systemImage: "checkmark.circle",
                description: Text(L.t("Cask 名称和版本都没有变化。"))
            )
        } else {
            List(caskChanges) { change in
                HStack(spacing: 12) {
                    Image(systemName: change.kind.symbol)
                        .foregroundStyle(change.kind == .added ? .green : (change.kind == .removed ? .red : .orange))
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(change.displayName)
                            .fontWeight(.medium)
                        Text(change.token)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Group {
                        switch change.kind {
                        case .added:
                            Text(L.t("版本 %@", change.afterVersion ?? L.t("未知")))
                                .foregroundStyle(.green)
                        case .removed:
                            Text(L.t("版本 %@", change.beforeVersion ?? L.t("未知")))
                                .foregroundStyle(.red)
                        case .updated:
                            Text(L.t("%@ → %@", change.beforeVersion ?? L.t("未知"), change.afterVersion ?? L.t("未知")))
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.callout.monospacedDigit())

                    SourceBadge(source: .homebrew, compact: true)
                }
                .padding(.vertical, 5)
                .contextMenu {
                    Button(L.t("复制安装命令")) {
                        BrewExport.copy(BrewPackage.command("install", kind: .cask, names: [change.token]))
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func summary(_ comparison: AppChange.Comparison) -> some View {
        HStack(spacing: 0) {
            SummaryMetric(
                title: "全部变更",
                value: comparison.changes.count,
                symbol: "list.bullet",
                color: .primary,
                selected: kindFilter == nil,
                action: { kindFilter = nil }
            )
            ForEach(AppChange.Kind.allCases) { kind in
                SummaryMetric(
                    title: kind.title,
                    value: comparison.changes.count { $0.kind == kind },
                    symbol: kind.symbol,
                    color: kind.color,
                    selected: kindFilter == kind,
                    action: { kindFilter = kind }
                )
            }
            SummaryMetric(
                title: "未变化",
                value: comparison.unchangedCount,
                symbol: "equal.circle.fill",
                color: .secondary,
                selected: false,
                action: nil
            )
        }
        .frame(height: 74)
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索应用、Bundle ID 或变更内容", text: $searchText)
                .textFieldStyle(.plain)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("清除搜索")
            }

            Divider().frame(height: 18)

            Picker("来源", selection: $sourceFilter) {
                Text("全部来源").tag(AppSource?.none)
                ForEach(AppSource.allCases) { source in
                    Label(source.title, systemImage: source.symbol).tag(Optional(source))
                }
            }
            .labelsHidden()
            .frame(width: 145)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private func visualComparison(_ filteredChanges: [AppChange]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("视觉对比")
                    .font(.headline)
                Text(L.t("%d 个应用", filteredChanges.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(filteredChanges) { change in
                        VisualChangeCard(change: change)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func results(_ comparison: AppChange.Comparison?, filtered: [AppChange]) -> some View {
        if let comparison {
            if comparison.changes.isEmpty {
                ContentUnavailableView(
                    L.t("未发现可确认的应用变化"),
                    systemImage: comparison.unverifiedCount > 0 ? "questionmark.circle" : "checkmark.circle"
                )
            } else if filtered.isEmpty {
                ContentUnavailableView(
                    L.t("没有符合条件的变更"),
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text(L.t("请调整搜索内容或筛选条件。"))
                )
            } else {
                List(filtered) { change in
                    ChangeRow(change: change)
                }
                .listStyle(.inset)
            }
        } else {
            ContentUnavailableView(
                "请选择两个快照",
                systemImage: "rectangle.on.rectangle.slash",
                description: Text("至少需要两个快照（可以是历史快照与当前状态）才能进行比较。")
            )
        }
    }

    private var olderSnapshot: AppSnapshot? {
        store.comparisonSnapshots.first { $0.id == olderID }
    }

    private var newerSnapshot: AppSnapshot? {
        store.comparisonSnapshots.first { $0.id == newerID }
    }

    private var olderOptions: [AppSnapshot] {
        store.comparisonSnapshots.filter { $0.id != newerID }
    }

    private var newerOptions: [AppSnapshot] {
        store.comparisonSnapshots.filter { $0.id != olderID }
    }

    private var appComparison: AppChange.Comparison? {
        guard let olderSnapshot, let newerSnapshot else { return nil }
        return AppChange.compare(olderSnapshot, newerSnapshot)
    }

    private func filteredChanges(_ changes: [AppChange]) -> [AppChange] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return changes.filter { change in
            let matchesKind = kindFilter == nil || change.kind == kindFilter
            let matchesSource = sourceFilter == nil
                || (change.app.source == sourceFilter && !(sourceFilter == .manual && change.app.isOwn))
            guard matchesKind, matchesSource else { return false }
            guard !query.isEmpty else { return true }
            let searchable = [
                store.displayName(for: change.app),
                change.app.bundleIdentifier ?? "",
                change.app.path,
                change.app.source.title,
                change.fieldChanges.flatMap { [$0.field.title, $0.oldValue, $0.newValue] }.joined(separator: " ")
            ].joined(separator: " ")
            return searchable.localizedCaseInsensitiveContains(query)
        }
    }

    private func configureInitialSelection() {
        let available = store.comparisonSnapshots.sorted { $0.createdAt > $1.createdAt }
        guard available.count >= 2 else { return }

        newerID = available[0].id
        olderID = available[1].id
    }

    private func swapSnapshots() {
        (olderID, newerID) = (newerID, olderID)
    }

    private func exportReport() {
        guard let olderSnapshot, let newerSnapshot else { return }
        let olderCasks = showsCasks ? caskSnapshot(olderSnapshot) : nil
        let newerCasks = showsCasks ? caskSnapshot(newerSnapshot) : nil

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let subject = showsCasks ? "-Cask" : ""
        panel.nameFieldStringValue = FileActions.safeFileName(
            "Custocub-\(olderSnapshot.name)-\(newerSnapshot.name)\(subject)-\(L.t("对比"))"
        ) + ".md"
        panel.message = L.t("导出当前快照对比报告")

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let report: String
                if let olderCasks, let newerCasks {
                    report = ComparisonReport.caskMarkdown(older: olderCasks, newer: newerCasks)
                } else {
                    report = ComparisonReport.markdown(
                        older: olderSnapshot,
                        newer: newerSnapshot,
                        comparison: AppChange.compare(olderSnapshot, newerSnapshot)
                    )
                }
                try report.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                store.errorMessage = L.t("无法导出对比报告：%@", error.localizedDescription)
            }
        }
    }
}

private struct SnapshotPicker: View {
    @EnvironmentObject private var store: CustocubStore
    let title: String
    @Binding var selection: UUID?
    let snapshots: [AppSnapshot]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(LocalizedStringKey(title))
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker(LocalizedStringKey(title), selection: $selection) {
                ForEach(snapshots) { snapshot in
                    Text("\(snapshot.name) · \(snapshot.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .tag(Optional(snapshot.id))
                }
            }
            .labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SummaryMetric: View {
    let title: String
    let value: Int
    let symbol: String
    let color: Color
    let selected: Bool
    let action: (() -> Void)?

    var body: some View {
        Button {
            action?()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value, format: .number)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(LocalizedStringKey(title))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(selected ? color.opacity(0.1) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .overlay(alignment: .trailing) { Divider() }
    }
}

private struct ChangeRow: View {
    @EnvironmentObject private var store: CustocubStore
    let change: AppChange

    var body: some View {
        DisclosureGroup {
            changeDetails
                .padding(.leading, 74)
                .padding(.vertical, 8)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: change.kind.symbol)
                    .font(.title3)
                    .foregroundStyle(change.kind.color)
                    .frame(width: 22)

                AppIconView(app: change.app, size: 36)

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.displayName(for: change.app))
                        .fontWeight(.medium)
                    Text(change.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                PlatformBadge(platform: change.app.platform)
                SourceBadge(app: change.app, compact: true)
            }
            .padding(.vertical, 5)
        }
    }

    @ViewBuilder
    private var changeDetails: some View {
        switch change.kind {
        case .added:
            MetadataDetails(app: change.app, label: "新增应用")
        case .removed:
            MetadataDetails(app: change.app, label: "移除前信息")
        case .updated:
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("字段").foregroundStyle(.secondary)
                    Text("之前").foregroundStyle(.secondary)
                    Text("之后").foregroundStyle(.secondary)
                }
                ForEach(change.fieldChanges) { field in
                    GridRow {
                        Text(field.field.title)
                            .fontWeight(.medium)
                        Text(field.oldValue)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.tertiary)
                            Text(field.newValue)
                        }
                    }
                }
            }
            .textSelection(.enabled)
        }
    }
}

private struct MetadataDetails: View {
    let app: AppRecord
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(label))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                SourceBadge(app: app)
                PlatformBadge(platform: app.platform)
                TypeBadge(isSystem: app.isSystemApp)
                if app.isOwn {
                    OwnAppBadge()
                }
            }
            Text(L.t("版本：%@", app.displayVersion + (app.build.map { " (\($0))" } ?? "")))
            Text(L.t("Bundle ID：%@", app.displayBundleIdentifier))
            if let steamAppID = app.steamAppID {
                Text(L.t("Steam App ID：%@", steamAppID))
            }
            Text(L.t("大小：%@", app.displaySize))
            Text(L.t("位置：%@", app.path))
            Text(L.t("安装：%@　更新：%@", app.installedAtText, app.updatedAtText))
        }
        .font(.callout)
        .textSelection(.enabled)
    }
}

private struct VisualChangeCard: View {
    @EnvironmentObject private var store: CustocubStore
    let change: AppChange

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                if change.kind == .updated, change.iconChanged {
                    ChangeIconView(app: change.before, size: 38)
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ChangeIconView(app: change.after, size: 38)
                } else {
                    ChangeIconView(app: change.app, size: 46)
                }
            }
            .frame(height: 46)

            Text(store.displayName(for: change.app))
                .font(.caption.weight(.medium))
                .lineLimit(1)

            Text(versionText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Label(LocalizedStringKey(change.kind.title), systemImage: change.kind.symbol)
                .font(.caption2)
                .foregroundStyle(change.kind.color)
        }
        .padding(8)
        .frame(width: 156)
        .background(
            change.kind.color.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(change.kind.color.opacity(0.18), lineWidth: 1)
        }
        .help(Text(change.summary))
    }

    private var versionText: String {
        switch change.kind {
        case .added:
            return L.t("版本 %@", change.after?.displayVersion ?? L.t("未知"))
        case .removed:
            return L.t("版本 %@", change.before?.displayVersion ?? L.t("未知"))
        case .updated:
            let old = change.before?.displayVersion ?? L.t("未知")
            let new = change.after?.displayVersion ?? L.t("未知")
            if old != new {
                return "\(old) → \(new)"
            }
            return change.iconChanged ? L.t("图标变化") : L.t("元数据变化")
        }
    }
}

private struct ChangeIconView: View {
    let app: AppRecord?
    var size: CGFloat

    var body: some View {
        Group {
            if let app {
                // 快照应用会按 iconSnapshotID 从侧车读取历史图标；
                // 当前状态没有快照图标时则回退到实时图标。
                AppIconView(app: app, size: size)
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.2)
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
        .clipAppIcon(cornerRadius: size * 0.22)
    }
}

extension AppChange.Kind {
    var color: Color {
        switch self {
        case .added: .green
        case .removed: .red
        case .updated: .orange
        }
    }
}
