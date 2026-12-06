import Foundation

/// 启动时一次性建立 Homebrew Cask 索引，避免为每个应用执行 brew 命令。
struct HomebrewIndex: Sendable {
    static let caskroomRoots = [
        "/opt/homebrew/Caskroom",
        "/usr/local/Caskroom",
        "/home/linuxbrew/.linuxbrew/Caskroom"
    ]

    let appNames: Set<String>
    let caskNames: Set<String>
    /// Cask 安装收据记录的 .app 目标路径。
    let installedAppPaths: Set<String>
    var knownCaskroomRoots: Set<String> = Set(caskroomRoots)

    static func build() -> HomebrewIndex {
        let fileManager = FileManager.default
        var appNames = Set<String>()
        var caskNames = Set<String>()
        var installedAppPaths = Set<String>()
        var receiptIndex: ReceiptIndex?

        var roots = Set(caskroomRoots)
        if let brew = BrewService.locateExecutable() {
            for executable in [brew, brew.resolvingSymlinksInPath()] {
                let prefix = executable.deletingLastPathComponent().deletingLastPathComponent()
                roots.insert(prefix.appendingPathComponent("Caskroom", isDirectory: true).path)
            }
        }
        for root in roots where fileManager.fileExists(atPath: root) {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)

            let casks = (try? fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for cask in casks where (try? cask.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                caskNames.insert(cask.lastPathComponent.lowercased())
            }

            // 普通 cask 会把 .app 放在 Caskroom 里（可能是符号链接）。
            if let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
                    appNames.insert(url.lastPathComponent.lowercased())
                    enumerator.skipDescendants()
                }
            }

            // pkg 安装型 cask 的 .app 不在 Caskroom 里，需要通过安装收据反查。
            for cask in casks {
                let receiptURL = cask
                    .appendingPathComponent(".metadata", isDirectory: true)
                    .appendingPathComponent("INSTALL_RECEIPT.json")
                guard fileManager.fileExists(atPath: receiptURL.path) else { continue }
                guard let data = try? Data(contentsOf: receiptURL),
                      let receipt = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                let configURL = receiptURL.deletingLastPathComponent().appendingPathComponent("config.json")
                let configData = try? Data(contentsOf: configURL)
                installedAppPaths.formUnion(appArtifactPaths(in: receipt, configData: configData))

                if receiptIndex == nil {
                    receiptIndex = ReceiptIndex()
                }
                installedAppPaths.formUnion(
                    receiptIndex?.appPaths(inReceipt: receipt) ?? []
                )
            }
        }

        return HomebrewIndex(
            appNames: appNames,
            caskNames: caskNames,
            installedAppPaths: installedAppPaths,
            knownCaskroomRoots: roots.union(roots.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
        )
    }

    enum Match {
        case installedPath, nameOnly, none
    }

    func match(appURL: URL, resolvedPath: String) -> Match {
        let resolved = resolvedPath.lowercased()
        if knownCaskroomRoots.contains(where: {
            resolvedPath.hasPrefix($0 + "/") || appURL.path.hasPrefix($0 + "/")
        }) { return .installedPath }

        let original = appURL.standardizedFileURL.path.lowercased()
        if installedAppPaths.contains(original) || installedAppPaths.contains(resolved) { return .installedPath }

        let bundleName = appURL.lastPathComponent.lowercased()
        if appNames.contains(bundleName) { return .nameOnly }

        // 某些 cask 的 app 文件名和 token 不同，但通常包含 token。
        let normalizedName = appURL.deletingPathExtension().lastPathComponent.lowercased()
            .replacingOccurrences(of: " ", with: "-")
        return caskNames.contains(normalizedName) ? .nameOnly : .none
    }

    static func isCaskroomPath(_ path: String) -> Bool {
        caskroomRoots.contains { path.hasPrefix($0 + "/") }
    }

    static func appArtifactPaths(in receipt: [String: Any], configData: Data?) -> Set<String> {
        guard let artifacts = receipt["uninstall_artifacts"] as? [[String: Any]] else { return [] }
        let config = configData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let layers = ["explicit", "env", "default"].compactMap { config[$0] as? [String: Any] }
        return Set(artifacts.compactMap { artifact in
            let key = artifact["app"] == nil ? "app_image" : "app"
            let directoryKey = key == "app" ? "appdir" : "appimagedir"
            guard let arguments = artifact[key] as? [Any],
                  let source = arguments.first as? String else { return nil }
            let target = (arguments.last as? [String: Any])?["target"] as? String
                ?? (source as NSString).lastPathComponent
            guard target.lowercased().hasSuffix(".app") else { return nil }
            let expanded = (target as NSString).expandingTildeInPath
            if expanded.hasPrefix("/") {
                return URL(fileURLWithPath: expanded).standardizedFileURL.path.lowercased()
            }
            guard let directory = layers.compactMap({ $0[directoryKey] as? String }).first else { return nil }
            let url = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true)
            return url.appendingPathComponent(expanded).standardizedFileURL.path.lowercased()
        })
    }

    static func packageAppPaths(files: String, volume: String, installLocation: String) -> Set<String> {
        let base = URL(fileURLWithPath: volume, isDirectory: true)
            .appendingPathComponent(installLocation, isDirectory: true)
        return Set(files.split(whereSeparator: \.isNewline).compactMap { line in
            let components = line.split(separator: "/")
            guard let name = components.last, name.lowercased().hasSuffix(".app"), !name.hasPrefix("._"),
                  !components.dropLast().contains(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
            return base.appendingPathComponent(String(line)).standardizedFileURL.path.lowercased()
        })
    }

    /// 解析 Homebrew 安装收据里的 pkgutil 收据 ID，再查询这些 pkg 安装了哪些 .app。
    private final class ReceiptIndex {
        private var filePathsByReceipt: [String: Set<String>] = [:]
        private var installedReceipts: [String]?

        private static let pkgutilPath = "/usr/sbin/pkgutil"

        func appPaths(inReceipt root: [String: Any]) -> Set<String> {
            var patterns = Set<String>()
            Self.collectPkgutilIDs(from: root, into: &patterns)
            guard !patterns.isEmpty else { return [] }

            var paths = Set<String>()
            for pattern in patterns {
                for receipt in matchingReceipts(for: pattern) {
                    paths.formUnion(filesInstalledBy(receipt: receipt))
                }
            }
            return paths
        }

        private static func collectPkgutilIDs(from value: Any, into ids: inout Set<String>) {
            if let dictionary = value as? [String: Any] {
                for (key, child) in dictionary {
                    if key == "pkgutil" {
                        if let list = child as? [String] {
                            ids.formUnion(list)
                        } else if let single = child as? String {
                            ids.insert(single)
                        }
                    } else {
                        collectPkgutilIDs(from: child, into: &ids)
                    }
                }
            } else if let list = value as? [Any] {
                for child in list {
                    collectPkgutilIDs(from: child, into: &ids)
                }
            }
        }

        /// Homebrew 收据里的 ID 可能带通配符，例如 `com.microsoft.dotnet.*`。
        private func matchingReceipts(for pattern: String) -> [String] {
            if let installedReceipts, !pattern.contains("*"), !pattern.contains("?") {
                return installedReceipts.contains(pattern) ? [pattern] : []
            }

            if installedReceipts == nil {
                installedReceipts = Self.runPkgutil(arguments: ["--pkgs"])
                    .flatMap { $0.split(separator: "\n").map(String.init) }
                    ?? []
            }

            if !pattern.contains("*"), !pattern.contains("?") {
                return (installedReceipts ?? []).contains(pattern) ? [pattern] : []
            }

            let regex = Self.globRegex(for: pattern)
            return (installedReceipts ?? []).filter { $0.range(of: regex, options: .regularExpression) != nil }
        }

        private func filesInstalledBy(receipt: String) -> Set<String> {
            if let cached = filePathsByReceipt[receipt] { return cached }
            guard let output = Self.runPkgutil(arguments: ["--files", receipt]),
                  let metadata = Self.runPkgutil(arguments: ["--pkg-info-plist", receipt]),
                  let info = try? PropertyListSerialization.propertyList(from: Data(metadata.utf8), format: nil) as? [String: Any] else {
                filePathsByReceipt[receipt] = []
                return []
            }

            let paths = HomebrewIndex.packageAppPaths(
                files: output,
                volume: info["volume"] as? String ?? "/",
                installLocation: info["install-location"] as? String ?? ""
            )
            filePathsByReceipt[receipt] = paths
            return paths
        }

        private static func runPkgutil(arguments: [String]) -> String? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: pkgutilPath)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice

            ChildProcessRegistry.register(process)
            defer { ChildProcessRegistry.unregister(process) }

            do {
                try process.run()
            } catch {
                return nil
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        }

        private static func globRegex(for pattern: String) -> String {
            var result = "^"
            for character in pattern {
                switch character {
                case "*": result += ".*"
                case "?": result += "."
                default: result += NSRegularExpression.escapedPattern(for: String(character))
                }
            }
            result += "$"
            return result
        }
    }
}
