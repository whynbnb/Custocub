import AppKit
import SwiftUI

/// 探索列表中选中包的详情面板。
///
/// 数据来自完整目录（可能尚未安装），因此操作以「安装 / 复制命令」为主；
/// 已安装时额外给出跳转到「包」分区的入口。
struct BrewCatalogDetailView: View {
    @EnvironmentObject private var brew: BrewStore
    let entry: BrewCatalogEntry?
    let ranking: BrewCatalogRanking?

    var body: some View {
        Group {
            if let entry {
                detail(for: entry)
            } else {
                ContentUnavailableView(
                    L.t("选择一个包"),
                    systemImage: "safari",
                    description: Text(L.t("这里列出 Homebrew 仓库中的全部 Formula 与 Cask，选中后可查看描述与安装方式。"))
                )
            }
        }
        .navigationTitle("Homebrew 探索详情")
    }

    private func detail(for entry: BrewCatalogEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summaryCard(entry)

                actionRow(entry)

                if let summary = entry.summary, !summary.isEmpty {
                    SectionCard(title: "说明") {
                        Text(summary)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !entry.aliases.isEmpty {
                    SectionCard(title: "别名") {
                        Text(entry.aliases.joined(separator: " · "))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                SectionCard(title: "下载量") {
                    if let ranking {
                        DetailRow(label: "统计范围", value: ranking.rangeText ?? brew.exploreRange.title)
                        DetailRow(label: "下载量", value: ranking.countText)
                        DetailRow(label: "占比", value: ranking.percentText)
                        if let rank = ranking.rank {
                            DetailRow(label: "排名", value: "#\(rank)")
                        }
                    } else {
                        Text(L.t("暂无下载量数据。"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                SectionCard(title: "命令") {
                    ForEach([entry.installCommand, entry.infoCommand, entry.uninstallCommand], id: \.self) { line in
                        HStack(spacing: 8) {
                            Text(line)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                BrewExport.copy(line)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help(Text(L.t("复制")))
                        }
                    }
                }

                if entry.hasLinks {
                    SectionCard(title: "链接") {
                        if let url = entry.homepageLink {
                            DetailLinkRow(label: "主页", url: url)
                        }
                        if let url = entry.definitionLink {
                            DetailLinkRow(
                                label: "包定义",
                                url: url,
                                text: entry.sourcePath ?? url.lastPathComponent,
                                monospaced: true
                            )
                        }
                        if entry.showsDownloadLink, let url = entry.downloadLink {
                            DetailLinkRow(label: "上游地址", url: url)
                        }
                        if entry.isThirdPartyTap, let url = entry.tapRepositoryLink {
                            DetailLinkRow(label: "Tap 仓库", url: url)
                        }
                    }
                }
            }
            .padding(18)
        }
        .hidesTopScrollEdgeEffect()
    }

    /// 产品名和包名不同时把包名附在标题后面，避免多占一行。
    private func headerTitle(_ title: String, name: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                titleText(title)
                if name != title {
                    nameText(name)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 3) {
                titleText(title)
                if name != title {
                    nameText(name)
                }
            }
        }
    }

    private func titleText(_ title: String) -> some View {
        Text(title)
            .font(.title2.weight(.semibold))
            .lineLimit(2)
    }

    private func nameText(_ name: String) -> some View {
        Text(name)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(2)
    }

    /// 主操作和快捷按钮。面板较窄时自动收成图标，避免文字被截断。
    private func actionRow(_ entry: BrewCatalogEntry) -> some View {
        ViewThatFits(in: .horizontal) {
            actionButtons(entry, iconOnly: false)
                .fixedSize(horizontal: true, vertical: false)

            actionButtons(entry, iconOnly: true)
        }
        .controlSize(.small)
        .disabled(brew.isRunningCommand)
    }

    private func actionButtons(_ entry: BrewCatalogEntry, iconOnly: Bool) -> some View {
        HStack(spacing: 8) {
            if brew.isInstalled(entry) {
                Button {
                    brew.revealInstalled(entry)
                } label: {
                    actionLabel(L.t("查看"), systemImage: "shippingbox", iconOnly: iconOnly)
                }
                .buttonStyle(.borderedProminent)
                .help(Text(L.t("在已安装中查看")))
            } else {
                Button {
                    Task { await brew.install(entry) }
                } label: {
                    actionLabel(L.t("安装"), systemImage: "arrow.down.circle", iconOnly: iconOnly)
                }
                .buttonStyle(.borderedProminent)
                .help(Text(L.t("安装")))
            }

            Button {
                brew.copyInstallCommand(entry)
            } label: {
                Label(L.t("复制命令"), systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .help(Text(L.t("复制安装命令")))

            if let url = entry.homepageLink {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(L.t("打开主页"), systemImage: "safari")
                        .labelStyle(.iconOnly)
                }
                .help(Text(L.t("打开主页")))
            }

            if let url = entry.definitionLink {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(L.t("查看包定义"), systemImage: "chevron.left.forwardslash.chevron.right")
                        .labelStyle(.iconOnly)
                }
                .help(Text(L.t("查看包定义（.rb）")))
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func actionLabel(_ title: String, systemImage: String, iconOnly: Bool) -> some View {
        if iconOnly {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
        } else {
            Label(title, systemImage: systemImage)
        }
    }

    /// 标题、徽章和基本信息合并成一个面板。
    private func summaryCard(_ entry: BrewCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            headerContent(entry)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                if let installed = brew.installedPackage(for: entry) {
                    DetailRow(label: "已安装版本", value: installed.installedVersionText)
                    if installed.hasVersionDifference {
                        DetailRow(label: "最新版本", value: installed.latestVersionText)
                    }
                    DetailRow(label: "安装时间", value: installed.installedAtText)
                } else {
                    DetailRow(label: "最新版本", value: entry.latestVersion ?? L.t("未知"))
                }
                if entry.isThirdPartyTap {
                    DetailRow(label: "Tap", value: entry.tapText, monospaced: true, singleLine: true)
                }
                if let license = entry.license, !license.isEmpty {
                    DetailRow(label: "许可证", value: license)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func headerContent(_ entry: BrewCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            headerTitle(entry.title, name: entry.name)
                .textSelection(.enabled)

            // 徽章较多时换行，避免撑宽详情面板后被右侧裁切。
            // 悬浮时显示分类和完整含义，和下面的信息行保持一致。
            FlowLayout(spacing: 7) {
                BrewStateBadge(text: entry.kind.title, color: entry.kind.color)
                    .help(brewBadgeHelp("类型", entry.kind.title))
                if entry.isDeprecated {
                    BrewStateBadge(text: L.t("已弃用"), color: .orange)
                        .help(brewBadgeHelp("状态", L.t("已弃用")))
                }
                if entry.isDisabled {
                    BrewStateBadge(text: L.t("已停用"), color: .red)
                        .help(brewBadgeHelp("状态", L.t("已停用")))
                }
                if brew.isInstalled(entry) {
                    BrewStateBadge(text: L.t("已安装"), color: .green)
                        .help(brewBadgeHelp("状态", L.t("已安装")))
                }
                ForEach(entry.classificationTags) { tag in
                    BrewCapsuleTag(tag: tag)
                        .help(brewTagHelp(tag))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
