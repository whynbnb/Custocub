import Foundation

/// 每个快照单独存为一个 JSON 文件，重命名或写备注时不需要重写所有历史快照。
///
/// 原始快照 JSON 保留完整图标，作为可移植的源数据；应用启动时只读取
/// `SnapshotCache` 里的轻量副本。轻量副本去掉 PNG，只记录图标指纹和
/// 侧车文件位置，真正显示图标时再按需读取。
struct SnapshotRepository: Sendable {
    let directoryURL: URL

    private static let cacheVersion = 2

    private struct SourceAttributes {
        let size: Int64
        let modified: TimeInterval
    }

    private struct CacheManifest: Codable {
        var version: Int
        var sourceSize: Int64
        var sourceModified: TimeInterval
        var appCount: Int
        var iconCount: Int
    }

    private struct Metadata: Codable {
        var name: String
        var note: String
    }

    struct LoadResult: Sendable {
        var snapshots: [AppSnapshot] = []
        var unreadableFiles: [String] = []
    }

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directoryURL = support
                .appendingPathComponent("Custocub", isDirectory: true)
                .appendingPathComponent("Snapshots", isDirectory: true)
        }
    }

    /// 兼容测试或旧调用：传入文件路径时使用它所在目录。
    init(fileURL: URL) {
        self.directoryURL = fileURL.deletingLastPathComponent()
    }

    private var cacheDirectoryURL: URL {
        directoryURL
            .deletingLastPathComponent()
            .appendingPathComponent("SnapshotCache", isDirectory: true)
    }

    private var iconsDirectoryURL: URL {
        cacheDirectoryURL.appendingPathComponent("Icons", isDirectory: true)
    }

    func load() throws -> [AppSnapshot] { try loadWithIssues().snapshots }

    func loadWithIssues() throws -> LoadResult {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directoryURL.path) else { return LoadResult() }

        let files = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var result = LoadResult()
        for file in files where file.pathExtension.lowercased() == "json" {
            autoreleasepool {
                do {
                    let attributes = try sourceAttributes(file)
                    if let cached = loadCache(
                        sourceURL: file,
                        sourceSize: attributes.size,
                        sourceModified: attributes.modified
                    ) {
                        result.snapshots.append(applyingMetadata(to: cached, issues: &result.unreadableFiles))
                        return
                    }

                    let full = try decodeSource(file)
                    do {
                        let light = try buildCache(
                            from: full,
                            sourceURL: file,
                            sourceSize: attributes.size,
                            sourceModified: attributes.modified
                        )
                        result.snapshots.append(applyingMetadata(to: light, issues: &result.unreadableFiles))
                    } catch {
                        // 缓存写入失败不应让快照从界面消失；回退到完整数据，
                        // 下次启动会继续尝试构建缓存。
                        print("[Custocub] 快照缓存构建失败 \(file.lastPathComponent): \(error)")
                        result.snapshots.append(applyingMetadata(to: full, issues: &result.unreadableFiles))
                    }
                } catch {
                    // 单个损坏的快照文件不应阻止其他历史快照加载。
                    print("[Custocub] 跳过无法读取的快照 \(file.lastPathComponent): \(error)")
                    result.unreadableFiles.append(file.lastPathComponent)
                }
            }
        }
        return result
    }

    /// 保存完整快照，同时刷新派生缓存，返回可直接放进内存的轻量快照。
    @discardableResult
    func save(_ snapshot: AppSnapshot) throws -> AppSnapshot {
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )

        let source = Self.sourceSnapshot(snapshot)
        let url = fileURL(for: source.id)
        try Self.encoder.encode(source).write(to: url, options: [.atomic])
        return cachedSnapshot(source, at: url)
    }

    private static func sourceSnapshot(_ snapshot: AppSnapshot) -> AppSnapshot {
        var source = snapshot
        for index in source.apps.indices {
            if let data = source.apps[index].iconData, !data.isEmpty {
                source.apps[index].iconFingerprint = SnapshotIconStore.fingerprint(for: data)
            }
            // 原始快照不应依赖派生缓存的位置。
            source.apps[index].iconSnapshotID = nil
        }

        return source
    }

    private func cachedSnapshot(_ source: AppSnapshot, at url: URL) -> AppSnapshot {
        do {
            let attributes = try sourceAttributes(url)
            return try buildCache(
                from: source,
                sourceURL: url,
                sourceSize: attributes.size,
                sourceModified: attributes.modified
            )
        } catch {
            // 原始快照已经写成功；缓存失败时仍返回可用的完整快照。
            print("[Custocub] 快照缓存写入失败 \(url.lastPathComponent): \(error)")
            return source
        }
    }

    func importNew(_ snapshots: [AppSnapshot], excluding existingIDs: Set<UUID>) throws -> [AppSnapshot] {
        let fileManager = FileManager.default
        var seen = existingIDs
        let incoming = snapshots.filter { seen.insert($0.id).inserted && !fileManager.fileExists(atPath: fileURL(for: $0.id).path) }
        guard !incoming.isEmpty else { return [] }

        let staging = directoryURL.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let sources = try incoming.map { snapshot in
            var source = Self.sourceSnapshot(snapshot)
            source.isImported = true
            let temporary = staging.appendingPathComponent(fileURL(for: source.id).lastPathComponent)
            try Self.encoder.encode(source).write(to: temporary, options: [.atomic])
            return (source, temporary)
        }

        var published: [AppSnapshot] = []
        do {
            for (source, temporary) in sources {
                // Publishing a hard link is atomic and fails if the destination already exists.
                try fileManager.linkItem(at: temporary, to: fileURL(for: source.id))
                published.append(source)
            }
        } catch {
            for source in published {
                try? fileManager.removeItem(at: fileURL(for: source.id))
            }
            throw error
        }

        return published.map { cachedSnapshot($0, at: fileURL(for: $0.id)) }
    }

    func updateMetadata(for snapshot: AppSnapshot) throws {
        guard FileManager.default.fileExists(atPath: fileURL(for: snapshot.id).path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let url = metadataURL(for: snapshot.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Metadata(name: snapshot.name, note: snapshot.note))
        try data.write(to: url, options: [.atomic])
    }

    private func applyingMetadata(to snapshot: AppSnapshot, issues: inout [String]) -> AppSnapshot {
        let url = metadataURL(for: snapshot.id)
        do {
            let metadata = try JSONDecoder().decode(Metadata.self, from: Data(contentsOf: url))
            var updated = snapshot
            updated.name = metadata.name
            updated.note = metadata.note
            return updated
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return snapshot
        } catch {
            issues.append("\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)")
            return snapshot
        }
    }

    private func metadataURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("Metadata", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).json")
    }

    func delete(id: UUID) throws {
        let url = fileURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(at: cacheFileURL(for: id))
        try? FileManager.default.removeItem(at: metadataURL(for: id))
        try? FileManager.default.removeItem(at: manifestURL(for: id))
        SnapshotIconStore.remove(snapshotID: id, root: iconsDirectoryURL)
    }

    func decodeImport(from url: URL) throws -> [AppSnapshot] {
        let data = try Data(contentsOf: url)
        if let collection = try? Self.decoder.decode([AppSnapshot].self, from: data) {
            return collection
        }
        return [try Self.decoder.decode(AppSnapshot.self, from: data)]
    }

    func export(_ snapshot: AppSnapshot, to url: URL) throws {
        var full = (try? decodeSource(fileURL(for: snapshot.id))) ?? fullSnapshot(from: snapshot)
        full.name = snapshot.name
        full.note = snapshot.note
        try Self.exportEncoder.encode(full).write(to: url, options: [.atomic])
    }

    // MARK: - 派生缓存

    /// 缓存文件比原始快照新、且图标侧车目录存在时才复用。
    private func loadCache(
        sourceURL: URL,
        sourceSize: Int64,
        sourceModified: TimeInterval
    ) -> AppSnapshot? {
        guard let id = UUID(uuidString: sourceURL.deletingPathExtension().lastPathComponent),
              let manifestData = try? Data(contentsOf: manifestURL(for: id)),
              let manifest = try? JSONDecoder().decode(CacheManifest.self, from: manifestData),
              manifest.version == Self.cacheVersion,
              manifest.sourceSize == sourceSize,
              abs(manifest.sourceModified - sourceModified) < 0.001,
              manifest.iconCount == 0
                || FileManager.default.fileExists(
                    atPath: iconsDirectoryURL.appendingPathComponent(id.uuidString).path
                ),
              let data = try? Data(contentsOf: cacheFileURL(for: id)),
              var snapshot = try? Self.decoder.decode(AppSnapshot.self, from: data),
              snapshot.apps.count == manifest.appCount else {
            return nil
        }

        for index in snapshot.apps.indices
        where snapshot.apps[index].iconFingerprint?.isEmpty == false {
            snapshot.apps[index].iconSnapshotID = snapshot.id
        }
        return snapshot
    }

    /// 原始快照 → 轻量缓存：图标写入侧车，PNG 从内存副本中移除。
    private func buildCache(
        from snapshot: AppSnapshot,
        sourceURL: URL,
        sourceSize: Int64,
        sourceModified: TimeInterval
    ) throws -> AppSnapshot {
        var light = snapshot
        var iconCount = 0

        // 重写前清空这个快照的侧车目录，避免旧版本缓存或已变更的
        // 图标文件残留。原图仍完整保存在原始快照 JSON 里。
        try? FileManager.default.removeItem(
            at: iconsDirectoryURL.appendingPathComponent(snapshot.id.uuidString, isDirectory: true)
        )
        SnapshotIconStore.invalidateMemoryCache()

        for index in light.apps.indices {
            let app = light.apps[index]
            if let data = app.iconData, !data.isEmpty {
                try SnapshotIconStore.store(
                    data,
                    snapshotID: snapshot.id,
                    app: app,
                    root: iconsDirectoryURL
                )
                light.apps[index].iconFingerprint = app.iconFingerprint
                    ?? SnapshotIconStore.fingerprint(for: data)
                light.apps[index].iconSnapshotID = snapshot.id
                light.apps[index].iconData = nil
                iconCount += 1
            } else if app.iconFingerprint != nil {
                light.apps[index].iconSnapshotID = snapshot.id
            }
        }

        try FileManager.default.createDirectory(
            at: cacheDirectoryURL,
            withIntermediateDirectories: true
        )
        let data = try Self.encoder.encode(light)
        try data.write(to: cacheFileURL(for: snapshot.id), options: [.atomic])

        let manifest = CacheManifest(
            version: Self.cacheVersion,
            sourceSize: sourceSize,
            sourceModified: sourceModified,
            appCount: light.apps.count,
            iconCount: iconCount
        )
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: manifestURL(for: snapshot.id), options: [.atomic])
        SnapshotIconStore.invalidateMemoryCache()

        return light
    }

    private func fullSnapshot(from snapshot: AppSnapshot) -> AppSnapshot {
        var full = snapshot
        for index in full.apps.indices {
            let app = full.apps[index]
            let snapshotID = app.iconSnapshotID ?? snapshot.id
            if full.apps[index].iconData == nil,
               let data = SnapshotIconStore.iconData(snapshotID: snapshotID, app: app, root: iconsDirectoryURL) {
                full.apps[index].iconData = data
            }
            full.apps[index].iconSnapshotID = nil
        }
        return full
    }

    private func decodeSource(_ url: URL) throws -> AppSnapshot {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        return try Self.decoder.decode(AppSnapshot.self, from: data)
    }

    private func sourceAttributes(_ url: URL) throws -> SourceAttributes {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return SourceAttributes(
            size: Int64(values.fileSize ?? 0),
            modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0
        )
    }

    private func fileURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    private func cacheFileURL(for id: UUID) -> URL {
        cacheDirectoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    private func manifestURL(for id: UUID) -> URL {
        cacheDirectoryURL.appendingPathComponent("\(id.uuidString).manifest.json")
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let exportEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}
