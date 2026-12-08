import Foundation

/// Steam 在 macOS 上会为游戏生成一个很小的启动快捷方式，放在 ~/Applications：
///
///     Game.app/
///       Contents/
///         Info.plist          CFBundleExecutable = run.sh
///         MacOS/run.sh        open steam://run/<AppID>
///         Resources/shortcut.icns
///
/// 这组特征比按游戏名称或 Bundle ID 判断可靠得多。
enum SteamDetector {
    private static let launchCommand = try? NSRegularExpression(
        pattern: #"^[\t ]*(?:exec[\t ]+)?(?:/usr/bin/)?open[\t ]+(?:[^#\r\n]*?[\t ]+)?["']?steam://run/([0-9]+)["']?(?=[\t ;]|$)"#,
        options: .anchorsMatchLines
    )

    static func shortcutAppID(for appURL: URL, info: [String: Any]) -> String? {
        guard (info["CFBundleExecutable"] as? String) == "run.sh" else { return nil }

        let scriptURL = appURL.appendingPathComponent("Contents/MacOS/run.sh")
        guard let data = try? Data(contentsOf: scriptURL),
              data.count <= 64 * 1024,
              let script = String(data: data, encoding: .utf8) else {
            return nil
        }

        return shortcutAppID(in: script)
    }

    static func shortcutAppID(in script: String) -> String? {
        guard let match = launchCommand?.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)),
              let id = Range(match.range(at: 1), in: script) else { return nil }
        return String(script[id])
    }

    static func shortcutNameKey(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

/// 解析 Steam 库目录，用于识别直接位于 `steamapps/common` 下的真实游戏包。
/// 这个索引不参与游戏分类的必需条件，只作为额外兼容。
struct SteamLibraryIndex: Sendable {
    let commonDirectories: [String]
    var gameIDsByDirectory: [String: String]
    /// AppID → 游戏安装目录。Steam 启动快捷方式用它定位真正的游戏目录。
    var directoriesByAppID: [String: String]

    init(
        commonDirectories: [String] = [],
        gameIDsByDirectory: [String: String] = [:],
        directoriesByAppID: [String: String] = [:]
    ) {
        self.commonDirectories = commonDirectories
        self.gameIDsByDirectory = gameIDsByDirectory
        self.directoriesByAppID = directoriesByAppID
    }

    static func build() -> SteamLibraryIndex {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let steamRoot = home.appendingPathComponent("Library/Application Support/Steam", isDirectory: true)

        var roots = Set<String>()
        if fileManager.fileExists(atPath: steamRoot.path) {
            roots.insert(steamRoot.path)
        }

        let vdfCandidates = [
            steamRoot.appendingPathComponent("steamapps/libraryfolders.vdf"),
            steamRoot.appendingPathComponent("config/libraryfolders.vdf")
        ]

        for vdf in vdfCandidates {
            guard let data = try? Data(contentsOf: vdf),
                  let text = String(data: data, encoding: .utf8) else { continue }

            let regex = try? NSRegularExpression(pattern: #""path"\s+"([^"]+)""#)
            let range = NSRange(text.startIndex..., in: text)
            regex?.enumerateMatches(in: text, range: range) { match, _, _ in
                guard let match,
                      match.numberOfRanges > 1,
                      let pathRange = Range(match.range(at: 1), in: text) else { return }
                let path = String(text[pathRange]).replacingOccurrences(of: "\\\\", with: "\\")
                if !path.isEmpty {
                    roots.insert(path)
                }
            }
        }

        let commonDirectories = roots
            .map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("steamapps/common", isDirectory: true)
                .resolvingSymlinksInPath().standardizedFileURL.path }
            .sorted()

        var games: [String: String] = [:]
        var directories: [String: String] = [:]
        for directory in commonDirectories {
            let common = URL(fileURLWithPath: directory, isDirectory: true)
            let manifests = (try? fileManager.contentsOfDirectory(
                at: common.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )) ?? []
            for manifest in manifests where manifest.lastPathComponent.hasPrefix("appmanifest_") && manifest.pathExtension == "acf" {
                guard let text = try? String(contentsOf: manifest, encoding: .utf8),
                      let folder = Self.installDirectory(in: text) else { continue }
                let appID = String(manifest.deletingPathExtension().lastPathComponent.dropFirst("appmanifest_".count))
                guard UInt64(appID) != nil else { continue }
                let game = common.appendingPathComponent(folder, isDirectory: true).resolvingSymlinksInPath().path
                games[game] = appID
                directories[appID] = game
            }
        }
        return SteamLibraryIndex(
            commonDirectories: commonDirectories,
            gameIDsByDirectory: games,
            directoriesByAppID: directories
        )
    }

    func gameDirectory(forAppID id: String) -> String? {
        directoriesByAppID[id] ?? gameIDsByDirectory.first { $0.value == id }?.key
    }

    func isInsideLibrary(resolvedPath: String) -> Bool {
        // The scanner already standardized this path.
        commonDirectories.contains { resolvedPath == $0 || resolvedPath.hasPrefix($0 + "/") }
    }

    func gameDirectory(for path: String) -> String? {
        guard !gameIDsByDirectory.isEmpty else { return nil }
        var directory = (path as NSString).deletingLastPathComponent
        while !directory.isEmpty && directory != "/" {
            if gameIDsByDirectory[directory] != nil { return directory }
            directory = (directory as NSString).deletingLastPathComponent
        }
        return nil
    }

    static func installDirectory(in manifest: String) -> String? {
        guard let range = manifest.range(of: #""installdir"\s+"[^"/]+""#, options: [.regularExpression, .caseInsensitive]),
              let folder = manifest[range].split(separator: "\"").last,
              folder != ".", folder != ".." else { return nil }
        return String(folder)
    }
}
