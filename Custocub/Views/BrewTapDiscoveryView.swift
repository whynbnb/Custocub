import AppKit
import SwiftUI

/// 发现可添加的第三方 Tap。
///
/// 列表来自 Homebrew 官方的匿名安装统计：第三方包名形如
/// `user/tap/name`，按 Tap 汇总后按最近 30 天下载量排序。
struct BrewTapDiscoveryView: View {
    @EnvironmentObject private var brew: BrewStore
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""

    private var installedNames: Set<String> {
        Set(brew.taps.map(\.name))
    }

    private var filteredTaps: [BrewDiscoveredTap] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return brew.discoveredTaps }

        return brew.discoveredTaps.filter { tap in
            tap.name.localizedCaseInsensitiveContains(query)
                || tap.topPackages.contains {
                    $0.localizedCaseInsensitiveContains(query)
                }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if let error = brew.tapError ?? brew.tapDiscoveryError {
                errorBanner(error)
                Divider()
            }

            if !brew.hasLoadedDiscoveredTaps && brew.tapDiscoveryError == nil {
                loadingView
            } else if filteredTaps.isEmpty {
                emptyView
            } else {
                table
            }

            Divider()
            footer
        }
        .frame(minWidth: 720, minHeight: 520)
        .task {
            brew.clearTapError()
            await brew.loadDiscoveredTaps()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.t("发现 Tap"))
                        .font(.title3.weight(.semibold))
                    Text(L.t("按最近 30 天安装量排序，数据来自 Homebrew 官方统计。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if brew.isLoadingDiscoveredTaps || brew.isRunningCommand {
                    ProgressView().controlSize(.small)
                }

                Button {
                    Task { await brew.loadDiscoveredTaps(force: true) }
                } label: {
                    Label(L.t("刷新"), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(brew.isLoadingDiscoveredTaps || brew.isRunningCommand)

                Button(L.t("完成")) {
                    dismiss()
                }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField(L.t("搜索 Tap 或包名"), text: $searchText)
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

                Spacer()

                Text(L.t("%d 个 Tap", filteredTaps.count))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 6)
            )
        }
        .padding(16)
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
                if brew.tapError != nil {
                    brew.clearTapError()
                } else {
                    brew.clearTapDiscoveryError()
                }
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

    // MARK: - 状态

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(L.t("正在查找可添加的 Tap…"))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label(L.t("没有找到 Tap"), systemImage: "globe")
        } description: {
            Text(searchText.isEmpty
                ? L.t("统计中暂时没有可添加的第三方 Tap。")
                : L.t("没有匹配的 Tap，请调整搜索内容。"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 表格

    private var table: some View {
        Table(of: BrewDiscoveredTap.self) {
            TableColumn("Tap") { tap in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(tap.name)
                            .fontWeight(.medium)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if installedNames.contains(tap.name) {
                            BrewCatalogBadge(text: L.t("已安装"), color: .green)
                        }
                    }

                    if !tap.topPackages.isEmpty {
                        Text(tap.topPackages.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 3)
            }
            .width(min: 280, ideal: 400, max: 560)

            TableColumn("包") { tap in
                HStack(spacing: 4) {
                    BrewCatalogBadge(text: packageCountText(tap.formulaCount, kind: .formula), color: .mint)
                    BrewCatalogBadge(text: packageCountText(tap.caskCount, kind: .cask), color: .orange)
                }
            }
            .width(min: 150, ideal: 180, max: 220)

            TableColumn("安装量") { tap in
                Text(tap.downloads.formatted(.number.notation(.compactName)))
                    .monospacedDigit()
                    .foregroundStyle(tap.downloads > 0 ? .primary : .tertiary)
                    .lineLimit(1)
                    .help(Text(L.t("近 30 天安装量：%@", tap.downloads.formatted())))
            }
            .width(min: 90, ideal: 110, max: 140)

            TableColumn("操作") { tap in
                if installedNames.contains(tap.name) {
                    Label(L.t("已安装"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                } else {
                    Button(L.t("添加")) {
                        Task { await brew.addTap(tap.name) }
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .disabled(brew.isRunningCommand)
                    .help(Text(L.t("执行 brew tap %@", tap.name)))
                }
            }
            .width(min: 64, ideal: 76, max: 100)
        } rows: {
            ForEach(filteredTaps) { tap in
                TableRow(tap)
            }
        }
    }

    /// 英文需要区分 1 formula / 4 formulas，中文统一为「4 个 Formula」。
    private func packageCountText(_ count: Int, kind: BrewPackageKind) -> String {
        switch kind {
        case .formula:
            return count == 1 ? L.t("1 个 Formula") : L.t("%d 个 Formula", count)
        case .cask:
            return count == 1 ? L.t("1 个 Cask") : L.t("%d 个 Cask", count)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.caption2)
            Text(L.t("列表只包含最近 30 天有安装记录的第三方 Tap。其他 Tap 可以手动添加，或在 GitHub 上浏览。"))
                .font(.caption2)
                .lineLimit(2)
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Link(
                L.t("在 GitHub 上浏览更多"),
                destination: URL(string: "https://github.com/topics/homebrew-tap")!
            )
            .font(.caption2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
