import CoreServices
import Foundation

struct AppScanner: Sendable {
    struct Result: Sendable {
        let apps: [AppRecord]
        let steamLibraryApps: [AppRecord]
        let unreadablePaths: [String]
        let unreadableSteamLibraryPaths: [String]
        let roots: [String]
    }

    static var roots: [String] {
        ["/Applications", "/System/Applications", "/System/Library/CoreServices",
         "/Library/Apple/System/Applications",
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
    }

    static func covers(path: String, roots: [String] = roots) -> Bool {
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        return roots.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// 快速扫描：只解析元数据，不计算体积和图标。返回速度通常在 1 秒以内。
    func scan(
        roots: [String] = Self.roots,
        toolboxIndex: JetBrainsToolboxIndex? = nil,
        steamIndex: SteamLibraryIndex? = nil,
        brewIndex: HomebrewIndex? = nil,
        detectSteamGames: Bool = true
    ) async -> Result {
        let task = Task.detached(priority: .userInitiated) {
            let started = Date()
            let index = detectSteamGames ? (steamIndex ?? .build()) : SteamLibraryIndex()
            return Self.scanSynchronously(
                roots: roots, toolboxIndex: toolboxIndex ?? .build(), steamIndex: index,
                brewIndex: brewIndex ?? .build(), detectSteamGames: detectSteamGames, started: started
            )
        }
        return await task.value
    }

    private static func scanSynchronously(
        roots: [String], toolboxIndex: JetBrainsToolboxIndex, steamIndex: SteamLibraryIndex,
        brewIndex: HomebrewIndex, detectSteamGames: Bool, started: Date
    ) -> Result {
        let ownBundlePrefix: String? = AppConstants.developerBundlePrefix
        // An unmounted Steam library is outside the current scan, not an empty library.
        let steamRoots = detectSteamGames
            ? steamIndex.commonDirectories.filter { FileManager.default.fileExists(atPath: $0) }
            : []
        let scanRoots = roots + toolboxIndex.installLocations.sorted()
        let (discovered, unreadablePaths) = discoverApplications(roots: scanRoots)
        let (libraryApps, unreadableSteamLibraryPaths) = detectSteamGames
            ? discoverApplications(roots: steamRoots)
            : ([], [])
        let discoveredPaths = Set(discovered.map { $0.resolvedURL.standardizedFileURL.path })
        let libraryOnly = libraryApps.filter { !discoveredPaths.contains($0.resolvedURL.standardizedFileURL.path) }
        let libraryOnlyPaths = Set(libraryOnly.map { $0.url.path })
        let now = Date()

        var records: [AppRecord] = []
        records.reserveCapacity(discovered.count + libraryOnly.count)

        for item in discovered + libraryOnly {
            // 每个应用解析都会产生 Info.plist 字典、URL 和字符串等临时对象；
            // 整个扫描在同一个后台任务里，若不逐个释放，峰值会多出几十 MB。
            autoreleasepool {
                if let record = makeRecord(
                    appURL: item.url,
                    resolvedURL: item.resolvedURL,
                    brewIndex: brewIndex,
                    steamIndex: steamIndex,
                    toolboxIndex: toolboxIndex,
                    ownBundlePrefix: ownBundlePrefix,
                    now: now
                ) {
                    records.append(record)
                }
            }
        }

        guard detectSteamGames else {
            // 关闭检测后，Steam 生成的启动快捷方式也不再作为普通应用显示。
            records.removeAll { $0.isSteamShortcutApp }
            records.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            #if DEBUG
            print("[Custocub] 扫描 \(records.count) 个应用，用时 \(String(format: "%.2f", Date().timeIntervalSince(started))) 秒")
            #endif
            return Result(
                apps: records, steamLibraryApps: [], unreadablePaths: unreadablePaths,
                unreadableSteamLibraryPaths: [], roots: scanRoots
            )
        }

        let shortcuts = records.filter(\.isSteamShortcutApp)
        let shortcutsByName = Dictionary(grouping: shortcuts) {
            SteamDetector.shortcutNameKey($0.fileName ?? $0.displayName)
        }
        var libraryAppsToMerge = records.filter { libraryOnlyPaths.contains($0.path) && $0.source == .steam }
        records.removeAll { libraryOnlyPaths.contains($0.path) }

        // 同一个游戏目录里可能还有辅助 .app，只保留与目录同名的游戏本体。
        // 同时考虑快捷方式目录里通过符号链接指向的游戏本体，避免把辅助 .app 留下。
        let steamBundles = (records + libraryAppsToMerge).filter {
            $0.source == .steam && !$0.isSteamShortcutApp
        }
        let bundlesByFolder = Dictionary(grouping: steamBundles) { app -> String in
            // 没有 manifest 时退回应用包的父目录，仍能识别同一游戏目录里的辅助 .app。
            steamIndex.gameDirectory(for: app.resolvedPath)
                ?? (app.resolvedPath as NSString).deletingLastPathComponent
        }
        var helperPaths = Set<String>()
        for (folder, bundles) in bundlesByFolder where bundles.count > 1 {
            let gameName = SteamDetector.shortcutNameKey((folder as NSString).lastPathComponent)
            let mainBundles = bundles.filter { SteamDetector.shortcutNameKey($0.fileName ?? "") == gameName }
            if mainBundles.count == 1 {
                helperPaths.formUnion(bundles.filter { $0.path != mainBundles[0].path }.map(\.path))
            }
        }
        records.removeAll { helperPaths.contains($0.path) }
        libraryAppsToMerge.removeAll { helperPaths.contains($0.path) }

        // 优先使用库里的真实游戏包：把包信息合并到对应的 Steam 快捷方式，
        // 没有快捷方式时则作为普通应用加入清单。这样列表里不会同时出现
        // 启动快捷方式和游戏本体，体积也按游戏安装目录测量。
        for game in libraryAppsToMerge {
            let nameKey = SteamDetector.shortcutNameKey(game.fileName ?? game.displayName)
            let match = records.firstIndex { record in
                guard record.isSteamShortcutApp else { return false }
                if let gameID = game.steamAppID, record.steamAppID == gameID { return true }
                return !nameKey.isEmpty
                    && shortcutsByName[nameKey]?.count == 1
                    && SteamDetector.shortcutNameKey(record.fileName ?? record.displayName) == nameKey
            }
            if let match {
                records[match].bundleIdentifier = game.bundleIdentifier ?? records[match].bundleIdentifier
                records[match].version = game.version ?? records[match].version
                records[match].build = game.build ?? records[match].build
                records[match].architectures = game.architectures.isEmpty
                    ? records[match].architectures : game.architectures
                records[match].executablePath = game.executablePath ?? records[match].executablePath
                records[match].minimumSystemVersion = game.minimumSystemVersion ?? records[match].minimumSystemVersion
                records[match].installedAt = game.installedAt ?? records[match].installedAt
                records[match].updatedAt = game.updatedAt ?? records[match].updatedAt
                records[match].steamInstallPath = game.steamInstallPath ?? records[match].steamInstallPath
            } else {
                var game = game
                game.isSteamLibrary = true
                records.append(game)
            }
        }

        // 没有本地游戏包的旧快捷方式，如果 manifest 仍指向已安装目录，也按目录测体积。
        for index in records.indices where records[index].isSteamShortcutApp {
            if records[index].steamInstallPath == nil, let id = records[index].steamAppID {
                records[index].steamInstallPath = steamIndex.gameDirectory(forAppID: id)
            }
        }

        records.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        #if DEBUG
        print("[Custocub] 扫描 \(records.count) 个应用，用时 \(String(format: "%.2f", Date().timeIntervalSince(started))) 秒")
        #endif
        return Result(
            apps: records, steamLibraryApps: [], unreadablePaths: unreadablePaths,
            unreadableSteamLibraryPaths: unreadableSteamLibraryPaths, roots: scanRoots + steamRoots
        )
    }

    private struct DiscoveredApp {
        let url: URL
        let resolvedURL: URL
    }

    private static func discoverApplications(roots: [String]) -> ([DiscoveredApp], [String]) {
        let fileManager = FileManager.default
        var results: [DiscoveredApp] = []
        var seenResolvedPaths = Set<String>()
        var unreadablePaths = Set<String>()

        func recordApplication(at url: URL) {
            let resolved = url.resolvingSymlinksInPath()
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: resolved.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
            let key = resolved.standardizedFileURL.path
            guard seenResolvedPaths.insert(key).inserted else { return }
            results.append(DiscoveredApp(url: url, resolvedURL: resolved))
        }

        for root in roots {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            if rootURL.pathExtension.lowercased() == "app" {
                recordApplication(at: rootURL)
                continue
            }

            guard let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles],
                errorHandler: { url, error in
                    let error = error as NSError
                    let missingRoot = url.path == root && error.domain == NSCocoaErrorDomain
                        && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
                    if !missingRoot { unreadablePaths.insert(url.path) }
                    return true
                }
            ) else {
                unreadablePaths.insert(root)
                continue
            }

            while let item = enumerator.nextObject() {
                guard let url = item as? URL else { continue }

                // 不深入 .app 包内部，避免把 Xcode 等应用里的辅助应用重复列出。
                if url.pathExtension.lowercased() != "app" { continue }

                enumerator.skipDescendants()
                recordApplication(at: url)
            }
        }

        return (results, unreadablePaths.sorted())
    }

    private struct AppBundleInfo {
        let info: [String: Any]
        let infoURL: URL?
        let bundleRoot: URL
        let isIOS: Bool
        let usesContentsLayout: Bool
        let wrappedAppURL: URL?
        let wrappedAppPath: String?
    }

    private static func makeRecord(
        appURL: URL,
        resolvedURL: URL,
        brewIndex: HomebrewIndex,
        steamIndex: SteamLibraryIndex,
        toolboxIndex: JetBrainsToolboxIndex,
        ownBundlePrefix: String?,
        now: Date
    ) -> AppRecord? {
        let fileManager = FileManager.default
        let bundle = loadBundleInfo(appURL: appURL)
        let info = bundle.info
        let resolvedPath = resolvedURL.standardizedFileURL.path
        let originalPath = appURL.path

        let displayName = [stringValue(info["CFBundleDisplayName"]), stringValue(info["CFBundleName"])]
            .compactMap { $0 }
            .first(where: AppRecord.hasVisibleText)
            ?? appURL.deletingPathExtension().lastPathComponent

        // 系统应用的中文名称在 InfoPlist.loctable 里，第三方常用 <语言>.lproj。
        let resourcesURL = bundle.usesContentsLayout
            ? bundle.bundleRoot.appendingPathComponent("Contents/Resources", isDirectory: true)
            : bundle.bundleRoot
        let localizedNames = AppNameLocalizer.names(
            resourcesURL: resourcesURL,
            fallbackName: displayName
        )

        let bundleIdentifier = stringValue(info["CFBundleIdentifier"])
        let version = stringValue(info["CFBundleShortVersionString"])
            ?? stringValue(info["CFBundleVersion"])
        let build = stringValue(info["CFBundleVersion"])
        let minimumSystemVersion = stringValue(info["LSMinimumSystemVersion"])

        let executableURL = executableURL(for: bundle, fallbackName: stringValue(info["CFBundleExecutable"]))
        let executablePath = executableURL?.path
        let architectures = resolvedArchitectures(for: bundle, executableURL: executableURL)

        let isSystem = isSystemPath(originalPath) || isSystemPath(resolvedPath)
        let source = isSystem ? SourceMatch(source: .system) : classifySource(
            appURL: appURL, resolvedURL: resolvedURL, resolvedPath: resolvedPath, bundle: bundle,
            brewIndex: brewIndex, steamIndex: steamIndex, toolboxIndex: toolboxIndex
        )
        // Steam 快捷方式本身只是一段 run.sh，体积要按 App ID 指向的游戏目录测量。
        let steamInstallPath: String? = source.source == .steam
            ? (source.steamAppID.flatMap { steamIndex.gameDirectory(forAppID: $0) }
                ?? steamIndex.gameDirectory(for: resolvedPath))
            : nil
        let isOwnApp: Bool? = {
            guard let ownBundlePrefix,
                  let bundleIdentifier,
                  !bundleIdentifier.isEmpty else { return nil }
            return bundleIdentifier.lowercased().hasPrefix(ownBundlePrefix)
        }()
        let bundleValues = try? resolvedURL.resourceValues(forKeys: [
            .creationDateKey,
            .contentModificationDateKey,
            .addedToDirectoryDateKey
        ])
        let linkValues = try? appURL.resourceValues(forKeys: [
            .addedToDirectoryDateKey
        ])
        let rootValues = try? bundle.bundleRoot.resourceValues(forKeys: [
            .creationDateKey,
            .contentModificationDateKey,
            .addedToDirectoryDateKey
        ])
        let infoValues = bundle.infoURL.flatMap {
            try? $0.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        }
        let executableValues = executableURL.flatMap {
            try? $0.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        }

        let installedAt = linkValues?.addedToDirectoryDate
            ?? bundleValues?.addedToDirectoryDate
            ?? rootValues?.addedToDirectoryDate
            ?? bundleValues?.creationDate
            ?? rootValues?.creationDate
            ?? infoValues?.creationDate

        let updateCandidates = [
            infoValues?.contentModificationDate,
            executableValues?.contentModificationDate,
            bundleValues?.contentModificationDate,
            rootValues?.contentModificationDate
        ].compactMap { $0 }
        let updatedAt = updateCandidates.max()

        // 极少数 .app 目录没有可读的 Info.plist，仍然保留路径信息。
        if info.isEmpty && !fileManager.fileExists(atPath: resolvedURL.path) {
            return nil
        }

        return AppRecord(
            path: originalPath,
            resolvedPath: resolvedPath,
            name: displayName,
            localizedNames: localizedNames,
            bundleIdentifier: bundleIdentifier,
            version: version,
            build: build,
            executablePath: executablePath,
            source: source.source,
            isSystemApp: isSystem,
            architectures: architectures,
            isIOSApp: bundle.isIOS,
            wrappedAppPath: bundle.wrappedAppPath,
            sizeInBytes: nil,
            installedAt: installedAt,
            updatedAt: updatedAt,
            minimumSystemVersion: minimumSystemVersion,
            iconData: nil,
            lastSeenAt: now,
            steamAppID: source.steamAppID,
            steamInstallPath: steamInstallPath,
            isOwnApp: isOwnApp,
            isSourceInferred: source.isInferred,
            isSteamShortcut: source.isSteamShortcut
        )
    }

    private struct SourceMatch {
        let source: AppSource
        var isInferred = false
        var steamAppID: String? = nil
        var isSteamShortcut: Bool? = nil
    }

    private static func classifySource(
        appURL: URL, resolvedURL: URL, resolvedPath: String, bundle: AppBundleInfo,
        brewIndex: HomebrewIndex, steamIndex: SteamLibraryIndex, toolboxIndex: JetBrainsToolboxIndex
    ) -> SourceMatch {
        if bundle.isIOS && hasAppStoreReceipt(appURL: appURL, resolvedURL: resolvedURL, bundle: bundle) {
            return SourceMatch(source: .appStoreIOS)
        }
        if let appID = SteamDetector.shortcutAppID(for: appURL, info: bundle.info) {
            return SourceMatch(source: .steam, steamAppID: appID, isSteamShortcut: true)
        }
        let gameID = steamIndex.gameDirectory(for: resolvedPath).flatMap { steamIndex.gameIDsByDirectory[$0] }
        if gameID != nil || steamIndex.isInsideLibrary(resolvedPath: resolvedPath) {
            return SourceMatch(source: .steam, steamAppID: gameID, isSteamShortcut: false)
        }
        if toolboxIndex.contains(path: appURL.path, resolvedPath: resolvedPath) {
            return SourceMatch(source: .jetbrainsToolbox)
        }
        if !bundle.isIOS && hasAppStoreReceipt(appURL: appURL, resolvedURL: resolvedURL, bundle: bundle) {
            return SourceMatch(source: .appStore)
        }
        let homebrewMatch = brewIndex.match(appURL: appURL, resolvedPath: resolvedPath)
        if homebrewMatch == .installedPath {
            return SourceMatch(source: .homebrew)
        }
        // Spotlight 和同名 Cask 都只是兜底，不能覆盖明确的路径或包内证据。
        if hasSpotlightAppStoreID(at: resolvedURL) {
            return SourceMatch(source: bundle.isIOS ? .appStoreIOS : .appStore, isInferred: true)
        }
        if homebrewMatch == .nameOnly {
            return SourceMatch(source: .homebrew, isInferred: true)
        }
        return SourceMatch(source: .manual)
    }

    private static func loadBundleInfo(appURL: URL) -> AppBundleInfo {
        let fileManager = FileManager.default

        // 1. 标准 macOS 应用：App.app/Contents/Info.plist
        let contentsInfoURL = appURL.appendingPathComponent("Contents/Info.plist")
        if fileManager.fileExists(atPath: contentsInfoURL.path),
           let info = readInfoPlist(contentsInfoURL) {
            return AppBundleInfo(
                info: info,
                infoURL: contentsInfoURL,
                bundleRoot: appURL,
                isIOS: isIOSInfo(info),
                usesContentsLayout: true,
                wrappedAppURL: nil,
                wrappedAppPath: nil
            )
        }

        // 2. WrappedBundle 指向实际运行的应用，优先于枚举包装目录。
        let wrappedAlias = appURL.appendingPathComponent("WrappedBundle")
        if fileManager.fileExists(atPath: wrappedAlias.path),
           let bundle = wrappedBundleInfo(at: wrappedAlias.resolvingSymlinksInPath()) {
            return bundle
        }

        // 3. 兼容没有 WrappedBundle 链接的包装结构。
        let wrapperCandidates = [
            appURL.appendingPathComponent("Wrapper", isDirectory: true),
            appURL.appendingPathComponent("Contents/Wrapper", isDirectory: true)
        ]

        for wrapper in wrapperCandidates {
            if let bundle = firstWrappedApplication(in: wrapper) {
                return bundle
            }
        }

        // 4. 少数工具型应用直接使用根目录 Info.plist
        let rootInfoURL = appURL.appendingPathComponent("Info.plist")
        if let info = readInfoPlist(rootInfoURL) {
            return AppBundleInfo(
                info: info,
                infoURL: rootInfoURL,
                bundleRoot: appURL,
                isIOS: isIOSInfo(info),
                usesContentsLayout: false,
                wrappedAppURL: nil,
                wrappedAppPath: nil
            )
        }

        return AppBundleInfo(
            info: [:],
            infoURL: nil,
            bundleRoot: appURL,
            isIOS: false,
            usesContentsLayout: true,
            wrappedAppURL: nil,
            wrappedAppPath: nil
        )
    }

    private static func wrappedBundleInfo(at url: URL) -> AppBundleInfo? {
        guard let infoURL = existingInfoPlist(in: url), let info = readInfoPlist(infoURL) else { return nil }
        return AppBundleInfo(
            info: info,
            infoURL: infoURL,
            bundleRoot: url,
            isIOS: true,
            usesContentsLayout: infoURL.deletingLastPathComponent().lastPathComponent == "Contents",
            wrappedAppURL: url,
            wrappedAppPath: url.path
        )
    }

    private static func firstWrappedApplication(in directory: URL) -> AppBundleInfo? {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let candidates = contents
            .filter { $0.pathExtension.lowercased() == "app" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return candidates.lazy.compactMap { wrappedBundleInfo(at: $0) }.first
    }

    private static func existingInfoPlist(in appURL: URL) -> URL? {
        let candidates = [
            appURL.appendingPathComponent("Info.plist"),
            appURL.appendingPathComponent("Contents/Info.plist")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func readInfoPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    private static func isIOSInfo(_ info: [String: Any]) -> Bool {
        let platform = stringValue(info["DTPlatformName"])?.lowercased()
        let sdk = stringValue(info["DTSDKName"])?.lowercased()
        if platform == "iphonesimulator" || sdk?.hasPrefix("iphonesimulator") == true { return false }
        if boolValue(info["LSRequiresIPhoneOS"]) { return true }
        if platform == "iphoneos" || sdk?.hasPrefix("iphoneos") == true { return true }

        let supported = (info["CFBundleSupportedPlatforms"] as? [String])?
            .map { $0.lowercased() } ?? []
        if supported.contains("iphoneos") && !supported.contains("macosx") {
            return true
        }

        return false
    }

    private static func executableURL(for bundle: AppBundleInfo, fallbackName: String?) -> URL? {
        guard let name = fallbackName, !name.isEmpty else { return nil }
        let base = bundle.usesContentsLayout
            ? bundle.bundleRoot.appendingPathComponent("Contents/MacOS", isDirectory: true)
            : bundle.bundleRoot
        let url = base.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 有些游戏把 CFBundleExecutable 指向 shell 启动脚本（如 MonoKickstart），
    /// 真正的 Mach-O 在旁边的 `*.bin.osx` 或脚本里的 `./Game.bin.osx`。
    private static func resolvedArchitectures(for bundle: AppBundleInfo, executableURL: URL?) -> [String] {
        guard let executableURL else { return [] }
        let direct = MachOReader.architectures(of: executableURL)
        if !direct.isEmpty { return direct }

        let directory = bundle.usesContentsLayout
            ? bundle.bundleRoot.appendingPathComponent("Contents/MacOS", isDirectory: true)
            : bundle.bundleRoot
        let name = executableURL.lastPathComponent
        for companion in [name + ".bin.osx", name + ".bin", name + ".osx", name + "-bin"] {
            let architectures = MachOReader.architectures(of: directory.appendingPathComponent(companion))
            if !architectures.isEmpty { return architectures }
        }

        guard let data = try? Data(contentsOf: executableURL), data.count <= 64 * 1024,
              let script = String(data: data, encoding: .utf8) else { return [] }
        let regex = try? NSRegularExpression(
            pattern: #"(?:^|[\s"'`=])(\./[A-Za-z0-9._%+\-/ ]+)"#,
            options: [.anchorsMatchLines]
        )
        var candidates: [String] = []
        regex?.enumerateMatches(in: script, range: NSRange(script.startIndex..., in: script)) { match, _, _ in
            guard let match, match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: script) else { return }
            let candidate = String(script[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count > 2, !candidates.contains(candidate) {
                candidates.append(candidate)
            }
        }
        for candidate in candidates {
            let architectures = MachOReader.architectures(
                of: directory.appendingPathComponent(String(candidate.dropFirst(2)))
            )
            if !architectures.isEmpty { return architectures }
        }
        return []
    }

    private static func hasAppStoreReceipt(
        appURL: URL,
        resolvedURL: URL,
        bundle: AppBundleInfo
    ) -> Bool {
        let fileManager = FileManager.default
        // The resolved path has the same contents as the original symlink.
        let receiptLocations = ["Contents/_MASReceipt/receipt", "_MASReceipt/receipt"]
        if receiptLocations.contains(where: { location in
            fileManager.fileExists(atPath: resolvedURL.appendingPathComponent(location).path)
                || bundle.wrappedAppURL.map { fileManager.fileExists(atPath: $0.appendingPathComponent(location).path) } == true
        }) { return true }
        guard bundle.isIOS else { return false }
        return ["Wrapper", "Contents/Wrapper"].contains { directory in
            let url = appURL.appendingPathComponent(directory).appendingPathComponent("iTunesMetadata.plist")
            let id = readInfoPlist(url).flatMap { stringValue($0["itemId"]) }.flatMap(Int64.init)
            return (id ?? 0) > 0
        }
    }

    // Spotlight 可补齐缺失的包内收据，但不应覆盖当前管理器的明确路径。
    private static func hasSpotlightAppStoreID(at url: URL) -> Bool {
        guard let item = MDItemCreate(nil, url.path as CFString),
              let value = MDItemCopyAttribute(item, "kMDItemAppStoreAdamID" as CFString) else { return false }
        let id = (value as? NSNumber)?.int64Value ?? (value as? String).flatMap(Int64.init)
        return (id ?? 0) > 0
    }

    private static func isSystemPath(_ path: String) -> Bool {
        path.hasPrefix("/System/")
            || path.hasPrefix("/Library/Apple/")
            || path.hasPrefix("/System/Cryptexes/")
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return false
    }
}
