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
                includingPropertiesForKeys: [],
                options: [.skipsHiddenFiles]
            ) {
                // Drain temporary URL objects while walking large Caskroom trees.
                var finished = false
                while !finished {
                    finished = autoreleasepool {
                        for _ in 0..<256 {
                            guard let entry = enumerator.nextObject() else { return true }
                            guard let url = entry as? URL, url.pathExtension.lowercased() == "app" else { continue }
                            appNames.insert(url.lastPathComponent.lowercased())
                            enumerator.skipDescendants()
                        }
                        return false
                    }
                }
            }

            // pkg 安装型 cask 的 .app 不在 Caskroom 里，需要通过安装收据反查。
            for cask in casks {
                autoreleasepool {
                    let receiptURL = cask
                        .appendingPathComponent(".metadata", isDirectory: true)
                        .appendingPathComponent("INSTALL_RECEIPT.json")
                    guard let data = try? Data(contentsOf: receiptURL),
                          let receipt = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

                    let appPaths = appArtifactPaths(in: receipt) {
                        let configURL = receiptURL.deletingLastPathComponent().appendingPathComponent("config.json")
                        return try? Data(contentsOf: configURL)
                    }
                    installedAppPaths.formUnion(appPaths)

                    if receiptIndex == nil {
                        receiptIndex = ReceiptIndex()
                    }
                    installedAppPaths.formUnion(
                        receiptIndex?.appPaths(inReceipt: receipt) ?? []
                    )
                }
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

    static func appArtifactPaths(in receipt: [String: Any], loadConfig: () -> Data?) -> Set<String> {
        guard let artifacts = receipt["uninstall_artifacts"] as? [[String: Any]] else { return [] }
        var configLayers: [[String: Any]]?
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
            if configLayers == nil {
                let config = loadConfig().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                configLayers = ["explicit", "env", "default"].compactMap { config[$0] as? [String: Any] }
            }
            guard let directory = configLayers?.lazy.compactMap({ $0[directoryKey] as? String }).first else { return nil }
            let url = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true)
            return url.appendingPathComponent(expanded).standardizedFileURL.path.lowercased()
        })
    }

    static func packageAppPaths(files: String, volume: String, installLocation: String) -> Set<String> {
        packageAppPaths(entries: packageAppEntries(in: files), volume: volume, installLocation: installLocation)
    }

    private static func packageAppEntries(in files: String) -> [Substring] {
        files.split(whereSeparator: \.isNewline).filter { line in
            guard line.suffix(4).lowercased() == ".app" || line.last == "/" else { return false }
            let components = line.split(separator: "/")
            guard let name = components.last, name.suffix(4).lowercased() == ".app", !name.hasPrefix("._") else { return false }
            return !components.dropLast().contains { $0.suffix(4).lowercased() == ".app" }
        }
    }

    private static func packageAppPaths(entries: [Substring], volume: String, installLocation: String) -> Set<String> {
        let base = URL(fileURLWithPath: volume, isDirectory: true)
            .appendingPathComponent(installLocation, isDirectory: true)
        return Set(entries.map { base.appendingPathComponent(String($0)).standardizedFileURL.path.lowercased() })
    }

    /// 解析 Homebrew 安装收据里的 pkgutil 收据 ID，再查询这些 pkg 安装了哪些 .app。
    private final class ReceiptIndex {
        private var filePathsByReceipt: [String: Set<String>] = [:]
        private lazy var installedReceipts: Set<String> = {
            guard let output = Self.runPkgutil(arguments: ["--pkgs"]) else { return [] }
            return Set(output.split(whereSeparator: \.isNewline).map(String.init))
        }()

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
            if !pattern.contains("*"), !pattern.contains("?") {
                return installedReceipts.contains(pattern) ? [pattern] : []
            }
            guard let regex = try? NSRegularExpression(pattern: Self.globRegex(for: pattern)) else { return [] }
            return installedReceipts.filter { receipt in
                regex.firstMatch(in: receipt, range: NSRange(receipt.startIndex..., in: receipt)) != nil
            }
        }

        private func filesInstalledBy(receipt: String) -> Set<String> {
            if let cached = filePathsByReceipt[receipt] { return cached }
            let entries = Self.runPkgutil(arguments: ["--files", receipt]).map(HomebrewIndex.packageAppEntries) ?? []
            // CLI tools, drivers and supporting packages often contain no top-level app.
            // Only ask for the volume and install location if there's an app path to reconstruct.
            guard !entries.isEmpty,
                  let metadata = Self.runPkgutil(arguments: ["--pkg-info-plist", receipt]),
                  let info = try? PropertyListSerialization.propertyList(from: Data(metadata.utf8), format: nil) as? [String: Any] else {
                filePathsByReceipt[receipt] = []
                return []
            }

            let paths = HomebrewIndex.packageAppPaths(
                entries: entries,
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
