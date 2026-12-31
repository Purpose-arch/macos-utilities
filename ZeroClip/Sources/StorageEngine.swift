import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Pure C SQLite3 storage engine paired with CASStore.
/// Zero ORM overhead, zero artificial history/size caps, zero copy_count column.
/// Re-copying an existing item simply bumps last_copied_at to move it to the top.
final class StorageEngine {
    static let inlineThresholdBytes = 256 * 1024

    let dbURL: URL
    let cas: CASStore
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.local.zeroclip.storage", qos: .utility)

    init(directoryURL: URL) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        self.dbURL = directoryURL.appendingPathComponent("zeroclip.sqlite", isDirectory: false)
        self.cas = CASStore(rootURL: directoryURL.appendingPathComponent("cas", isDirectory: true))

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "ZeroClip.SQLite", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        self.db = handle

        sqlite3_busy_timeout(handle, 5_000)
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA foreign_keys = ON;")
        try execute("PRAGMA auto_vacuum = INCREMENTAL;")
        try createSchema()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func createSchema() throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS items (
            id             INTEGER PRIMARY KEY,
            created_at     REAL    NOT NULL,
            last_copied_at REAL    NOT NULL,
            source_bundle  TEXT,
            primary_kind   INTEGER NOT NULL,
            preview_text   TEXT    NOT NULL,
            total_bytes    INTEGER NOT NULL,
            stored_bytes   INTEGER NOT NULL,
            pinned         INTEGER NOT NULL DEFAULT 0,
            primary_hash   BLOB    NOT NULL,
            thumbnail_data BLOB
        );
        CREATE UNIQUE INDEX IF NOT EXISTS idx_items_hash ON items(primary_hash);
        CREATE INDEX IF NOT EXISTS idx_items_order ON items(pinned DESC, last_copied_at DESC);

        CREATE TABLE IF NOT EXISTS blobs (
            hash         BLOB    PRIMARY KEY,
            codec        INTEGER NOT NULL,
            raw_size     INTEGER NOT NULL,
            stored_size  INTEGER NOT NULL,
            storage_loc  INTEGER NOT NULL,
            inline_data  BLOB,
            ref_count    INTEGER NOT NULL DEFAULT 0
        ) WITHOUT ROWID;

        CREATE TABLE IF NOT EXISTS representations (
            item_id      INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            uti          TEXT    NOT NULL,
            hash         BLOB    NOT NULL REFERENCES blobs(hash),
            PRIMARY KEY (item_id, uti)
        ) WITHOUT ROWID;
        """
        try execute(sql)
    }

    private func execute(_ sql: String) throws {
        guard let db else { return }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errMsg { sqlite3_free(errMsg) }
            throw NSError(domain: "ZeroClip.SQLite", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func withTransaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let value = try body()
            try execute("COMMIT;")
            return value
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    /// Inserts a newly captured clipboard payload or bumps an identical item to the top.
    /// Returns (item, wasBumped).
    func upsert(payload: CapturedPayload, preferHEIC: Bool, timestamp: Double = Date().timeIntervalSince1970) throws -> (ClipItem, Bool)? {
        guard !payload.representations.isEmpty else { return nil }

        // Compute stable primary SHA-256 from first/primary representation's raw bytes.
        let primaryRep = payload.representations[0]
        let primaryHash = MediaCodec.sha256(of: primaryRep.data)

        return try queue.sync {
            // Fast path: identical content already stored — just bump last_copied_at. No counter!
            if let existing = try findItemByPrimaryHashLocked(primaryHash) {
                try updateLastCopiedLocked(id: existing.id, timestamp: timestamp)
                var bumped = existing
                bumped.lastCopiedAt = timestamp
                return (bumped, true)
            }

            // Prepare compressed/optimized representations outside the SQLite write lock.
            struct PreparedBlob {
                let uti: String
                let hash: Data
                let hex: String
                let codec: BlobCodec
                let rawSize: Int64
                let data: Data
                let isInline: Bool
            }

            var seenUTIs = Set<String>()
            var prepared: [PreparedBlob] = []
            var totalRawBytes: Int64 = 0
            var totalStoredBytes: Int64 = 0

            for rep in payload.representations {
                let outData: Data
                let outUTI: String
                let codec: BlobCodec

                if MediaCodec.isImageUTI(rep.uti) {
                    let optimized = MediaCodec.optimizeImage(rep.data, sourceUTI: rep.uti, preferHEIC: preferHEIC)
                    outData = optimized.data
                    outUTI = optimized.uti
                    codec = optimized.codec
                } else if MediaCodec.isTextLikeUTI(rep.uti) {
                    let compressed = MediaCodec.compressText(rep.data)
                    outData = compressed.data
                    outUTI = rep.uti
                    codec = compressed.codec
                } else {
                    outData = rep.data
                    outUTI = rep.uti
                    codec = .raw
                }

                // Avoid duplicate UTI rows (e.g. if TIFF converted to PNG and pasteboard already had PNG).
                guard !seenUTIs.contains(outUTI) else { continue }
                seenUTIs.insert(outUTI)

                let hash = MediaCodec.sha256(of: outData)
                let hex = MediaCodec.hexString(from: hash)
                let isInline = outData.count <= Self.inlineThresholdBytes

                if !isInline {
                    try cas.store(data: outData, hex: hex)
                }

                totalRawBytes += Int64(rep.data.count)
                totalStoredBytes += Int64(outData.count)

                prepared.append(PreparedBlob(
                    uti: outUTI,
                    hash: hash,
                    hex: hex,
                    codec: codec,
                    rawSize: Int64(rep.data.count),
                    data: outData,
                    isInline: isInline
                ))
            }

            guard !prepared.isEmpty else { return nil }

            let newItem = try withTransaction { () -> ClipItem in
                let itemID = try insertItemLocked(
                    createdAt: timestamp,
                    lastCopiedAt: timestamp,
                    sourceBundle: payload.sourceBundle,
                    kind: payload.kind,
                    previewText: payload.previewText,
                    totalBytes: totalRawBytes,
                    storedBytes: totalStoredBytes,
                    primaryHash: primaryHash,
                    thumbnailData: payload.thumbnailData
                )

                for blob in prepared {
                    try insertBlobIfNeededLocked(
                        hash: blob.hash,
                        codec: blob.codec,
                        rawSize: blob.rawSize,
                        storedSize: Int64(blob.data.count),
                        isInline: blob.isInline,
                        inlineData: blob.isInline ? blob.data : nil
                    )
                    try insertRepresentationLocked(itemID: itemID, uti: blob.uti, hash: blob.hash)
                    try incrementRefCountLocked(hash: blob.hash)
                }

                return ClipItem(
                    id: itemID,
                    createdAt: timestamp,
                    lastCopiedAt: timestamp,
                    sourceBundle: payload.sourceBundle,
                    kind: payload.kind,
                    previewText: payload.previewText,
                    totalBytes: totalRawBytes,
                    storedBytes: totalStoredBytes,
                    pinned: false,
                    primaryHash: primaryHash,
                    thumbnailData: payload.thumbnailData
                )
            }
            return (newItem, false)
        }
    }

    func loadHotItems() -> [ClipItem] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT id, created_at, last_copied_at, source_bundle, primary_kind,
                   preview_text, total_bytes, stored_bytes, pinned, primary_hash, thumbnail_data
            FROM items
            ORDER BY pinned DESC, last_copied_at DESC;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }

            var items: [ClipItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let item = decodeItemRow(stmt) {
                    items.append(item)
                }
            }
            return items
        }
    }

    /// Lazily reads & transparently decompresses all representations for a selected item.
    func loadRepresentations(for itemID: Int64) -> [CapturedRepresentation] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT r.uti, b.hash, b.codec, b.storage_loc, b.inline_data
            FROM representations r
            JOIN blobs b ON b.hash = r.hash
            WHERE r.item_id = ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_int64(stmt, 1, itemID)
            var result: [CapturedRepresentation] = []

            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let utiPtr = sqlite3_column_text(stmt, 0),
                      let hashPtr = sqlite3_column_blob(stmt, 1) else { continue }
                let uti = String(cString: utiPtr)
                let hashLen = Int(sqlite3_column_bytes(stmt, 1))
                let hash = Data(bytes: hashPtr, count: hashLen)
                let codec = BlobCodec(rawValue: Int(sqlite3_column_int(stmt, 2))) ?? .raw
                let storageLoc = sqlite3_column_int(stmt, 3)

                let rawStored: Data?
                if storageLoc == 0 {
                    if let blobPtr = sqlite3_column_blob(stmt, 4) {
                        rawStored = Data(bytes: blobPtr, count: Int(sqlite3_column_bytes(stmt, 4)))
                    } else {
                        rawStored = Data()
                    }
                } else {
                    rawStored = cas.read(hex: MediaCodec.hexString(from: hash))
                }

                guard let rawStored else { continue }
                if let restored = MediaCodec.decompressText(rawStored, codec: codec) {
                    result.append(CapturedRepresentation(uti: uti, data: restored))
                }
            }
            return result
        }
    }

    func touchItem(id: Int64, timestamp: Double = Date().timeIntervalSince1970) {
        queue.sync {
            try? updateLastCopiedLocked(id: id, timestamp: timestamp)
        }
    }

    func setPinned(_ pinned: Bool, for itemID: Int64) {
        queue.sync {
            guard let db else { return }
            let sql = "UPDATE items SET pinned = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, pinned ? 1 : 0)
            sqlite3_bind_int64(stmt, 2, itemID)
            sqlite3_step(stmt)
        }
    }

    func deleteItem(id: Int64) throws {
        try queue.sync {
            let deadHexes = try withTransaction { () -> [String] in
                let hashes = try hashesForItemLocked(id: id)
                try deleteItemRowLocked(id: id)
                var toDeleteFromDisk: [String] = []
                for hash in hashes {
                    if let deadHex = try decrementAndPruneBlobLocked(hash: hash) {
                        toDeleteFromDisk.append(deadHex)
                    }
                }
                return toDeleteFromDisk
            }
            for hex in deadHexes {
                cas.delete(hex: hex)
            }
            try? execute("PRAGMA incremental_vacuum(64);")
        }
    }

    func clearAll(keepPinned: Bool) throws {
        try queue.sync {
            let deadHexes = try withTransaction { () -> [String] in
                if keepPinned {
                    let sql = "SELECT id FROM items WHERE pinned = 0;"
                    var stmt: OpaquePointer?
                    guard let db, sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                        return []
                    }
                    var ids: [Int64] = []
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        ids.append(sqlite3_column_int64(stmt, 0))
                    }
                    sqlite3_finalize(stmt)

                    var toDelete: [String] = []
                    for id in ids {
                        let hashes = try hashesForItemLocked(id: id)
                        try deleteItemRowLocked(id: id)
                        for hash in hashes {
                            if let deadHex = try decrementAndPruneBlobLocked(hash: hash) {
                                toDelete.append(deadHex)
                            }
                        }
                    }
                    return toDelete
                } else {
                    let allHexes = try allCASBlobHexesLocked()
                    try execute("DELETE FROM representations;")
                    try execute("DELETE FROM items;")
                    try execute("DELETE FROM blobs;")
                    return Array(allHexes)
                }
            }
            for hex in deadHexes {
                cas.delete(hex: hex)
            }
            try? execute("PRAGMA incremental_vacuum(0);")
            try? execute("PRAGMA wal_checkpoint(TRUNCATE);")
        }
    }

    /// Cleans interrupted tmp writes, unreferenced CAS files, and zero-refcount DB blobs.
    @discardableResult
    func optimizeAndReclaim() -> (removedTemp: Int, removedOrphanFiles: Int, removedOrphanBlobs: Int) {
        queue.sync {
            let removedTemp = cas.sweepTempFiles()
            var removedBlobs = 0
            var deadHexesFromDB: [String] = []

            if let pruned = try? withTransaction({ () -> [String] in
                try execute("""
                UPDATE blobs SET ref_count = (
                    SELECT COUNT(*) FROM representations r WHERE r.hash = blobs.hash
                );
                """)
                var list: [String] = []
                guard let db else { return list }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT hash, storage_loc FROM blobs WHERE ref_count <= 0;", -1, &stmt, nil) == SQLITE_OK, let stmt {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let loc = sqlite3_column_int(stmt, 1)
                        if loc == 1, let ptr = sqlite3_column_blob(stmt, 0) {
                            let hash = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
                            list.append(MediaCodec.hexString(from: hash))
                        }
                    }
                    sqlite3_finalize(stmt)
                }
                try execute("DELETE FROM blobs WHERE ref_count <= 0;")
                return list
            }) {
                deadHexesFromDB = pruned
                removedBlobs = pruned.count
            }

            for hex in deadHexesFromDB {
                cas.delete(hex: hex)
            }

            let liveCAS = (try? allCASBlobHexesLocked()) ?? []
            let onDisk = cas.existingBlobHexes()
            var removedOrphans = 0
            for hex in onDisk where !liveCAS.contains(hex) {
                cas.delete(hex: hex)
                removedOrphans += 1
            }

            try? execute("PRAGMA incremental_vacuum(0);")
            try? execute("PRAGMA wal_checkpoint(TRUNCATE);")
            return (removedTemp, removedOrphans, removedBlobs)
        }
    }

    func stats() -> StorageStats {
        queue.sync {
            guard let db else {
                return StorageStats(itemCount: 0, blobCount: 0, logicalBytes: 0, storedBytes: 0, sqliteBytes: 0, casBytes: 0)
            }
            var itemCount = 0
            var logicalBytes: Int64 = 0
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COUNT(*), COALESCE(SUM(total_bytes), 0) FROM items;", -1, &stmt, nil) == SQLITE_OK, let stmt {
                if sqlite3_step(stmt) == SQLITE_ROW {
                    itemCount = Int(sqlite3_column_int64(stmt, 0))
                    logicalBytes = sqlite3_column_int64(stmt, 1)
                }
                sqlite3_finalize(stmt)
            }

            var blobCount = 0
            var storedBytes: Int64 = 0
            if sqlite3_prepare_v2(db, "SELECT COUNT(*), COALESCE(SUM(stored_size), 0) FROM blobs;", -1, &stmt, nil) == SQLITE_OK, let stmt {
                if sqlite3_step(stmt) == SQLITE_ROW {
                    blobCount = Int(sqlite3_column_int64(stmt, 0))
                    storedBytes = sqlite3_column_int64(stmt, 1)
                }
                sqlite3_finalize(stmt)
            }

            let fm = FileManager.default
            let sqliteSize = ((try? fm.attributesOfItem(atPath: dbURL.path)[.size] as? NSNumber)?.int64Value ?? 0)
                + ((try? fm.attributesOfItem(atPath: dbURL.path + "-wal")[.size] as? NSNumber)?.int64Value ?? 0)
            let casSize = cas.totalDiskBytes()

            return StorageStats(
                itemCount: itemCount,
                blobCount: blobCount,
                logicalBytes: logicalBytes,
                storedBytes: storedBytes,
                sqliteBytes: sqliteSize,
                casBytes: casSize
            )
        }
    }

    // MARK: - Private SQLite Helpers (must run on `queue`)

    private func decodeItemRow(_ stmt: OpaquePointer) -> ClipItem? {
        guard let previewPtr = sqlite3_column_text(stmt, 5),
              let hashPtr = sqlite3_column_blob(stmt, 9) else { return nil }
        let id = sqlite3_column_int64(stmt, 0)
        let createdAt = sqlite3_column_double(stmt, 1)
        let lastCopiedAt = sqlite3_column_double(stmt, 2)
        let sourceBundle = sqlite3_column_text(stmt, 3).map { String(cString: $0) }
        let kind = ClipKind(rawValue: Int(sqlite3_column_int(stmt, 4))) ?? .text
        let previewText = String(cString: previewPtr)
        let totalBytes = sqlite3_column_int64(stmt, 6)
        let storedBytes = sqlite3_column_int64(stmt, 7)
        let pinned = sqlite3_column_int(stmt, 8) != 0
        let hash = Data(bytes: hashPtr, count: Int(sqlite3_column_bytes(stmt, 9)))

        var thumb: Data?
        if let thumbPtr = sqlite3_column_blob(stmt, 10) {
            thumb = Data(bytes: thumbPtr, count: Int(sqlite3_column_bytes(stmt, 10)))
        }

        return ClipItem(
            id: id,
            createdAt: createdAt,
            lastCopiedAt: lastCopiedAt,
            sourceBundle: sourceBundle,
            kind: kind,
            previewText: previewText,
            totalBytes: totalBytes,
            storedBytes: storedBytes,
            pinned: pinned,
            primaryHash: hash,
            thumbnailData: thumb
        )
    }

    private func findItemByPrimaryHashLocked(_ hash: Data) throws -> ClipItem? {
        guard let db else { return nil }
        let sql = """
        SELECT id, created_at, last_copied_at, source_bundle, primary_kind,
               preview_text, total_bytes, stored_bytes, pinned, primary_hash, thumbnail_data
        FROM items
        WHERE primary_hash = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindBlob(stmt, index: 1, data: hash)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return decodeItemRow(stmt)
    }

    private func updateLastCopiedLocked(id: Int64, timestamp: Double) throws {
        guard let db else { return }
        let sql = "UPDATE items SET last_copied_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, timestamp)
        sqlite3_bind_int64(stmt, 2, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw NSError(domain: "ZeroClip.SQLite", code: Int(sqlite3_errcode(db)))
        }
    }

    private func insertItemLocked(
        createdAt: Double,
        lastCopiedAt: Double,
        sourceBundle: String?,
        kind: ClipKind,
        previewText: String,
        totalBytes: Int64,
        storedBytes: Int64,
        primaryHash: Data,
        thumbnailData: Data?
    ) throws -> Int64 {
        guard let db else { throw NSError(domain: "ZeroClip.SQLite", code: -1) }
        let sql = """
        INSERT INTO items (created_at, last_copied_at, source_bundle, primary_kind,
                           preview_text, total_bytes, stored_bytes, pinned, primary_hash, thumbnail_data)
        VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw NSError(domain: "ZeroClip.SQLite", code: Int(sqlite3_errcode(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_double(stmt, 1, createdAt)
        sqlite3_bind_double(stmt, 2, lastCopiedAt)
        if let bundle = sourceBundle {
            sqlite3_bind_text(stmt, 3, bundle, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        } else {
            sqlite3_bind_null(stmt, 3)
        }
        sqlite3_bind_int(stmt, 4, Int32(kind.rawValue))
        sqlite3_bind_text(stmt, 5, previewText, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        sqlite3_bind_int64(stmt, 6, totalBytes)
        sqlite3_bind_int64(stmt, 7, storedBytes)
        bindBlob(stmt, index: 8, data: primaryHash)
        if let thumb = thumbnailData {
            bindBlob(stmt, index: 9, data: thumb)
        } else {
            sqlite3_bind_null(stmt, 9)
        }

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw NSError(domain: "ZeroClip.SQLite", code: Int(sqlite3_errcode(db)))
        }
        return sqlite3_last_insert_rowid(db)
    }

    private func insertBlobIfNeededLocked(
        hash: Data,
        codec: BlobCodec,
        rawSize: Int64,
        storedSize: Int64,
        isInline: Bool,
        inlineData: Data?
    ) throws {
        guard let db else { return }
        let sql = """
        INSERT OR IGNORE INTO blobs (hash, codec, raw_size, stored_size, storage_loc, inline_data, ref_count)
        VALUES (?, ?, ?, ?, ?, ?, 0);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        bindBlob(stmt, index: 1, data: hash)
        sqlite3_bind_int(stmt, 2, Int32(codec.rawValue))
        sqlite3_bind_int64(stmt, 3, rawSize)
        sqlite3_bind_int64(stmt, 4, storedSize)
        sqlite3_bind_int(stmt, 5, isInline ? 0 : 1)
        if let inlineData {
            bindBlob(stmt, index: 6, data: inlineData)
        } else {
            sqlite3_bind_null(stmt, 6)
        }
        sqlite3_step(stmt)
    }

    private func insertRepresentationLocked(itemID: Int64, uti: String, hash: Data) throws {
        guard let db else { return }
        let sql = "INSERT INTO representations (item_id, uti, hash) VALUES (?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemID)
        sqlite3_bind_text(stmt, 2, uti, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        bindBlob(stmt, index: 3, data: hash)
        sqlite3_step(stmt)
    }

    private func incrementRefCountLocked(hash: Data) throws {
        guard let db else { return }
        let sql = "UPDATE blobs SET ref_count = ref_count + 1 WHERE hash = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        bindBlob(stmt, index: 1, data: hash)
        sqlite3_step(stmt)
    }

    private func hashesForItemLocked(id: Int64) throws -> [Data] {
        guard let db else { return [] }
        let sql = "SELECT hash FROM representations WHERE item_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        var hashes: [Data] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_blob(stmt, 0) {
                hashes.append(Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0))))
            }
        }
        return hashes
    }

    private func deleteItemRowLocked(id: Int64) throws {
        guard let db else { return }
        let sql = "DELETE FROM items WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        sqlite3_step(stmt)
    }

    private func decrementAndPruneBlobLocked(hash: Data) throws -> String? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "UPDATE blobs SET ref_count = ref_count - 1 WHERE hash = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt {
            bindBlob(stmt, index: 1, data: hash)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }

        var shouldDelete = false
        var isCAS = false
        if sqlite3_prepare_v2(db, "SELECT ref_count, storage_loc FROM blobs WHERE hash = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt {
            bindBlob(stmt, index: 1, data: hash)
            if sqlite3_step(stmt) == SQLITE_ROW {
                shouldDelete = sqlite3_column_int64(stmt, 0) <= 0
                isCAS = sqlite3_column_int(stmt, 1) == 1
            }
            sqlite3_finalize(stmt)
        }

        if shouldDelete {
            if sqlite3_prepare_v2(db, "DELETE FROM blobs WHERE hash = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt {
                bindBlob(stmt, index: 1, data: hash)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            return isCAS ? MediaCodec.hexString(from: hash) : nil
        }
        return nil
    }

    private func allCASBlobHexesLocked() throws -> Set<String> {
        guard let db else { return [] }
        var result = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT hash FROM blobs WHERE storage_loc = 1;", -1, &stmt, nil) == SQLITE_OK, let stmt {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let hash = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
                    result.insert(MediaCodec.hexString(from: hash))
                }
            }
            sqlite3_finalize(stmt)
        }
        return result
    }

    private func bindBlob(_ stmt: OpaquePointer, index: Int32, data: Data) {
        _ = data.withUnsafeBytes { raw in
            if let base = raw.baseAddress, !data.isEmpty {
                sqlite3_bind_blob(stmt, index, base, Int32(data.count), SQLITE_TRANSIENT_DESTRUCTOR)
            } else {
                sqlite3_bind_blob(stmt, index, nil, 0, SQLITE_TRANSIENT_DESTRUCTOR)
            }
        }
    }
}
