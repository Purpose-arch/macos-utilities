import Foundation

/// Content-Addressable Storage on disk for blobs larger than the inline SQLite threshold.
/// Uses 2-char hex prefix sharding and atomic temp-file + fsync + rename writes.
final class CASStore {
    let rootURL: URL
    let tmpURL: URL
    private let fm = FileManager.default

    init(rootURL: URL) {
        self.rootURL = rootURL
        self.tmpURL = rootURL.appendingPathComponent("tmp", isDirectory: true)
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: tmpURL, withIntermediateDirectories: true)
    }

    func fileURL(forHex hex: String) -> URL {
        let prefix = String(hex.prefix(2))
        return rootURL
            .appendingPathComponent(prefix, isDirectory: true)
            .appendingPathComponent(hex, isDirectory: false)
    }

    func exists(hex: String) -> Bool {
        fm.fileExists(atPath: fileURL(forHex: hex).path)
    }

    /// Atomically writes compressed bytes into CAS. If hash file already exists, discards temp copy.
    func store(data: Data, hex: String) throws {
        let targetURL = fileURL(forHex: hex)
        if fm.fileExists(atPath: targetURL.path) {
            return
        }

        let shardURL = targetURL.deletingLastPathComponent()
        try fm.createDirectory(at: shardURL, withIntermediateDirectories: true)

        let tempFileURL = tmpURL.appendingPathComponent(UUID().uuidString, isDirectory: false)
        try data.write(to: tempFileURL, options: [])

        // fsync to guarantee durability before rename
        let fd = open(tempFileURL.path, O_RDONLY)
        if fd >= 0 {
            _ = fsync(fd)
            close(fd)
        }

        // Atomic rename (POSIX guarantees atomicity on same filesystem)
        if rename(tempFileURL.path, targetURL.path) != 0 {
            try? fm.removeItem(at: tempFileURL)
            if !fm.fileExists(atPath: targetURL.path) {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    }

    func read(hex: String) -> Data? {
        let url = fileURL(forHex: hex)
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    func delete(hex: String) {
        let url = fileURL(forHex: hex)
        try? fm.removeItem(at: url)
    }

    /// Removes leftover temp files from interrupted writes or crashes.
    func sweepTempFiles() -> Int {
        guard let entries = try? fm.contentsOfDirectory(at: tmpURL, includingPropertiesForKeys: nil) else {
            return 0
        }
        var removed = 0
        for url in entries {
            if (try? fm.removeItem(at: url)) != nil {
                removed += 1
            }
        }
        return removed
    }

    /// Lists all live shard blob hex names currently present on disk.
    func existingBlobHexes() -> Set<String> {
        var result = Set<String>()
        guard let shards = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return result
        }
        for shard in shards where shard.lastPathComponent != "tmp" {
            let isDir = (try? shard.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            guard let files = try? fm.contentsOfDirectory(at: shard, includingPropertiesForKeys: nil) else {
                continue
            }
            for file in files {
                result.insert(file.lastPathComponent)
            }
        }
        return result
    }

    func totalDiskBytes() -> Int64 {
        var total: Int64 = 0
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        for case let url as URL in enumerator {
            if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
