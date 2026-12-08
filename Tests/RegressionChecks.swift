import Foundation
import PDFKit

@main
struct RegressionChecks {
    @MainActor
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try await checkSnapshots(in: directory)
        try checkBrewSnapshotMetadata(in: directory)
        checkInventoryReportCoverage()
        checkScanPolicy()
        checkTreemapLayout()
        try checkDirectorySize(in: directory)
        try checkLinkedAppSize(in: directory)
        checkAppMatching()
        checkCaskComparison()
        checkSourceInference()
        checkSteamShortcuts()
        try await checkSourcePrecedence(in: directory)
        try await checkIOSScan(in: directory)
        try await checkSteamScan(in: directory)
        try await checkScriptLauncherArchitectures(in: directory)
        await checkBrewOutput()
        print("Custocub regression checks passed")
    }

    private static func checkLinkedAppSize(in directory: URL) throws {
        let fm = FileManager.default
        let wrapper = directory.appendingPathComponent("Linked bundle", isDirectory: true)
        let payload = directory.appendingPathComponent("Payload.app", isDirectory: true)
        let target = payload.appendingPathComponent("Contents", isDirectory: true)
        let entry = wrapper.appendingPathComponent("Contents")
        let localFile = wrapper.appendingPathComponent("Readme")
        try fm.createDirectory(at: wrapper, withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8192).write(to: localFile)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "example.linked"], format: .xml, options: 0)
            .write(to: target.appendingPathComponent("Info.plist"))
        try Data(repeating: 2, count: 16384).write(to: target.appendingPathComponent("Binary"))
        try fm.createSymbolicLink(at: target.appendingPathComponent("Loop"), withDestinationURL: wrapper)
        try fm.createSymbolicLink(at: target.appendingPathComponent("Duplicate"), withDestinationURL: target.appendingPathComponent("Binary"))

        let targetBytes = DirectorySize.bytes(at: target)!
        let localBytes = DirectorySize.bytes(at: localFile)!
        try fm.createSymbolicLink(atPath: entry.path, withDestinationPath: "../Payload.app/Contents")
        precondition(DirectorySize.appBytes(at: wrapper) == localBytes + targetBytes)
        precondition(DirectorySize.estimatedBytes(at: wrapper) == localBytes)

        let alias = directory.appendingPathComponent("Alias.app")
        try fm.createSymbolicLink(at: alias, withDestinationURL: wrapper)
        precondition(DirectorySize.appBytes(at: alias) == localBytes + targetBytes)

        try fm.removeItem(at: entry)
        try fm.createSymbolicLink(at: entry, withDestinationURL: wrapper)
        precondition(DirectorySize.appBytes(at: wrapper) == nil)
        try fm.removeItem(at: entry)
        try fm.createSymbolicLink(at: entry, withDestinationURL: entry)
        precondition(DirectorySize.appBytes(at: wrapper) == nil)
        try fm.removeItem(at: entry)
        try fm.createSymbolicLink(at: entry, withDestinationURL: directory.appendingPathComponent("Missing"))
        precondition(DirectorySize.appBytes(at: wrapper) == nil)
        try fm.removeItem(at: entry)

        let localTarget = wrapper.appendingPathComponent("Real Contents", isDirectory: true)
        try fm.moveItem(at: target, to: localTarget)
        try fm.createSymbolicLink(atPath: entry.path, withDestinationPath: "Real Contents")
        precondition(DirectorySize.appBytes(at: wrapper) == localBytes + targetBytes)
    }

    @MainActor
    private static func checkScanPolicy() {
        let now = Date()
        precondition(CustocubStore.shouldScanOnActivation(lastScanAt: nil, now: now))
        precondition(!CustocubStore.shouldScanOnActivation(lastScanAt: now, now: now))
        precondition(!CustocubStore.shouldScanOnActivation(lastScanAt: now.addingTimeInterval(-299), now: now))
        precondition(CustocubStore.shouldScanOnActivation(lastScanAt: now.addingTimeInterval(-301), now: now))
    }

    private static func checkTreemapLayout() {
        let bounds = CGRect(x: 12, y: 24, width: 920, height: 460)
        precondition(TreemapLayout.rectangles(for: [], in: bounds).isEmpty)
        precondition(TreemapLayout.rectangles(for: [1], in: .zero).isEmpty)
        precondition(TreemapLayout.rectangles(for: [1], in: bounds) == [bounds])

        for weights: [Double] in [[55, 34, 21, 13, 8, 5, 3, 2, 1], [1_000_000_000, 1, 1], Array(repeating: 1, count: 370)] {
            let rectangles = TreemapLayout.rectangles(for: weights, in: bounds)
            precondition(rectangles.count == weights.count)
            let total = weights.reduce(0, +)
            for (index, rectangle) in rectangles.enumerated() {
                let expectedArea = bounds.width * bounds.height * (weights[index] / total)
                precondition(abs(rectangle.width * rectangle.height / expectedArea - 1) < 1e-6)
                precondition(bounds.insetBy(dx: -1e-9, dy: -1e-9).contains(rectangle))
                for other in rectangles.prefix(index) {
                    let overlap = rectangle.intersection(other)
                    precondition(overlap.isNull || overlap.width * overlap.height < 1e-8)
                }
            }
        }
    }

    private static func checkDirectorySize(in directory: URL) throws {
        let root = directory.appendingPathComponent("Size fixture", isDirectory: true)
        let blocked = root.appendingPathComponent("Blocked", isDirectory: true)
        let file = root.appendingPathComponent("Readable")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8192).write(to: file)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Link"), withDestinationURL: file)

        let measured = DirectorySize.bytes(at: root)
        precondition(measured != nil && measured == DirectorySize.bytes(at: file))
        precondition(DirectorySize.bytes(at: blocked) == 0)
        precondition(DirectorySize.bytes(at: root.appendingPathComponent("Missing")) == nil)

        try Data(repeating: 2, count: 8192).write(to: blocked.appendingPathComponent("Hidden data"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: blocked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: blocked.path) }
        // A root test runner can bypass these permissions.
        if (try? FileManager.default.contentsOfDirectory(atPath: blocked.path)) == nil {
            precondition(DirectorySize.bytes(at: blocked) == nil)
            precondition(DirectorySize.bytes(at: root) == nil)
            precondition(DirectorySize.estimatedBytes(at: root) == measured)
        }

        var app = record(name: "Size Fixture")
        var measuredApp = record(name: "Measured")
        measuredApp.sizeInBytes = measured
        precondition(app.displaySize == L.t("未知"))
        precondition(AppRecord.totalSizeText(for: [app]) == L.t("未知"))
        precondition(AppRecord.totalSizeText(for: [app, measuredApp]) == L.t("%@（仅已测量）", measuredApp.displaySize))
        let source = InventoryReportSource.currentScan(apps: [app, measuredApp], lastScanAt: nil, unreadableScanPaths: [])
        precondition(InventoryReport.html(source).contains(L.t("%d 个应用的体积未知，未计入总占用。", 1)))
        let csv = InventoryReport.csv(source).components(separatedBy: "\r\n")
        let unmeasuredRow = csv.first { $0.hasPrefix("Size Fixture,") }
        precondition(unmeasuredRow?.split(separator: ",", omittingEmptySubsequences: false)[8].isEmpty == true)
        let before = AppSnapshot(name: "Before", apps: [app])
        app.sizeInBytes = measured
        precondition(AppChange.compare(before, AppSnapshot(name: "After", apps: [app])).changes.isEmpty)

        let cacheURL = directory.appendingPathComponent("size-cache.json")
        let old = [file.path: CachedAppSize(size: 1, updatedAt: nil, installedAt: nil, cachedAt: Date().timeIntervalSince1970)]
        try JSONEncoder().encode(old).write(to: cacheURL)
        var cache = SizeCache.load(fileURL: cacheURL)
        precondition(cache.entries.isEmpty)
        let version2 = ["version": 2, "entries": try JSONSerialization.jsonObject(with: JSONEncoder().encode(old))]
        try JSONSerialization.data(withJSONObject: version2).write(to: cacheURL)
        precondition(SizeCache.load(fileURL: cacheURL).entries.isEmpty)
        app.resolvedPath = file.path
        cache.update(app: app, size: 0)
        cache.save()
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: cacheURL.path)
        var loaded = SizeCache.load(fileURL: cacheURL)
        precondition(loaded.size(for: app) == 0)
        loaded.prune(validPaths: [app.resolvedPath])
        loaded.save()
        let unchangedDate = try cacheURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        precondition(unchangedDate == fixedDate)
        loaded.prune(validPaths: [])
        loaded.save()
        precondition(SizeCache.load(fileURL: cacheURL).entries.isEmpty)
    }

    private static func checkInventoryReportCoverage() {
        let app = record(name: "Example")
        let live = InventoryReportSource.currentScan(apps: [app], lastScanAt: nil, unreadableScanPaths: ["/Applications/Private"])
        let legacy = InventoryReportSource.snapshot(AppSnapshot(name: "Legacy", apps: [app]))
        var snapshot = AppSnapshot(name: "Empty", apps: [])
        snapshot.unreadableScanPaths = []
        let empty = InventoryReportSource.snapshot(snapshot)

        for (source, status) in [
            (live, L.t("扫描不完整：%d 个位置无法读取。", 1)),
            (legacy, L.t("未记录扫描覆盖状态")),
            (empty, L.t("已完成预定范围的扫描"))
        ] {
            precondition(InventoryReport.html(source).contains(status))
            precondition(InventoryReport.csv(source).contains(status))
            let pdf = PDFDocument(data: InventoryReport.pdf(source))
            let pdfText = pdf?.page(at: 0)?.string ?? ""
            let normalized = { (text: String) in text.filter { !$0.isWhitespace } }
            precondition(normalized(pdfText).contains(normalized(status)), "PDF text: \(pdfText)")
        }
        let csvLines = InventoryReport.csv(empty).components(separatedBy: "\r\n")
        precondition(csvLines.count == 3 && csvLines[0].split(separator: ",").count == csvLines[1].split(separator: ",", omittingEmptySubsequences: false).count)
    }

    private static func checkBrewSnapshotMetadata(in directory: URL) throws {
        let root = directory.appendingPathComponent("BrewSnapshots")
        let repo = BrewSnapshotRepository(directoryURL: root)
        let original = BrewSnapshot(name: "Original", note: "Original note", formulae: [], casks: [])
        let source = root.appendingPathComponent("\(original.id).json")
        try repo.save(original)
        let before = try Data(contentsOf: source)
        let unedited = try repo.load()
        precondition(unedited.snapshots.first?.name == original.name && unedited.unreadableFiles.isEmpty)

        var renamed = original
        renamed.name = "Renamed"
        renamed.note = "Edited note"
        try repo.updateMetadata(for: renamed)
        let after = try Data(contentsOf: source)
        precondition(after == before)
        let edited = try repo.load()
        precondition(edited.snapshots.first?.name == renamed.name && edited.snapshots.first?.note == renamed.note)

        let metadata = root.appendingPathComponent("Metadata/\(original.id).json")
        try Data("{".utf8).write(to: metadata)
        let damaged = try repo.load()
        precondition(damaged.snapshots.first?.name == original.name && damaged.unreadableFiles == ["Metadata/\(original.id).json"])
        try repo.delete(id: original.id)
        precondition(!FileManager.default.fileExists(atPath: source.path) && !FileManager.default.fileExists(atPath: metadata.path))
    }

    @MainActor
    private static func checkSnapshots(in directory: URL) async throws {
        let repo = SnapshotRepository(directoryURL: directory.appendingPathComponent("Snapshots"))
        var app = record(name: "Example")
        app.iconData = Data([1, 2, 3])
        let local = AppSnapshot(name: "Local", createdAt: Date(timeIntervalSince1970: 100), apps: [app])
        let light = try repo.save(local)
        let localURL = repo.directoryURL.appendingPathComponent("\(local.id).json")
        let original = try Data(contentsOf: localURL)

        var conflict = local
        conflict.apps[0].version = "9.9"
        // Simulate an import from a different machine with the same Mac name.
        let remote = AppSnapshot(name: "Imported", createdAt: Date(timeIntervalSince1970: 200), apps: [app])
        let imported = try repo.importNew([conflict, remote, remote], excluding: [])
        precondition(imported.map(\.id) == [remote.id])
        let afterImport = try Data(contentsOf: localURL)
        precondition(afterImport == original)

        var edited = light
        edited.name = "Renamed"
        edited.note = "A note"
        try repo.updateMetadata(for: edited)
        let afterMetadataEdit = try Data(contentsOf: localURL)
        precondition(afterMetadataEdit == original)
        let export = directory.appendingPathComponent("export.json")
        try repo.export(edited, to: export)
        let exported = try repo.decodeImport(from: export).first
        precondition(exported?.name == edited.name && exported?.note == edited.note)
        precondition(exported?.apps.first?.iconData == app.iconData)
        let legacyExport = try JSONSerialization.jsonObject(with: Data(contentsOf: export)) as? [String: Any]
        var absentCasks = legacyExport ?? [:]
        absentCasks.removeValue(forKey: "casks")
        absentCasks["brewVersion"] = "7.0"
        try JSONSerialization.data(withJSONObject: absentCasks).write(to: export)
        let legacy = try repo.decodeImport(from: export).first
        precondition(legacy?.hasCaskInventory == false)

        let badFile = repo.directoryURL.appendingPathComponent("broken.json")
        try Data("{".utf8).write(to: badFile)
        let loadResult = try repo.loadWithIssues()
        precondition(loadResult.unreadableFiles == ["broken.json"])
        precondition(loadResult.snapshots.first { $0.id == local.id }?.name == edited.name)
        let store = CustocubStore(repository: repo, sizeCache: SizeCache(fileURL: nil))
        await store.waitForSnapshots()
        precondition(store.latestSnapshot?.id == local.id)
        precondition(store.snapshots.count == 2)

        var sibling = app
        sibling.path = "/Applications/Example RC.app"
        var moved = app
        moved.path = "/Applications/Utilities/Example.app"
        let beforeMove = AppSnapshot(name: "Before move", createdAt: Date(timeIntervalSince1970: 300), apps: [app, sibling])
        let afterMove = AppSnapshot(name: "After move", createdAt: Date(timeIntervalSince1970: 400), apps: [moved, sibling])
        _ = try repo.save(beforeMove)
        let savedMove = try repo.save(afterMove)
        let reopened = CustocubStore(repository: repo, sizeCache: SizeCache(fileURL: nil))
        await reopened.waitForSnapshots()
        precondition(reopened.appStory(for: savedMove.apps[0]).appearances == 4)
    }

    private static func checkAppMatching() {
        let app = record(name: "Example")
        var rc = app
        rc.path = "/Applications/Example RC.app"
        var moved = app
        moved.path = "/Applications/Utilities/Example.app"
        moved.build = "2"
        let matches = AppChange.match([app, rc], [moved, rc])
        precondition(matches.previousByPath[moved.path]?.path == app.path)
        precondition(matches.added.isEmpty && matches.removed.isEmpty)
        var incomplete = AppSnapshot(name: "Incomplete", apps: [rc])
        incomplete.unreadableScanPaths = ["/Applications/Utilities"]
        let old = AppSnapshot(name: "Old", apps: [moved, rc])
        let incompleteComparison = AppChange.compare(old, incomplete)
        precondition(incompleteComparison.changes.isEmpty)
        precondition(incompleteComparison.unverifiedCount == 1 && incompleteComparison.unchangedCount == 1)
        precondition(AppChange.compare(incomplete, old).unverifiedCount == 1)

        var restricted = AppSnapshot(name: "Different scope", apps: [])
        restricted.scanRoots = ["/Volumes/Apps"]
        let restrictedComparison = AppChange.compare(old, restricted)
        precondition(restrictedComparison.changes.isEmpty && restrictedComparison.unchangedCount == 0)
        precondition(restrictedComparison.unverifiedCount == 2)
        precondition(AppChange.compare(restricted, old).unverifiedCount == 2)
        let report = ComparisonReport.markdown(older: old, newer: restricted, comparison: restrictedComparison)
        precondition(report.contains(L.t("%d 条应用记录因扫描覆盖范围无法确认新增或移除。", 2)))
    }

    private static func checkCaskComparison() {
        let cask = BrewCaskRecord(token: "example", version: "1", tap: "example/tools")
        let recorded = AppSnapshot(name: "Casks", apps: [], casks: [cask])
        var unrecorded = AppSnapshot(name: "Not captured", apps: [])
        precondition(BrewCaskChange.compare(recorded, unrecorded).isEmpty)
        unrecorded.casksCaptured = true
        precondition(BrewCaskChange.compare(recorded, unrecorded).map(\.kind) == [.removed])
        let caskReport = ComparisonReport.caskMarkdown(older: recorded, newer: unrecorded)
        precondition(caskReport.contains("`example/tools/example` · 1"))
        let incompleteCaskReport = ComparisonReport.caskMarkdown(older: recorded, newer: AppSnapshot(name: "Missing", apps: []))
        precondition(incompleteCaskReport.contains(L.t("至少一侧没有采集到完整的 Cask 清单。")))
        precondition(recorded.brewfileText.contains("tap \"example/tools\""))
        precondition(recorded.brewfileText.contains("cask \"example/tools/example\""))
        precondition(BrewService.decodeInventory(Data("{}".utf8)) == nil)
        precondition(BrewTapService.decodeTapInfo(Data("[]".utf8))?.isEmpty == true)
        precondition(BrewTapService.decodeTapInfo(Data("{}".utf8)) == nil)

        let older = BrewSnapshot(name: "Older", formulae: [], casks: [BrewPackage(kind: .cask, name: "example")])
        var partial = BrewSnapshot(name: "Partial", formulae: [BrewPackage(kind: .formula, name: "tool")], casks: [])
        partial.caskListComplete = false
        precondition(BrewComparisonReport.changes(older: older, newer: partial).map(\.kind) == [.added])
        let warning = "# \(BrewfileBuilder.incompleteCaskNotice)"
        unrecorded.casksCaptured = false
        precondition(unrecorded.brewfileText.contains(warning))
        precondition(!recorded.brewfileText.contains(warning))
        let script = BrewfileBuilder.installScript(formulae: ["tool"], casks: [], caskListComplete: false)
        precondition(script.hasPrefix("#!/bin/bash\n\(warning)\n"))
        precondition(script.contains("brew install tool"))
    }

    private static func checkSourceInference() {
        let app = record(name: "Example")
        let index = HomebrewIndex(appNames: [], caskNames: ["example"], installedAppPaths: [])
        precondition(index.match(appURL: URL(fileURLWithPath: app.path), resolvedPath: app.path) == .nameOnly)
        var inferred = app
        inferred.source = .homebrew
        inferred.isSourceInferred = true
        precondition(!inferred.hasSourceChange(from: app))
        inferred.isSourceInferred = false
        precondition(inferred.hasSourceChange(from: app))
        var unknown = app
        unknown.source = .manual
        precondition(!unknown.hasSourceChange(from: inferred) && !inferred.hasSourceChange(from: unknown))
        var spotlight = app
        spotlight.isSourceInferred = true
        precondition(!spotlight.hasSourceChange(from: inferred))
        let receipt = ["uninstall_artifacts": [["app": ["Example.app"]]]]
        let config = Data(#"{"default":{"appdir":"/Applications"},"explicit":{"appdir":"/Custom"}}"#.utf8)
        precondition(HomebrewIndex.appArtifactPaths(in: receipt, loadConfig: { config }) == ["/custom/example.app"])
        let pkgFiles = "VirtualBox.app/\nVirtualBox.app/Contents/Resources/Helper.app\n._VirtualBox.app\nusr/bin/vboxmanage"
        precondition(HomebrewIndex.packageAppPaths(files: pkgFiles, volume: "/", installLocation: "Applications/") == ["/applications/virtualbox.app"])
        precondition(HomebrewIndex.packageAppPaths(files: "Applications/Utilities/XQuartz.app", volume: "/", installLocation: "/") == ["/applications/utilities/xquartz.app"])
        let absoluteReceipt = ["uninstall_artifacts": [["app": ["Example.app", ["target": "/Other/Renamed.app"]] as [Any]]]]
        precondition(HomebrewIndex.appArtifactPaths(in: absoluteReceipt, loadConfig: {
            preconditionFailure("Absolute targets do not need Cask configuration")
        }) == ["/other/renamed.app"])
        var customIndex = index
        customIndex.knownCaskroomRoots.insert("/Custom/Caskroom")
        precondition(customIndex.match(appURL: URL(fileURLWithPath: app.path), resolvedPath: "/Custom/Caskroom/example/Example.app") == .installedPath)
    }

    private static func checkBrewOutput() async {
        let shell = URL(fileURLWithPath: "/bin/sh")
        let fixture = "printf '%s' '{\"formulae\":[],\"casks\":[]}'; printf '%s' 'Warning' >&2"
        let result = await BrewService.runQuiet(arguments: ["-c", fixture], separatesStandardError: true, executableURL: shell)
        precondition(result.result.succeeded)
        precondition(result.standardError == "Warning")
        precondition(BrewService.decodeInventory(Data(result.output.utf8))?.packageCount == 0)

        let task = Task {
            await BrewService.runQuiet(arguments: ["-c", "/bin/sleep 30"], executableURL: shell)
        }
        task.cancel()
        let cancelled = await task.value
        precondition(cancelled.result.wasCancelled)
    }

    private static func checkSteamShortcuts() {
        precondition(SteamDetector.shortcutAppID(in: "#!/bin/sh\nopen steam://run/42\n") == "42")
        precondition(SteamDetector.shortcutAppID(in: "exec /usr/bin/open -a Steam 'steam://run/123'\n") == "123")
        precondition(SteamDetector.shortcutAppID(in: "# open steam://run/42\necho steam://run/43\n") == nil)
        precondition(SteamDetector.shortcutAppID(in: "open steam://run/42other\n") == nil)
    }

    private static func checkSourcePrecedence(in directory: URL) async throws {
        let root = directory.appendingPathComponent("Source fixtures")
        var brewPaths = Set<String>()
        for name in ["Store", "Brew", "Toolbox", "Steam"] {
            let app = root.appendingPathComponent("\(name).app")
            let contents = app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            brewPaths.insert(app.standardizedFileURL.path.lowercased())
            if name != "Brew" {
                let receipt = contents.appendingPathComponent("_MASReceipt/receipt")
                try FileManager.default.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: receipt)
            }
        }
        let brew = HomebrewIndex(appNames: [], caskNames: [], installedAppPaths: brewPaths)
        let toolboxPath = root.appendingPathComponent("Toolbox.app").standardizedFileURL.path
        let toolbox = JetBrainsToolboxIndex(installLocations: [toolboxPath], resolvedLocations: [])
        let steam = root.appendingPathComponent("Steam.app/Contents")
        let script = steam.appendingPathComponent("MacOS/run.sh")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writePlist(["CFBundleExecutable": "run.sh"], to: steam.appendingPathComponent("Info.plist"))
        try Data("open steam://run/42\n".utf8).write(to: script)

        let result = await AppScanner().scan(
            roots: [root.path], toolboxIndex: toolbox, steamIndex: SteamLibraryIndex(commonDirectories: []), brewIndex: brew
        )
        let sources = Dictionary(uniqueKeysWithValues: result.apps.map { ($0.displayName, $0.source) })
        precondition(sources == [
            "Store": .appStore, "Brew": .homebrew, "Toolbox": .jetbrainsToolbox, "Steam": .steam
        ], "\(sources)")
        precondition(result.apps.allSatisfy { !$0.hasInferredSource })
        precondition(result.apps.first { $0.source == .steam }?.steamAppID == "42")
    }

    private static func checkIOSScan(in directory: URL) async throws {
        let root = directory.appendingPathComponent("App fixtures")
        let simulator = root.appendingPathComponent("CustocubSimulatorFixture.app/Contents/Info.plist")
        let wrapper = root.appendingPathComponent("CustocubWrapperFixture.app/Wrapper")
        let contents = wrapper.appendingPathComponent("Nested.app/Contents")
        let executable = contents.appendingPathComponent("MacOS/Fixture")
        for folder in [simulator.deletingLastPathComponent(), executable.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try writePlist(["DTPlatformName": "iphonesimulator", "LSRequiresIPhoneOS": true], to: simulator)
        try writePlist(["DTPlatformName": "iphoneos", "CFBundleExecutable": "Fixture"], to: contents.appendingPathComponent("Info.plist"))
        try Data().write(to: executable)
        let nonBundle = root.appendingPathComponent("CustocubRegularFileFixture.app")
        try Data().write(to: nonBundle)
        let external = directory.appendingPathComponent("External Tools/CustocubToolboxFixture.app")
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let toolbox = JetBrainsToolboxIndex(
            installLocations: [external.standardizedFileURL.path],
            resolvedLocations: [external.resolvingSymlinksInPath().standardizedFileURL.path]
        )
        let steam = SteamLibraryIndex(commonDirectories: [])
        let brew = HomebrewIndex(appNames: [], caskNames: [], installedAppPaths: [])
        let first = await AppScanner().scan(roots: [root.path], toolboxIndex: toolbox, steamIndex: steam, brewIndex: brew)
        let externalApp = first.apps.first { $0.path.hasSuffix("/CustocubToolboxFixture.app") }
        precondition(externalApp?.source == .jetbrainsToolbox)
        precondition(AppScanner.covers(path: external.path, roots: first.roots))
        precondition(!first.apps.contains { $0.path == nonBundle.path })
        precondition(first.apps.first { $0.path.contains("Simulator") }?.source == .manual)
        let wrapped = first.apps.first { $0.path.contains("Wrapper") }
        precondition(wrapped?.source == .manual && wrapped?.isIOSApp == true && wrapped?.executablePath == executable.path)
        let otherBundle = wrapper.appendingPathComponent("AHelper.app", isDirectory: true)
        try FileManager.default.createDirectory(at: otherBundle, withIntermediateDirectories: true)
        try writePlist(["CFBundleIdentifier": "test.helper"], to: otherBundle.appendingPathComponent("Info.plist"))
        try FileManager.default.createSymbolicLink(
            at: wrapper.deletingLastPathComponent().appendingPathComponent("WrappedBundle"),
            withDestinationURL: contents.deletingLastPathComponent()
        )
        try writePlist(["itemId": 123], to: wrapper.appendingPathComponent("iTunesMetadata.plist"))
        let second = await AppScanner().scan(roots: [root.path], toolboxIndex: toolbox, steamIndex: steam, brewIndex: brew)
        precondition(second.apps.first { $0.path.contains("Wrapper") }?.source == .appStoreIOS)
        precondition(second.apps.first { $0.path.contains("Wrapper") }?.executablePath?.hasSuffix("/Nested.app/Contents/MacOS/Fixture") == true)
    }

    private static func writePlist(_ dictionary: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
        try data.write(to: url)
    }

    private static func checkSteamScan(in directory: URL) async throws {
        let shortcuts = directory.appendingPathComponent("Steam shortcuts")
        let contents = shortcuts.appendingPathComponent("Game.app/Contents")
        let script = contents.appendingPathComponent("MacOS/run.sh")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writePlist(["CFBundleExecutable": "run.sh"], to: contents.appendingPathComponent("Info.plist"))
        try Data("open steam://run/42\n".utf8).write(to: script)

        let common = directory.appendingPathComponent("Library/steamapps/common")
        let gameDirectory = common.appendingPathComponent("Game", isDirectory: true)
        let game = gameDirectory.appendingPathComponent("Game.app")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        let helper = gameDirectory.appendingPathComponent("Game Helper.app")
        try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        let steam = SteamLibraryIndex(
            commonDirectories: [common.resolvingSymlinksInPath().standardizedFileURL.path],
            gameIDsByDirectory: [gameDirectory.resolvingSymlinksInPath().standardizedFileURL.path: "42"]
        )
        let toolbox = JetBrainsToolboxIndex(installLocations: [], resolvedLocations: [])
        let brew = HomebrewIndex(appNames: [], caskNames: [], installedAppPaths: [])
        let withShortcut = await AppScanner().scan(roots: [shortcuts.path], toolboxIndex: toolbox, steamIndex: steam, brewIndex: brew)
        let withoutShortcut = await AppScanner().scan(roots: [], toolboxIndex: toolbox, steamIndex: steam, brewIndex: brew)
        let offlineLibrary = directory.appendingPathComponent("Offline Steam Library/steamapps/common").path
        let withoutManifest = SteamLibraryIndex(commonDirectories: steam.commonDirectories + [offlineLibrary])
        let sameName = await AppScanner().scan(roots: [shortcuts.path], toolboxIndex: toolbox, steamIndex: withoutManifest, brewIndex: brew)
        precondition(sameName.apps.count == 1 && sameName.apps.first?.isSteamShortcutApp == true)
        precondition(!sameName.roots.contains(offlineLibrary))
        precondition(SteamLibraryIndex.installDirectory(in: #""installdir" "Game Folder""#) == "Game Folder")
        let resolvedGameDirectory = gameDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        precondition(withShortcut.apps.count == 1 && withShortcut.apps.first?.isSteamShortcutApp == true,
                     withShortcut.apps.map { "\($0.path) [\($0.steamAppID ?? "–")]" }.joined(separator: ", "))
        precondition(withShortcut.apps.first?.steamInstallPath == resolvedGameDirectory)
        precondition(withShortcut.steamLibraryApps.isEmpty)
        precondition(withoutShortcut.apps.count == 1 && withoutShortcut.apps.first?.source == .steam)
        precondition(withoutShortcut.apps.first?.steamAppID == "42" && withoutShortcut.apps.first?.isSteamShortcutApp == false)
        precondition(withoutShortcut.apps.first?.isSteamLibrary == true)
        precondition(withoutShortcut.apps.first?.steamInstallPath == resolvedGameDirectory)
        precondition(withoutShortcut.steamLibraryApps.isEmpty)
        precondition(withoutShortcut.roots.contains(common.resolvingSymlinksInPath().standardizedFileURL.path))
        let matches = AppChange.match(withShortcut.apps, withoutShortcut.apps)
        precondition(matches.added.isEmpty && matches.removed.isEmpty && matches.previousByPath.count == 1)

        var shortcut = withShortcut.apps[0]
        precondition(shortcut.sizeInBytes == nil && shortcut.needsSizeMeasurement)
        shortcut.isSteamShortcut = nil // Older snapshots inferred this from the Steam App ID.
        shortcut.sizeInBytes = 102_400
        precondition(shortcut.inventorySizeInBytes == 102_400 && shortcut.sizeSortValue == 102_400)
        var cache = SizeCache(fileURL: nil)
        cache.update(app: shortcut, size: 102_400)
        precondition(cache.size(for: shortcut) == 102_400)

        var gameApp = withoutShortcut.apps[0]
        precondition(gameApp.needsSizeMeasurement)
        gameApp.sizeInBytes = 5_000_000
        let legacy = AppSnapshot(name: "Legacy Steam sizes", apps: [shortcut, gameApp])
        precondition(legacy.totalSize == 5_102_400)
        precondition(legacy.totalSizeText == AppRecord.totalSizeText(for: [shortcut, gameApp]))
        let report = InventoryReportSource.snapshot(legacy)
        precondition(InventoryReport.csv(report).contains(",102400,"))
        precondition(InventoryReport.csv(report).contains(",5000000,"))
        precondition(!InventoryReport.html(report).contains(L.t("%d 个应用的体积未知，未计入总占用。", 1)))
        shortcut.sizeInBytes = nil
        precondition(AppChange.compare(legacy, AppSnapshot(name: "Current Steam sizes", apps: [shortcut, gameApp])).changes.isEmpty)

        let disabled = await AppScanner().scan(
            roots: [shortcuts.path], toolboxIndex: toolbox, steamIndex: steam, brewIndex: brew,
            detectSteamGames: false
        )
        precondition(disabled.apps.isEmpty && disabled.steamLibraryApps.isEmpty)
        precondition(!disabled.roots.contains(common.resolvingSymlinksInPath().standardizedFileURL.path))

        let linkedApps = directory.appendingPathComponent("Linked Apps")
        try FileManager.default.createDirectory(at: linkedApps, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedApps.appendingPathComponent("Game.app"), withDestinationURL: game)
        let withLink = await AppScanner().scan(roots: [linkedApps.path], toolboxIndex: toolbox, steamIndex: steam, brewIndex: brew)
        precondition(withLink.apps.count == 1 && withLink.apps.first?.source == .steam)
        precondition(withLink.steamLibraryApps.isEmpty)
    }

    private static func checkScriptLauncherArchitectures(in directory: URL) async throws {
        let root = directory.appendingPathComponent("Script Launcher")
        let app = root.appendingPathComponent("Launcher.app")
        let contents = app.appendingPathComponent("Contents")
        let macos = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try writePlist(
            ["CFBundleExecutable": "Launcher", "CFBundleIdentifier": "test.launcher"],
            to: contents.appendingPathComponent("Info.plist")
        )
        try Data("#!/bin/sh\n./Launcher.bin.osx\n".utf8).write(to: macos.appendingPathComponent("Launcher"))
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"),
            to: macos.appendingPathComponent("Launcher.bin.osx")
        )
        let toolbox = JetBrainsToolboxIndex(installLocations: [], resolvedLocations: [])
        let steam = SteamLibraryIndex(commonDirectories: [])
        let brew = HomebrewIndex(appNames: [], caskNames: [], installedAppPaths: [])
        let result = await AppScanner().scan(
            roots: [root.path], toolboxIndex: toolbox, steamIndex: steam, brewIndex: brew
        )
        let launcher = result.apps.first { $0.path.hasSuffix("/Launcher.app") }
        precondition(launcher?.architectures.isEmpty == false, "script launcher should resolve its companion Mach-O")
    }

    private static func record(name: String) -> AppRecord {
        let path = "/Applications/\(name).app"
        return AppRecord(
            path: path, resolvedPath: path, name: name, bundleIdentifier: "org.example.app",
            version: "1", build: "1", executablePath: nil, source: .appStore,
            isSystemApp: false, architectures: ["arm64"], isIOSApp: false,
            wrappedAppPath: nil, sizeInBytes: nil, installedAt: nil, updatedAt: nil,
            minimumSystemVersion: nil, iconData: nil, lastSeenAt: Date(timeIntervalSince1970: 100)
        )
    }
}
