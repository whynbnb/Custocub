import Foundation

/// Homebrew 快照单独存储，与应用快照互不干扰。
struct BrewSnapshotRepository: Sendable {
    let directoryURL: URL

    private struct Metadata: Codable {
        let name: String
        let note: String
    }

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directoryURL = support
                .appendingPathComponent("Custocub", isDirectory: true)
                .appendingPathComponent("BrewSnapshots", isDirectory: true)
        }
    }

    func load() throws -> (snapshots: [BrewSnapshot], unreadableFiles: [String]) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directoryURL.path) else { return ([], []) }

        let files = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var snapshots: [BrewSnapshot] = []
        var unreadableFiles: [String] = []
        for file in files where file.pathExtension.lowercased() == "json" {
            do {
                let data = try Data(contentsOf: file)
                var snapshot = try Self.decoder.decode(BrewSnapshot.self, from: data)
                let metadata = metadataURL(for: snapshot.id)
                do {
                    let edits = try Self.decoder.decode(Metadata.self, from: Data(contentsOf: metadata))
                    snapshot.name = edits.name
                    snapshot.note = edits.note
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                    // Snapshots without edits still use the name and note stored at capture.
                } catch {
                    unreadableFiles.append("Metadata/\(metadata.lastPathComponent)")
                }
                snapshots.append(snapshot)
            } catch {
                print("[Custocub] 跳过无法读取的 Homebrew 快照 \(file.lastPathComponent): \(error)")
                unreadableFiles.append(file.lastPathComponent)
            }
        }
        return (snapshots, unreadableFiles)
    }

    func save(_ snapshot: BrewSnapshot) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(snapshot)
        try data.write(to: fileURL(for: snapshot.id), options: [.atomic])
    }

    func updateMetadata(for snapshot: BrewSnapshot) throws {
        guard FileManager.default.fileExists(atPath: fileURL(for: snapshot.id).path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let url = metadataURL(for: snapshot.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let edits = Metadata(name: snapshot.name, note: snapshot.note)
        try Self.encoder.encode(edits).write(to: url, options: [.atomic])
    }

    func delete(id: UUID) throws {
        let url = fileURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(at: metadataURL(for: id))
    }

    private func fileURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    private func metadataURL(for id: UUID) -> URL {
        directoryURL.appendingPathComponent("Metadata", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).json")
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
}
