import Foundation

/// 一次扫描得到的应用记录。快照中保存的也是这个结构。
struct AppRecord: Identifiable, Codable, Hashable, Sendable {
    var path: String
    var resolvedPath: String
    var name: String
    /// 应用包提供的本地化名称（语言代码 → 名称）。
    /// 只保存与 `name` 不同的条目；旧快照没有这个字段。
    var localizedNames: [String: String]? = nil
    var bundleIdentifier: String?
    var version: String?
    var build: String?
    var executablePath: String?
    var source: AppSource
    var isSystemApp: Bool
    var architectures: [String]
    var isIOSApp: Bool
    var wrappedAppPath: String?
    var sizeInBytes: Int64?
    var installedAt: Date?
    var updatedAt: Date?
    var minimumSystemVersion: String?
    var iconData: Data?
    /// 图标内容指纹。快照缓存用它判断图标是否变化，不必把整张 PNG 留在内存里。
    var iconFingerprint: String? = nil
    /// 快照缓存中的图标位置；只在派生缓存里使用，原始快照 JSON 不依赖它。
    var iconSnapshotID: UUID? = nil
    var lastSeenAt: Date
    var steamAppID: String? = nil
    /// Steam 游戏实际安装目录；Steam 启动快捷方式用它测量游戏体积。
    var steamInstallPath: String? = nil
    /// 只在 Steam 库中发现、不在标准应用目录里的记录。
    var isSteamLibrary: Bool? = nil
    var isOwnApp: Bool? = nil
    var isSourceInferred: Bool? = nil
    var isSteamShortcut: Bool? = nil

    var isSteamShortcutApp: Bool { source == .steam && (isSteamShortcut ?? (steamAppID != nil)) }

    var hasInferredSource: Bool {
        isSourceInferred ?? (source == .homebrew
            && !HomebrewIndex.isCaskroomPath(resolvedPath) && !HomebrewIndex.isCaskroomPath(path))
    }

    func hasSourceChange(from previous: AppRecord) -> Bool {
        source != previous.source && hasSourceEvidence && previous.hasSourceEvidence
    }

    var hasSourceEvidence: Bool { source != .manual && !hasInferredSource }

    var sourceDisplayTitle: String {
        if source == .manual { return L.t("手动安装或来源未识别") }
        if hasInferredSource {
            return L.t(source == .homebrew ? "%@（按名称推测）" : "%@（推测）", source.title)
        }
        return source.title
    }

    var id: String { path }

    var isOwn: Bool { isOwnApp == true }

    /// 来源管理器本身（Steam 客户端、JetBrains Toolbox 客户端）。
    /// 浏览对应来源时，它们会作为不计数的管理工具额外显示。
    var managerSource: AppSource? {
        switch bundleIdentifier?.lowercased() {
        case "com.valvesoftware.steam": .steam
        case "com.jetbrains.toolbox": .jetbrainsToolbox
        default: nil
        }
    }

    /// 用于界面展示的名称。
    ///
    /// 少数系统应用（例如 MediaRemoteUI）把 `CFBundleDisplayName` 设成
    /// 单个不可见格式字符（U+200E），存储的名称在界面上等于空白。
    /// 这类记录回退到应用文件名，再回退到 Bundle ID。
    var displayName: String {
        if Self.hasVisibleText(name) { return name }
        if let fileName { return fileName }
        if let bundleIdentifier, !bundleIdentifier.isEmpty { return bundleIdentifier }
        return name
    }

    /// 应用文件名（去掉 `.app`），例如 `About This Mac`。
    var fileName: String? {
        let component = (path as NSString).lastPathComponent
        guard component.lowercased().hasSuffix(".app") else { return nil }
        let stem = String(component.dropLast(4))
        return Self.hasVisibleText(stem) ? stem : nil
    }

    /// 按显示偏好取名称。`language` 使用 `AppLanguage.effectiveLanguageCode`。
    func name(for style: AppNameStyle, language: String) -> String {
        switch style {
        case .localized:
            return localizedName(for: language) ?? displayName
        case .original:
            return displayName
        case .fileName:
            return fileName ?? displayName
        }
    }

    /// 指定语言下的本地化名称。旧快照没有名称表时按安装路径补读。
    func localizedName(for language: String) -> String? {
        let names = localizedNames
            ?? AppNameLocalizer.cachedNames(forBundleAt: path, fallbackName: displayName)
        guard let names else { return nil }
        return AppNameLocalizer.name(for: language, in: names)
    }

    /// 名称里是否至少有一个可见字符（排除控制符、格式符和空白）。
    static func hasVisibleText(_ string: String) -> Bool {
        string.unicodeScalars.contains { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                return false
            default:
                return true
            }
        }
    }

    var displayVersion: String {
        guard let version, !version.isEmpty else { return L.t("未知") }
        return version
    }

    var displayBundleIdentifier: String {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return L.t("无 Bundle ID") }
        return bundleIdentifier
    }

    /// 列表/详情标题下方的副标题：Steam 项目同时显示包名和 App ID。
    var listSubtitle: String {
        if let bundleIdentifier, !bundleIdentifier.isEmpty, let steamAppID {
            return "\(bundleIdentifier) · Steam App ID \(steamAppID)"
        }
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            return bundleIdentifier
        }
        if let steamAppID {
            return "Steam App ID \(steamAppID)"
        }
        return L.t("无 Bundle ID")
    }

    var platform: AppPlatform {
        if isIOSApp { return .ios }

        let set = Set(architectures)
        let arm = set.contains("arm64") || set.contains("arm64_32") || set.contains("arm")
        let intel = set.contains("x86_64") || set.contains("i386")

        if arm && intel { return .universal }
        if arm { return .appleSilicon }
        if intel { return .intel }
        return .unknown
    }

    var architectureText: String {
        if architectures.isEmpty { return L.t("未知") }
        return architectures.joined(separator: " + ")
    }

    /// 需要测量体积的路径。Steam 启动快捷方式指向游戏安装目录，
    /// 其他应用直接测量自身路径。
    var sizeMeasurementPath: String { steamInstallPath ?? resolvedPath }

    var inventorySizeInBytes: Int64? {
        // 没有找到安装目录的 Steam 快捷方式只是一个启动脚本，不能把脚本本身当成游戏体积。
        if isSteamShortcutApp && steamInstallPath == nil { return nil }
        return sizeInBytes
    }

    var needsSizeMeasurement: Bool {
        if isSteamShortcutApp && steamInstallPath == nil { return false }
        return sizeInBytes == nil
    }

    var displaySize: String {
        inventorySizeInBytes?.formatted(.byteCount(style: .file)) ?? L.t("未知")
    }

    static func totalSizeText(for apps: [AppRecord]) -> String {
        let sizes = apps.compactMap(\.inventorySizeInBytes)
        let total = sizes.reduce(0, +).formatted(.byteCount(style: .file))
        if !apps.contains(where: \.needsSizeMeasurement) { return total }
        guard !sizes.isEmpty else { return L.t("未知") }
        return L.t("%@（仅已测量）", total)
    }

    var typeTitle: String {
        isSystemApp ? L.t("系统") : L.t("第三方")
    }

    /// 用于跨快照识别同一应用。Bundle ID 更稳定，缺失时退回安装路径。
    var bundleKey: String {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return path }
        return bundleIdentifier
    }

    var isInstalled: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    var installedAtText: String {
        installedAt?.formatted(date: .abbreviated, time: .shortened) ?? L.t("未知")
    }

    var updatedAtText: String {
        updatedAt?.formatted(date: .abbreviated, time: .shortened) ?? L.t("未知")
    }

    var lastSeenAtText: String {
        lastSeenAt.formatted(date: .abbreviated, time: .shortened)
    }

    private static let listDateStyle = Date.FormatStyle(date: .abbreviated, time: .omitted)

    var updatedAtListText: String {
        updatedAt?.formatted(Self.listDateStyle) ?? L.t("未知")
    }

    // 供 Table 排序使用的非可选键。
    var nameSortValue: String {
        name(for: .preferred, language: AppLanguage.current.effectiveLanguageCode)
    }
    var versionSortValue: String { displayVersion }
    var sizeSortValue: Int64 { inventorySizeInBytes ?? -1 }
    var updatedSortValue: Date { updatedAt ?? .distantPast }
    var sourceSortValue: String { source.title }
    var platformSortValue: String { platform.shortTitle }
    var typeSortValue: String { typeTitle }

    // 快照比较不应把「最后出现时间」和图标数据视为内容变化。
    static func == (lhs: AppRecord, rhs: AppRecord) -> Bool {
        lhs.path == rhs.path
            && lhs.resolvedPath == rhs.resolvedPath
            && lhs.name == rhs.name
            && lhs.bundleIdentifier == rhs.bundleIdentifier
            && lhs.version == rhs.version
            && lhs.build == rhs.build
            && lhs.executablePath == rhs.executablePath
            && lhs.source == rhs.source
            && lhs.isSystemApp == rhs.isSystemApp
            && lhs.architectures == rhs.architectures
            && lhs.isIOSApp == rhs.isIOSApp
            && lhs.wrappedAppPath == rhs.wrappedAppPath
            && lhs.sizeInBytes == rhs.sizeInBytes
            && lhs.installedAt == rhs.installedAt
            && lhs.updatedAt == rhs.updatedAt
            && lhs.minimumSystemVersion == rhs.minimumSystemVersion
            && lhs.steamAppID == rhs.steamAppID
            && lhs.isSteamShortcutApp == rhs.isSteamShortcutApp
            && lhs.isOwnApp == rhs.isOwnApp
            && lhs.hasInferredSource == rhs.hasInferredSource
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(path)
    }
}
