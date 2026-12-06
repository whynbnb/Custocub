import Foundation

/// 递归计算应用包内普通文件的实际占用空间。
enum DirectorySize {
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey
    ]

    static func bytes(at url: URL) -> Int64? {
        let result = measure(at: url)
        return result.isComplete ? result.bytes : nil
    }

    /// App inventory records a size only after all parts of the bundle are measured.
    static func appBytes(at url: URL) -> Int64? {
        // App wrappers can link the entire bundle or only its Contents directory.
        let bundle = url.resolvingSymlinksInPath()
        guard bundle.path != "/",
              let bundleValues = try? bundle.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              bundleValues.isDirectory == true, bundleValues.isSymbolicLink == false else { return nil }
        guard let localBytes = bytes(at: bundle) else { return nil }

        let contents = bundle.appendingPathComponent("Contents")
        guard (try? contents.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true else {
            return localBytes
        }
        let target = contents.resolvingSymlinksInPath()
        let bundlePath = bundle.path
        let targetPath = target.path
        guard targetPath != bundlePath, !bundlePath.hasPrefix(targetPath + "/"), targetPath != "/",
              let targetValues = try? target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              targetValues.isDirectory == true, targetValues.isSymbolicLink == false,
              (try? target.appendingPathComponent("Info.plist").resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            return nil
        }

        // A target inside the bundle has already been traversed at its real path.
        if targetPath.hasPrefix(bundlePath + "/") { return localBytes }
        guard let linkedBytes = bytes(at: target) else { return nil }
        return localBytes + linkedBytes
    }

    /// Homebrew cleanup displays estimates and can use the readable portion of a directory.
    static func estimatedBytes(at url: URL) -> Int64 {
        measure(at: url).bytes
    }

    private static func measure(at url: URL) -> (bytes: Int64, isComplete: Bool) {
        let fileManager = FileManager.default
        guard let root = try? url.resourceValues(forKeys: keys), let isDirectory = root.isDirectory else {
            return (0, false)
        }

        if !isDirectory {
            let bytes = fileSize(root)
            return (bytes ?? 0, bytes != nil)
        }

        var isComplete = true
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in
                isComplete = false
                return true
            }
        ) else { return (0, false) }

        var total: Int64 = 0
        for case let child as URL in enumerator {
            if Task.isCancelled { return (total, false) }
            guard let values = try? child.resourceValues(forKeys: keys),
                  let bytes = fileSize(values) else {
                isComplete = false
                continue
            }
            total += bytes
        }
        return (total, isComplete)
    }

    private static func fileSize(_ values: URLResourceValues) -> Int64? {
        // 只统计普通文件，不跟随符号链接。
        if values.isSymbolicLink == true { return 0 }
        guard let isRegularFile = values.isRegularFile else { return nil }
        if !isRegularFile { return 0 }
        return (values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize).map(Int64.init)
    }
}
