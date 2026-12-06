import Foundation

struct AppChange: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case added
        case removed
        case updated

        var id: Self { self }

        var title: String {
            switch self {
            case .added: L.t("新增")
            case .removed: L.t("移除")
            case .updated: L.t("更新")
            }
        }

        var symbol: String {
            switch self {
            case .added: "plus.circle.fill"
            case .removed: "minus.circle.fill"
            case .updated: "arrow.triangle.2.circlepath.circle.fill"
            }
        }
    }

    struct FieldChange: Identifiable, Hashable, Sendable {
        enum Field: String, CaseIterable, Sendable {
            case name = "名称"
            case version = "版本"
            case build = "构建号"
            case bundleIdentifier = "Bundle ID"
            case path = "安装位置"
            case resolvedPath = "实际路径"
            case source = "来源"
            case steamAppID = "Steam App ID"
            case ownApp = "开发者的应用"
            case systemType = "应用类型"
            case architecture = "架构"
            case size = "大小"
            case installedAt = "安装时间"
            case updatedAt = "更新时间"
            case minimumSystemVersion = "最低系统版本"

            var title: String { L.t(rawValue) }
        }

        let field: Field
        let oldValue: String
        let newValue: String

        var id: Field { field }
    }

    let id: String
    let kind: Kind
    let before: AppRecord?
    let after: AppRecord?

    var app: AppRecord { after ?? before! }

    var fieldChanges: [FieldChange] {
        guard let before, let after else { return [] }
        var changes: [FieldChange] = []

        func append(_ field: FieldChange.Field, _ oldValue: String?, _ newValue: String?) {
            let oldText = (oldValue?.isEmpty == false) ? oldValue! : L.t("无")
            let newText = (newValue?.isEmpty == false) ? newValue! : L.t("无")
            if oldText != newText {
                changes.append(FieldChange(field: field, oldValue: oldText, newValue: newText))
            }
        }

        append(.name, before.displayName, after.displayName)
        append(.version, before.displayVersion, after.displayVersion)
        append(.build, before.build, after.build)
        append(.bundleIdentifier, before.bundleIdentifier, after.bundleIdentifier)
        append(.path, before.path, after.path)
        append(.resolvedPath, before.resolvedPath, after.resolvedPath)
        if after.hasSourceChange(from: before) {
            append(.source, before.source.title, after.source.title)
        }
        append(.steamAppID, before.steamAppID, after.steamAppID)
        append(.ownApp, before.isOwn ? L.t("是") : L.t("否"), after.isOwn ? L.t("是") : L.t("否"))
        append(.systemType, before.typeTitle, after.typeTitle)
        append(.architecture, before.architectureText, after.architectureText)
        if let oldSize = before.inventorySizeInBytes, let newSize = after.inventorySizeInBytes, oldSize != newSize {
            changes.append(FieldChange(
                field: .size,
                oldValue: oldSize.formatted(.byteCount(style: .file)),
                newValue: newSize.formatted(.byteCount(style: .file))
            ))
        }
        append(.installedAt, before.installedAtText, after.installedAtText)
        append(.updatedAt, before.updatedAtText, after.updatedAtText)
        append(.minimumSystemVersion, before.minimumSystemVersion, after.minimumSystemVersion)
        return changes
    }

    /// 两张快照之间图标是否发生变化。
    ///
    /// 当前状态的快照不保存 iconData，缺少图标时视为“未知”，
    /// 不能因为一边是 nil 就把所有应用都标记成图标变化。
    var iconChanged: Bool {
        guard let before, let after,
              let oldIcon = Self.iconFingerprint(before),
              let newIcon = Self.iconFingerprint(after) else {
            return false
        }
        return oldIcon != newIcon
    }

    private static func iconFingerprint(_ app: AppRecord) -> String? {
        if let fingerprint = app.iconFingerprint, !fingerprint.isEmpty {
            return fingerprint
        }
        if let data = app.iconData, !data.isEmpty {
            return SnapshotIconStore.fingerprint(for: data)
        }
        return nil
    }

    var summary: String {
        switch kind {
        case .added:
            return L.t("新增 · 版本 %@", after?.displayVersion ?? L.t("未知"))
        case .removed:
            return L.t("移除 · 版本 %@", before?.displayVersion ?? L.t("未知"))
        case .updated:
            let fields = fieldChanges.map(\.field.title)
            if fields.isEmpty, iconChanged {
                return L.t("图标发生变化")
            }
            return fields.isEmpty
                ? L.t("元数据发生变化")
                : L.t("%@发生变化", fields.joined(separator: L.t("、")))
        }
    }

    /// 忽略快照比较中的易变字段：lastSeenAt 每次扫描都会变；
    /// 当前状态没有 iconData；体积未测量完成时也不应该算变化。
    private static func hasMaterialChange(before: AppRecord, after: AppRecord) -> Bool {
        if let oldIcon = iconFingerprint(before),
           let newIcon = iconFingerprint(after),
           oldIcon != newIcon {
            return true
        }

        var old = before
        var new = after
        old.lastSeenAt = new.lastSeenAt
        old.iconData = nil
        new.iconData = nil
        old.iconFingerprint = nil
        new.iconFingerprint = nil
        old.iconSnapshotID = nil
        new.iconSnapshotID = nil
        if !after.hasSourceChange(from: before) {
            old.source = new.source
        }
        old.isSourceInferred = new.hasInferredSource

        if before.inventorySizeInBytes == nil || after.inventorySizeInBytes == nil {
            old.sizeInBytes = nil
            new.sizeInBytes = nil
        }

        return old != new
    }

    typealias Matches = (
        previousByPath: [String: AppRecord], removed: [AppRecord], added: [AppRecord]
    )

    static func match(_ older: [AppRecord], _ newer: [AppRecord]) -> Matches {
        var oldApps = Dictionary(older.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var newApps = Dictionary(newer.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var previousByPath: [String: AppRecord] = [:]

        // 先按安装路径匹配。
        for path in Set(oldApps.keys).intersection(newApps.keys) {
            guard let before = oldApps[path], let after = newApps[path],
                  before.bundleIdentifier?.isEmpty != false || after.bundleIdentifier?.isEmpty != false
                    || before.bundleIdentifier == after.bundleIdentifier else { continue }
            previousByPath[path] = before
            oldApps.removeValue(forKey: path)
            newApps.removeValue(forKey: path)
        }

        // 再按唯一的 Bundle ID 匹配，识别被移动过位置的应用。
        let oldByBundleID = Dictionary(grouping: oldApps.values.compactMap { app in
            app.bundleIdentifier.flatMap { $0.isEmpty ? nil : ($0, app) }
        }, by: \.0)
        let newByBundleID = Dictionary(grouping: newApps.values.compactMap { app in
            app.bundleIdentifier.flatMap { $0.isEmpty ? nil : ($0, app) }
        }, by: \.0)

        for bundleID in Set(oldByBundleID.keys).intersection(newByBundleID.keys) {
            guard oldByBundleID[bundleID]?.count == 1,
                  newByBundleID[bundleID]?.count == 1,
                  let before = oldByBundleID[bundleID]?.first?.1,
                  let after = newByBundleID[bundleID]?.first?.1 else { continue }
            oldApps.removeValue(forKey: before.path)
            newApps.removeValue(forKey: after.path)
            previousByPath[after.path] = before
        }

        // Steam entries may switch between a desktop shortcut and the game bundle.
        let oldBySteamID = Dictionary(grouping: oldApps.values.compactMap { app in
            app.source == .steam ? app.steamAppID.map { ($0, app) } : nil
        }, by: \.0)
        let newBySteamID = Dictionary(grouping: newApps.values.compactMap { app in
            app.source == .steam ? app.steamAppID.map { ($0, app) } : nil
        }, by: \.0)
        for id in Set(oldBySteamID.keys).intersection(newBySteamID.keys) {
            guard let old = oldBySteamID[id], old.count == 1,
                  let new = newBySteamID[id], new.count == 1 else { continue }
            let before = old[0].1
            let after = new[0].1
            guard before.isSteamShortcutApp != after.isSteamShortcutApp else { continue }
            oldApps.removeValue(forKey: before.path)
            newApps.removeValue(forKey: after.path)
            previousByPath[after.path] = before
        }

        return (previousByPath, Array(oldApps.values), Array(newApps.values))
    }

    struct Comparison {
        let changes: [AppChange]
        let unchangedCount: Int
        let unverifiedCount: Int
    }

    static func compare(_ older: AppSnapshot, _ newer: AppSnapshot) -> Comparison {
        let matches = match(older.apps, newer.apps)
        var seenAfterPaths = Set<String>()
        var changes = newer.apps.compactMap { after -> AppChange? in
            guard seenAfterPaths.insert(after.path).inserted else { return nil }
            guard let before = matches.previousByPath[after.path],
                  hasMaterialChange(before: before, after: after) else { return nil }
            let id = before.path == after.path ? after.path : "\(before.path)→\(after.path)"
            return AppChange(id: id, kind: .updated, before: before, after: after)
        }
        let unchangedCount = matches.previousByPath.count - changes.count
        let removed = newer.scanWasIncomplete ? [] : matches.removed.filter { newer.covers(path: $0.path) }
        let added = older.scanWasIncomplete ? [] : matches.added.filter { older.covers(path: $0.path) }
        let unverifiedCount = (matches.removed.count - removed.count) + (matches.added.count - added.count)
        changes.append(contentsOf: removed.map {
            AppChange(id: "removed:\($0.path)", kind: .removed, before: $0, after: nil)
        })
        changes.append(contentsOf: added.map {
            AppChange(id: "added:\($0.path)", kind: .added, before: nil, after: $0)
        })
        changes.sort {
            $0.app.displayName.localizedStandardCompare($1.app.displayName) == .orderedAscending
        }
        return Comparison(changes: changes, unchangedCount: unchangedCount, unverifiedCount: unverifiedCount)
    }
}

/// 应用快照中 Homebrew Cask 列表的变化。
struct BrewCaskChange: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case added
        case removed
        case updated

        var id: Self { self }

        var title: String {
            switch self {
            case .added: L.t("新增")
            case .removed: L.t("移除")
            case .updated: L.t("更新")
            }
        }

        var symbol: String {
            switch self {
            case .added: "plus.circle.fill"
            case .removed: "minus.circle.fill"
            case .updated: "arrow.triangle.2.circlepath.circle.fill"
            }
        }
    }

    let id: String
    var kind: Kind
    var token: String
    var name: String?
    var beforeVersion: String?
    var afterVersion: String?

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return token
    }

    static func compare(_ older: AppSnapshot, _ newer: AppSnapshot) -> [BrewCaskChange] {
        guard older.hasCaskInventory, newer.hasCaskInventory else { return [] }
        let oldCasks = Dictionary(older.casks.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let newCasks = Dictionary(newer.casks.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })

        var changes: [BrewCaskChange] = []

        for key in Set(oldCasks.keys).intersection(newCasks.keys) {
            guard let before = oldCasks[key], let after = newCasks[key] else { continue }
            guard before.version != after.version else { continue }
            changes.append(BrewCaskChange(
                id: key,
                kind: .updated,
                token: after.commandName,
                name: after.name,
                beforeVersion: before.version,
                afterVersion: after.version
            ))
        }

        for key in Set(oldCasks.keys).subtracting(newCasks.keys) {
            guard let before = oldCasks[key] else { continue }
            changes.append(BrewCaskChange(
                id: key,
                kind: .removed,
                token: before.commandName,
                name: before.name,
                beforeVersion: before.version,
                afterVersion: nil
            ))
        }

        for key in Set(newCasks.keys).subtracting(oldCasks.keys) {
            guard let after = newCasks[key] else { continue }
            changes.append(BrewCaskChange(
                id: key,
                kind: .added,
                token: after.commandName,
                name: after.name,
                beforeVersion: nil,
                afterVersion: after.version
            ))
        }

        return changes.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }
}

enum ComparisonReport {
    private static func heading(_ title: String, older: AppSnapshot, newer: AppSnapshot) -> [String] {
        [
            title,
            "",
            L.t("- 较早快照：%@（%@）", older.name, older.createdAt.formatted(date: .long, time: .shortened)),
            L.t("- 较晚快照：%@（%@）", newer.name, newer.createdAt.formatted(date: .long, time: .shortened))
        ]
    }

    static func markdown(older: AppSnapshot, newer: AppSnapshot, comparison: AppChange.Comparison) -> String {
        let changes = comparison.changes
        let added = changes.count { $0.kind == .added }
        let removed = changes.count { $0.kind == .removed }
        let updated = changes.count { $0.kind == .updated }

        var lines = heading(L.t("# Custocub 应用快照对比报告"), older: older, newer: newer) + [
            L.t("- 变更汇总：新增 %d，移除 %d，更新 %d", added, removed, updated),
            ""
        ]
        if older.scanWasIncomplete || newer.scanWasIncomplete {
            lines.append(L.t("部分目录未完成扫描，新增或移除结果可能不完整。"))
            lines.append("")
        }
        if comparison.unverifiedCount > 0 {
            lines.append(L.t("%d 条应用记录因扫描覆盖范围无法确认新增或移除。", comparison.unverifiedCount))
            lines.append("")
        }

        for kind in AppChange.Kind.allCases {
            let matches = changes.filter { $0.kind == kind }
            guard !matches.isEmpty else { continue }
            lines.append(L.t("## %@（%d）", kind.title, matches.count))
            lines.append("")

            for change in matches {
                lines.append("### \(change.app.displayName)")
                lines.append("")
                lines.append(L.t("- Bundle ID：%@", change.app.bundleIdentifier ?? L.t("未知")))
                if let steamAppID = change.app.steamAppID {
                    lines.append(L.t("- Steam App ID：%@", steamAppID))
                }
                lines.append(L.t("- 来源：%@", change.app.sourceDisplayTitle))
                lines.append(L.t("- 类型：%@", change.app.typeTitle))
                lines.append(L.t("- 架构：%@", change.app.architectureText))

                switch kind {
                case .added, .removed:
                    lines.append(L.t("- 版本：%@", change.app.displayVersion))
                    lines.append(L.t("- 大小：%@", change.app.displaySize))
                    lines.append(L.t("- 安装位置：%@", change.app.path))
                case .updated:
                    for field in change.fieldChanges {
                        lines.append(L.t("- %@：%@ → %@", field.field.title, field.oldValue, field.newValue))
                    }
                }
                lines.append("")
            }
        }

        return lines.joined(separator: "\n")
    }

    static func caskMarkdown(older: AppSnapshot, newer: AppSnapshot) -> String {
        var lines = heading(L.t("# Custocub Homebrew Cask 对比报告"), older: older, newer: newer) + [""]
        guard older.hasCaskInventory, newer.hasCaskInventory else {
            lines.append(L.t("至少一侧没有采集到完整的 Cask 清单。"))
            return lines.joined(separator: "\n") + "\n"
        }
        let changes = BrewCaskChange.compare(older, newer)
        let counts = Dictionary(grouping: changes, by: \.kind).mapValues(\.count)
        lines.append(L.t("- 变更汇总：新增 %d，移除 %d，更新 %d", counts[.added, default: 0], counts[.removed, default: 0], counts[.updated, default: 0]))
        lines.append("")
        for kind in BrewCaskChange.Kind.allCases {
            let matches = changes.filter { $0.kind == kind }
            guard !matches.isEmpty else { continue }
            lines.append(L.t("## %@（%d）", kind.title, matches.count))
            lines.append("")
            for change in matches {
                let before = change.beforeVersion ?? L.t("未知")
                let after = change.afterVersion ?? L.t("未知")
                let version = switch change.kind {
                case .added: after
                case .removed: before
                case .updated: "\(before) → \(after)"
                }
                lines.append("- `\(change.token)` · \(version)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

/// Homebrew 快照之间的对比。
enum BrewComparisonReport {
    static func changes(older: BrewSnapshot, newer: BrewSnapshot) -> [BrewCaskChange] {
        let compareCasks = older.hasCompleteCaskList && newer.hasCompleteCaskList
        let oldList = compareCasks ? older.packages : older.formulae
        let newList = compareCasks ? newer.packages : newer.formulae
        let oldPackages = Dictionary(oldList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newPackages = Dictionary(newList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var changes: [BrewCaskChange] = []
        for key in Set(oldPackages.keys).intersection(newPackages.keys) {
            guard let before = oldPackages[key], let after = newPackages[key] else { continue }
            guard before.installedVersion != after.installedVersion else { continue }
            changes.append(BrewCaskChange(
                id: key,
                kind: .updated,
                token: after.name,
                name: after.kind == .cask ? after.displayName : after.name,
                beforeVersion: before.installedVersion,
                afterVersion: after.installedVersion
            ))
        }
        for key in Set(oldPackages.keys).subtracting(newPackages.keys) {
            guard let before = oldPackages[key] else { continue }
            changes.append(BrewCaskChange(
                id: key,
                kind: .removed,
                token: before.name,
                name: before.kind == .cask ? before.displayName : before.name,
                beforeVersion: before.installedVersion,
                afterVersion: nil
            ))
        }
        for key in Set(newPackages.keys).subtracting(oldPackages.keys) {
            guard let after = newPackages[key] else { continue }
            changes.append(BrewCaskChange(
                id: key,
                kind: .added,
                token: after.name,
                name: after.kind == .cask ? after.displayName : after.name,
                beforeVersion: nil,
                afterVersion: after.installedVersion
            ))
        }
        return changes.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }
}
