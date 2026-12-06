import Foundation

/// 递归计算应用包的实际占用空间。只统计普通文件，不跟随符号链接。
enum DirectorySize {
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey
    ]

    /// App inventory records a size only after a complete traversal.
    static func bytes(at url: URL) -> Int64? {
        let result = measure(at: url)
        return result.isComplete ? result.bytes : nil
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
