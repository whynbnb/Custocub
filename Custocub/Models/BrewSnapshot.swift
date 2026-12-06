import Foundation

/// Homebrew 快照：记录当时安装的全部 Formula 与 Cask。
/// 与「应用快照」不同，它不包含 GUI 应用，只记录 Homebrew 包。
struct BrewSnapshot: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var note: String
    var createdAt: Date
    var hostName: String
    var osVersion: String
    var brewVersion: String?
    var prefix: String?
    var formulae: [BrewPackage]
    var casks: [BrewPackage]
    var caskListComplete: Bool? = nil

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case note
        case createdAt
        case hostName
        case osVersion
        case brewVersion
        case prefix
        case formulae
        case casks
        case caskListComplete
    }

    /// 旧快照可能没有备注、主机名或系统版本字段，缺失时使用默认值。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        hostName = try container.decodeIfPresent(String.self, forKey: .hostName)
            ?? Host.current().localizedName
            ?? "Mac"
        osVersion = try container.decodeIfPresent(String.self, forKey: .osVersion)
            ?? ProcessInfo.processInfo.operatingSystemVersionString
        brewVersion = try container.decodeIfPresent(String.self, forKey: .brewVersion)
        prefix = try container.decodeIfPresent(String.self, forKey: .prefix)
        formulae = try container.decodeIfPresent([BrewPackage].self, forKey: .formulae) ?? []
        let storedCasks = try container.decodeIfPresent([BrewPackage].self, forKey: .casks)
        casks = storedCasks ?? []
        caskListComplete = try container.decodeIfPresent(Bool.self, forKey: .caskListComplete)
        if storedCasks == nil { caskListComplete = false }
    }

    init(
        id: UUID = UUID(),
        name: String,
        note: String = "",
        createdAt: Date = Date(),
        hostName: String = Host.current().localizedName ?? "Mac",
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        brewVersion: String? = nil,
        prefix: String? = nil,
        formulae: [BrewPackage],
        casks: [BrewPackage]
    ) {
        self.id = id
        self.name = name
        self.note = note
        self.createdAt = createdAt
        self.hostName = hostName
        self.osVersion = osVersion
        self.brewVersion = brewVersion
        self.prefix = prefix
        self.formulae = formulae
        self.casks = casks
    }

    var packages: [BrewPackage] { formulae + casks }
    var hasCompleteCaskList: Bool { caskListComplete ?? true }

    var packageCount: Int { formulae.count + casks.count }
    var formulaCount: Int { formulae.count }
    var caskCount: Int { casks.count }
    var outdatedCount: Int { packages.count { $0.isOutdated } }
    var pinnedCount: Int { packages.count { $0.isPinned } }

    var formulaNames: [String] { formulae.map(\.commandName) }
    var caskTokens: [String] { casks.map(\.commandName) }
}

/// 生成 Brewfile 与安装命令。导出后可以直接交给 `brew bundle` 或复制执行。
/// Brewfile 与安装命令使用同一个包名列表，保证导出内容与实际安装结果一致。
enum BrewfileBuilder {
    static var incompleteCaskNotice: String { L.t("Cask 清单不完整，可能遗漏已安装的 Cask。") }

    static func text(
        formulae: [String],
        casks: [String],
        header: String? = nil,
        caskListComplete: Bool = true
    ) -> String {
        var lines: [String] = []
        if let header {
            lines.append("# \(header)")
            lines.append("")
        }
        if !caskListComplete {
            lines.append("# \(incompleteCaskNotice)")
            lines.append("")
        }
        let taps = Set((formulae + casks).compactMap { package -> String? in
            let components = package.split(separator: "/")
            guard components.count == 3, components[0].lowercased() != "homebrew" else { return nil }
            return components.prefix(2).joined(separator: "/")
        })
        for tap in taps.sorted() {
            lines.append("tap \"\(escaped(tap))\"")
        }
        if !taps.isEmpty { lines.append("") }
        for name in formulae {
            lines.append("brew \"\(escaped(name))\"")
        }
        for token in casks {
            lines.append("cask \"\(escaped(token))\"")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func installCommands(formulae: [String], casks: [String]) -> String {
        var lines: [String] = []
        if !formulae.isEmpty {
            lines.append(BrewPackage.command("install", kind: .formula, names: formulae))
        }
        if !casks.isEmpty {
            lines.append(BrewPackage.command("install", kind: .cask, names: casks))
        }
        return lines.joined(separator: "\n")
    }

    static func installScript(formulae: [String], casks: [String], caskListComplete: Bool) -> String {
        let warning = caskListComplete ? "" : "# \(incompleteCaskNotice)\n"
        return "#!/bin/bash\n" + warning + installCommands(formulae: formulae, casks: casks) + "\n"
    }

    static func plainList(_ names: [String]) -> String {
        names.joined(separator: "\n") + (names.isEmpty ? "" : "\n")
    }

    private static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
