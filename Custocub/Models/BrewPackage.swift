import Foundation
import SwiftUI

/// Homebrew 包类型。Formula 是命令行包，Cask 是带图形界面的应用包。
enum BrewPackageKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case formula
    case cask

    var id: String { rawValue }

    var title: String {
        switch self {
        case .formula: "Formula"
        case .cask: "Cask"
        }
    }

    var symbol: String {
        switch self {
        case .formula: "terminal.fill"
        case .cask: "shippingbox.fill"
        }
    }

    var color: Color {
        switch self {
        case .formula: .mint
        case .cask: .orange
        }
    }

    /// 命令中用于指定类型的开关。
    var commandFlag: String? {
        self == .cask ? "--cask" : nil
    }
}

/// Homebrew 默认 Tap 与第三方 Tap 的展示规则。
enum BrewTap {
    static func defaultTap(for kind: BrewPackageKind) -> String {
        switch kind {
        case .formula: "homebrew/core"
        case .cask: "homebrew/cask"
        }
    }

    /// 默认 Tap 不需要展示；第三方 Tap 返回原始名称。
    static func displayName(_ tap: String?, kind: BrewPackageKind) -> String? {
        guard let tap = tap?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tap.isEmpty else { return nil }
        return tap.caseInsensitiveCompare(defaultTap(for: kind)) == .orderedSame ? nil : tap
    }
}

/// Homebrew 包在仓库中的源码位置与上游地址。
///
/// `ruby_source_path` 由 Homebrew API 提供，例如 `Formula/k/ku.rb`。
/// Tap 的约定是仓库名为 `homebrew-<tap 名>`；官方 tap 位于 Homebrew 组织下，
/// 第三方 tap 通常位于同名用户或组织下。
enum BrewSourceLink {
    /// Tap 对应的 GitHub 仓库地址。
    static func repositoryURL(tap: String?, kind: BrewPackageKind) -> URL? {
        let name = tap?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolved = name.isEmpty ? BrewTap.defaultTap(for: kind) : name
        let parts = resolved.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return nil }

        let owner = parts[0].lowercased() == "homebrew" ? "Homebrew" : String(parts[0])
        return URL(string: "https://github.com/\(owner)/homebrew-\(parts[1])")
    }

    /// 包定义（`.rb`）在 GitHub 上的地址。
    static func definitionURL(tap: String?, kind: BrewPackageKind, sourcePath: String?) -> URL? {
        guard let sourcePath = sourcePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sourcePath.isEmpty,
              let repository = repositoryURL(tap: tap, kind: kind) else { return nil }

        var components = URLComponents(url: repository, resolvingAgainstBaseURL: false)
        components?.path += "/blob/HEAD/" + sourcePath
        return components?.url
    }
}

/// 目录中的包和已安装的包都带有这些链接信息。
protocol BrewLinkedPackage {
    var kind: BrewPackageKind { get }
    var tap: String? { get }
    var homepage: String? { get }
    /// Homebrew 仓库内的相对路径，例如 `Formula/k/ku.rb`。
    var sourcePath: String? { get }
    /// 上游源码或安装包地址。
    var downloadURL: String? { get }
}

extension BrewLinkedPackage {
    var homepageLink: URL? {
        guard let homepage = homepage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !homepage.isEmpty else { return nil }
        return URL(string: homepage)
    }

    /// GitHub 上可阅读的包定义文件。
    var definitionLink: URL? {
        BrewSourceLink.definitionURL(tap: tap, kind: kind, sourcePath: sourcePath)
    }

    var downloadLink: URL? {
        guard let downloadURL = downloadURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !downloadURL.isEmpty else { return nil }
        return URL(string: downloadURL)
    }

    var tapRepositoryLink: URL? {
        BrewSourceLink.repositoryURL(tap: tap, kind: kind)
    }

    /// 是否来自第三方 Tap。
    var isThirdPartyTap: Bool {
        BrewTap.displayName(tap, kind: kind) != nil
    }

    /// 上游地址和主页相同时不再重复展示。
    var showsDownloadLink: Bool {
        guard let downloadLink else { return false }
        guard let homepageLink else { return true }
        return downloadLink != homepageLink
    }

    /// 是否有任何可展示的链接，避免出现空的链接卡片。
    var hasLinks: Bool {
        homepageLink != nil
            || definitionLink != nil
            || showsDownloadLink
            || (isThirdPartyTap && tapRepositoryLink != nil)
    }
}

/// Cask 实际安装到系统里的内容类型。
///
/// 数据来自 Homebrew JSON 的 `artifacts` 字段。字体、命令行工具、插件等
/// Cask 并不是 `.app`，用标签区分可以避免把它们当成图形应用。
enum BrewArtifactKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case app
    case font
    case command
    case installer
    case plugin
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .app: L.t("应用")
        case .font: L.t("字体")
        case .command: L.t("命令行")
        case .installer: L.t("安装包")
        case .plugin: L.t("插件")
        case .other: L.t("其他")
        }
    }

    var color: Color {
        switch self {
        case .app: .blue
        case .font: .purple
        case .command: .mint
        case .installer: .pink
        case .plugin: .indigo
        case .other: .secondary
        }
    }

    /// 同时安装多种内容时，列表里按此顺序展示。
    var priority: Int {
        switch self {
        case .app: 0
        case .font: 1
        case .installer: 2
        case .command: 3
        case .plugin: 4
        case .other: 5
        }
    }
}

/// Cask 下载文件的分发格式。`.pkg` 和 `artifacts` 里的安装包是两件事：
/// 有的 Cask 下载 `.dmg`，里面再放一个 `.pkg` 安装器。
enum BrewDistributionFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case dmg
    case pkg
    case zip
    case tarball
    case git
    case naked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dmg: "DMG"
        case .pkg: "PKG"
        case .zip: "ZIP"
        case .tarball: "TAR"
        case .git: "Git"
        case .naked: L.t("裸文件")
        }
    }

    var color: Color {
        switch self {
        case .dmg: .cyan
        case .pkg: .orange
        case .zip: .green
        case .tarball: .brown
        case .git: .gray
        case .naked: .secondary
        }
    }
}

/// 胶囊标签的数据模型。列表和详情共用同一套顺序与配色。
struct BrewPackageTag: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let color: Color
}

/// 把 Homebrew JSON 里的 `artifacts` / `url` / `container` 转换成界面分类。
enum BrewArtifactClassifier {
    static func artifactKinds(from artifacts: [[String: Any]]) -> [BrewArtifactKind] {
        artifactKinds(fromKeySets: artifacts.map { Set($0.keys) })
    }

    static func artifactKinds(fromKeySets keySets: [Set<String>]) -> [BrewArtifactKind] {
        var kinds = Set<BrewArtifactKind>()

        for keys in keySets {
            for key in keys {
                switch key {
                case "app", "suite", "app_image":
                    kinds.insert(.app)
                case "font":
                    kinds.insert(.font)
                case "pkg", "installer":
                    kinds.insert(.installer)
                case "binary", "command_wrapper", "manpage",
                     "bash_completion", "zsh_completion", "fish_completion",
                     "generate_completions_from_executable":
                    kinds.insert(.command)
                case "prefpane", "qlplugin", "screen_saver", "keyboard_layout",
                     "input_method", "dictionary", "colorpicker",
                     "audio_unit_plugin", "vst_plugin", "vst3_plugin", "service":
                    kinds.insert(.plugin)
                case "artifact":
                    kinds.insert(.other)
                default:
                    break
                }
            }
        }

        return kinds.sorted { $0.priority < $1.priority }
    }

    static func distributionFormat(url: String?, containerType: String?) -> BrewDistributionFormat? {
        if containerType?.lowercased() == "naked" { return .naked }
        guard let url, let parsed = URL(string: url) else { return nil }

        switch parsed.pathExtension.lowercased() {
        case "dmg": return .dmg
        case "pkg": return .pkg
        case "zip": return .zip
        case "gz", "tgz", "bz2", "tbz", "xz", "txz", "zst", "tar", "7z", "lz", "lzma":
            return .tarball
        case "git": return .git
        default: return nil
        }
    }
}

/// 一个已安装的 Homebrew 包。
struct BrewPackage: Identifiable, Codable, Hashable, Sendable, BrewLinkedPackage {
    var kind: BrewPackageKind
    var name: String
    var fullName: String
    var displayName: String?
    var summary: String?
    var homepage: String?
    var tap: String?
    /// Homebrew 仓库内的定义文件路径，例如 `Formula/k/ku.rb`。
    var sourcePath: String?
    /// 上游源码或安装包地址。
    var downloadURL: String?
    var installedVersion: String?
    var latestVersion: String?
    var isOutdated: Bool
    var isPinned: Bool
    var isInstalledOnRequest: Bool
    var isAutoUpdating: Bool
    var installedAt: Date?
    var dependencies: [String]
    /// Cask 安装的内容类型（应用、字体、命令行等）；Formula 为空。
    var artifactKinds: [BrewArtifactKind]
    /// Cask 下载文件的分发格式（DMG / PKG / ZIP…）。
    var distributionFormat: BrewDistributionFormat?
    /// Formula 是否提供 `brew services` 后台服务定义。
    var hasService: Bool
    /// Formula 是否为 keg-only（不链接到 Homebrew 前缀）。
    var isKegOnly: Bool
    var isDeprecated: Bool
    var isDisabled: Bool

    var id: String { "\(kind.rawValue):\(name)" }

    init(
        kind: BrewPackageKind,
        name: String,
        fullName: String? = nil,
        displayName: String? = nil,
        summary: String? = nil,
        homepage: String? = nil,
        tap: String? = nil,
        sourcePath: String? = nil,
        downloadURL: String? = nil,
        installedVersion: String? = nil,
        latestVersion: String? = nil,
        isOutdated: Bool = false,
        isPinned: Bool = false,
        isInstalledOnRequest: Bool = true,
        isAutoUpdating: Bool = false,
        installedAt: Date? = nil,
        dependencies: [String] = [],
        artifactKinds: [BrewArtifactKind] = [],
        distributionFormat: BrewDistributionFormat? = nil,
        hasService: Bool = false,
        isKegOnly: Bool = false,
        isDeprecated: Bool = false,
        isDisabled: Bool = false
    ) {
        self.kind = kind
        self.name = name
        self.fullName = fullName ?? name
        self.displayName = displayName
        self.summary = summary
        self.homepage = homepage
        self.tap = tap
        self.sourcePath = sourcePath
        self.downloadURL = downloadURL
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.isOutdated = isOutdated
        self.isPinned = isPinned
        self.isInstalledOnRequest = isInstalledOnRequest
        self.isAutoUpdating = isAutoUpdating
        self.installedAt = installedAt
        self.dependencies = dependencies
        self.artifactKinds = artifactKinds
        self.distributionFormat = distributionFormat
        self.hasService = hasService
        self.isKegOnly = isKegOnly
        self.isDeprecated = isDeprecated
        self.isDisabled = isDisabled
    }

    /// 兼容旧版 Homebrew 快照。
    ///
    /// 新增字段（分类、服务、弃用状态等）时，旧快照里没有这些键。
    /// 这里全部用 `decodeIfPresent` 并提供默认值，避免整份历史快照
    /// 因为一个缺失字段而被跳过。
    private enum CodingKeys: String, CodingKey {
        case kind
        case name
        case fullName
        case displayName
        case summary
        case homepage
        case tap
        case sourcePath
        case downloadURL
        case installedVersion
        case latestVersion
        case isOutdated
        case isPinned
        case isInstalledOnRequest
        case isAutoUpdating
        case installedAt
        case dependencies
        case artifactKinds
        case distributionFormat
        case hasService
        case isKegOnly
        case isDeprecated
        case isDisabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        kind = try container.decode(BrewPackageKind.self, forKey: .kind)
        name = try container.decode(String.self, forKey: .name)
        fullName = try container.decodeIfPresent(String.self, forKey: .fullName) ?? name
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        homepage = try container.decodeIfPresent(String.self, forKey: .homepage)
        tap = try container.decodeIfPresent(String.self, forKey: .tap)
        sourcePath = try container.decodeIfPresent(String.self, forKey: .sourcePath)
        downloadURL = try container.decodeIfPresent(String.self, forKey: .downloadURL)
        installedVersion = try container.decodeIfPresent(String.self, forKey: .installedVersion)
        latestVersion = try container.decodeIfPresent(String.self, forKey: .latestVersion)
        isOutdated = try container.decodeIfPresent(Bool.self, forKey: .isOutdated) ?? false
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isInstalledOnRequest = try container.decodeIfPresent(
            Bool.self,
            forKey: .isInstalledOnRequest
        ) ?? true
        isAutoUpdating = try container.decodeIfPresent(Bool.self, forKey: .isAutoUpdating) ?? false
        installedAt = try container.decodeIfPresent(Date.self, forKey: .installedAt)
        dependencies = try container.decodeIfPresent([String].self, forKey: .dependencies) ?? []
        artifactKinds = try container.decodeIfPresent(
            [BrewArtifactKind].self,
            forKey: .artifactKinds
        ) ?? []
        distributionFormat = try container.decodeIfPresent(
            BrewDistributionFormat.self,
            forKey: .distributionFormat
        )
        hasService = try container.decodeIfPresent(Bool.self, forKey: .hasService) ?? false
        isKegOnly = try container.decodeIfPresent(Bool.self, forKey: .isKegOnly) ?? false
        isDeprecated = try container.decodeIfPresent(Bool.self, forKey: .isDeprecated) ?? false
        isDisabled = try container.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
    }

    /// 列表显示用的名称：cask 优先使用完整产品名。
    var title: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return name
    }

    /// 内容/格式分类标签。Cask 显示实际安装的内容与分发格式，
    /// Formula 显示 `brew services` 支持与 keg-only 状态。
    var classificationTags: [BrewPackageTag] {
        var tags: [BrewPackageTag] = []

        switch kind {
        case .formula:
            if hasService {
                tags.append(BrewPackageTag(id: "service", title: L.t("服务"), color: .purple))
            }
            if isKegOnly {
                tags.append(BrewPackageTag(id: "keg-only", title: L.t("仅 Keg"), color: .teal))
            }
        case .cask:
            // Cask 本身就是应用，不再重复显示「应用」标签；
            // 只提示字体、命令行、安装包这类容易被误解为 .app 的内容。
            for artifact in artifactKinds where artifact != .app {
                tags.append(BrewPackageTag(
                    id: "artifact:\(artifact.rawValue)",
                    title: artifact.title,
                    color: artifact.color
                ))
            }
            if let distributionFormat {
                tags.append(BrewPackageTag(
                    id: "format:\(distributionFormat.rawValue)",
                    title: distributionFormat.title,
                    color: distributionFormat.color
                ))
            }
        }

        return tags
    }

    /// 弃用/停用状态，与内容分类分开展示。
    var statusTags: [BrewPackageTag] {
        var tags: [BrewPackageTag] = []
        if isDeprecated {
            tags.append(BrewPackageTag(id: "deprecated", title: L.t("已弃用"), color: .orange))
        }
        if isDisabled {
            tags.append(BrewPackageTag(id: "disabled", title: L.t("已停用"), color: .red))
        }
        return tags
    }

    /// 第三方 Tap 的胶囊标签。官方 core / cask 不展示。
    var tapTag: BrewPackageTag? {
        guard let name = BrewTap.displayName(tap, kind: kind) else { return nil }
        return BrewPackageTag(id: "tap", title: name, color: .secondary)
    }

    /// 详情页「内容」一栏的文本。应用是 Cask 的默认内容，不再重复列出。
    var artifactDescription: String? {
        let visible = artifactKinds.filter { $0 != .app }
        guard !visible.isEmpty else { return nil }
        return visible.map(\.title).joined(separator: "、")
    }

    var installedVersionText: String {
        guard let installedVersion, !installedVersion.isEmpty else { return L.t("未知") }
        return installedVersion
    }

    /// 已安装版本和最新版本是否不同。相同时列表只显示一次版本号。
    var hasVersionDifference: Bool {
        guard let installedVersion, !installedVersion.isEmpty,
              let latestVersion, !latestVersion.isEmpty else { return false }
        return installedVersion != latestVersion
    }

    /// Formula 的完整版本号。
    ///
    /// Homebrew JSON 的 `versions.stable` 只包含上游版本，修订号放在
    /// 单独的 `revision` 字段里；安装版本却写成 `1.3.10_1`。
    /// 这里拼回 Homebrew 实际使用的 `_<revision>` 形式，避免把
    /// `1.3.10_1` 和 `1.3.10` 误判成两个不同版本。
    static func formulaVersion(stable: String?, revision: Int) -> String? {
        guard let stable, !stable.isEmpty else { return nil }
        return revision > 0 ? "\(stable)_\(revision)" : stable
    }

    var latestVersionText: String {
        guard let latestVersion, !latestVersion.isEmpty else { return L.t("未知") }
        return latestVersion
    }

    var installedAtText: String {
        installedAt?.formatted(date: .abbreviated, time: .shortened) ?? L.t("未知")
    }

    /// Formula 通常是其他包的依赖，Cask 都视为用户主动安装。
    var isDependency: Bool {
        kind == .formula && !isInstalledOnRequest
    }

    /// 依赖名称可能带 tap 前缀，比较时只取最后一段并忽略大小写。
    static func dependencyKey(for name: String) -> String {
        let lastComponent = name.split(separator: "/").last.map(String.init) ?? name
        return lastComponent.lowercased()
    }

    var dependencyKey: String { Self.dependencyKey(for: name) }

    /// 命令行里使用的完整名称。第三方 tap 的 formula 必须带上 tap
    /// 前缀，否则 `brew install foo` 可能解析到同名的核心 formula。
    var commandName: String {
        fullName.isEmpty ? name : fullName
    }

    var installCommand: String {
        Self.command("install", kind: kind, names: [commandName])
    }

    var uninstallCommand: String {
        Self.command("uninstall", kind: kind, names: [commandName])
    }

    var upgradeCommand: String { upgradeCommand(policy: .current) }

    /// 升级命令。贪婪模式下带上 `--greedy`，与界面里的策略保持一致。
    func upgradeCommand(policy: BrewUpgradePolicy) -> String {
        Self.command(
            "upgrade",
            kind: kind,
            names: [commandName],
            extraArguments: policy.arguments(for: "upgrade")
        )
    }

    var reinstallCommand: String {
        Self.command("reinstall", kind: kind, names: [commandName])
    }

    static func command(
        _ verb: String,
        kind: BrewPackageKind,
        names: [String],
        extraArguments: [String] = []
    ) -> String {
        var parts = ["brew", verb]
        if let flag = kind.commandFlag {
            parts.append(flag)
        }
        parts.append(contentsOf: extraArguments)
        parts.append(contentsOf: names)
        return parts.joined(separator: " ")
    }
}

/// 应用快照中记录的 cask 条目。字段保持精简，方便长期保存和跨版本读取。
struct BrewCaskRecord: Identifiable, Codable, Hashable, Sendable {
    var token: String
    var version: String?
    var name: String?
    var tap: String?

    var id: String { commandName }

    var commandName: String {
        guard !token.contains("/"), let tap, !tap.isEmpty, tap.lowercased() != "homebrew/cask" else { return token }
        return "\(tap)/\(token)"
    }

    /// 第三方 Tap 的胶囊标签。官方 cask Tap 不展示。
    var tapTag: BrewPackageTag? {
        guard let name = BrewTap.displayName(tap, kind: .cask) else { return nil }
        return BrewPackageTag(id: "tap", title: name, color: .secondary)
    }

    init(token: String, version: String? = nil, name: String? = nil, tap: String? = nil) {
        self.token = token
        self.version = version
        self.name = name
        self.tap = tap
    }

    private enum CodingKeys: String, CodingKey {
        case token
        case version
        case name
        case tap
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        token = try container.decode(String.self, forKey: .token)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        tap = try container.decodeIfPresent(String.self, forKey: .tap)
    }
}

/// 本机 Homebrew 包的完整清单。
struct BrewInventory: Codable, Sendable {
    var formulae: [BrewPackage]
    var casks: [BrewPackage]
    var brewVersion: String?
    var prefix: String?
    var updatedAt: Date
    var caskListComplete: Bool? = nil

    var all: [BrewPackage] { formulae + casks }

    var packageCount: Int { formulae.count + casks.count }
    var outdatedCount: Int { all.count { $0.isOutdated } }
    var pinnedCount: Int { all.count { $0.isPinned } }

    func package(id: String) -> BrewPackage? {
        all.first { $0.id == id }
    }
}
