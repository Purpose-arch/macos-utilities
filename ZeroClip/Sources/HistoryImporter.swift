import AppKit
import Foundation
import SQLite3
import UniformTypeIdentifiers

struct ImportResult {
    let sourceName: String
    let importedCount: Int
    let skippedCount: Int
    let failedCount: Int
    let wasCancelled: Bool
}

struct DetectedImportSource {
    let id: String
    let displayName: String
    let url: URL
    let itemCount: Int?
    let icon: NSImage
    let adapterKind: ImportAdapterKind
    let requiresAccessPrompt: Bool
}

enum ImportAdapterKind {
    case maccySQLite
    case alfredSQLite
    case genericSQLite
    case plist
    case json
    case csv
    case plainText
}

/// Unified, app-agnostic clipboard history importer.
/// Supports WAL-safe read-only snapshots of SQLite databases (Maccy, Alfred, CopyClip/CoreData),
/// plist stores (Flycut, Jumpcut), and generic JSON/CSV/TXT exports.
enum HistoryImporter {
    private static let coreDataEpochOffset: TimeInterval = 978_307_200.0

    static let supportedExtensions: [String] = [
        "sqlite", "sqlite3", "store", "storedata", "db", "alfdb",
        "plist", "json", "csv", "txt", "md"
    ]

    // MARK: - Auto-Discovery of Local Clipboard Apps (Neutral & Read-Only)

    static func discoverLocalSources() -> [DetectedImportSource] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var found: [DetectedImportSource] = []

        // 1. Alfred clipboard.alfdb
        let alfredURL = home.appendingPathComponent("Library/Application Support/Alfred/Databases/clipboard.alfdb")
        let alfredInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.runningwithcrayons.Alfred") != nil
        if fm.fileExists(atPath: alfredURL.path) || alfredInstalled {
            let count = fm.fileExists(atPath: alfredURL.path) ? quickCountAlfred(at: alfredURL) : nil
            if count != 0 {
                found.append(DetectedImportSource(
                    id: "alfred",
                    displayName: "Alfred",
                    url: alfredURL,
                    itemCount: count,
                    icon: appIcon(bundleID: "com.runningwithcrayons.Alfred", fallbackSymbol: "magnifyingglass.circle"),
                    adapterKind: .alfredSQLite,
                    requiresAccessPrompt: (count == nil)
                ))
            }
        }

        // 2. CopyClip / CopyClip 2
        let copyClipCandidates: [(String, String, String, String)] = [
            ("copyclip", "CopyClip", "com.fiplab.clipboard", "Library/Containers/com.fiplab.clipboard/Data/Library/Application Support"),
            ("copyclip2", "CopyClip 2", "com.fiplab.copyclip2", "Library/Containers/com.fiplab.copyclip2/Data/Library/Application Support")
        ]
        for (id, name, bundleID, relDir) in copyClipCandidates {
            let dirURL = home.appendingPathComponent(relDir)
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
            let dbURL = findFirstSQLiteFile(in: dirURL)
            if let dbURL {
                let count = quickCountGenericSQLite(at: dbURL)
                if count != 0 {
                    found.append(DetectedImportSource(
                        id: id,
                        displayName: name,
                        url: dbURL,
                        itemCount: count,
                        icon: appIcon(bundleID: bundleID, fallbackSymbol: "doc.on.clipboard"),
                        adapterKind: .genericSQLite,
                        requiresAccessPrompt: (count == nil)
                    ))
                }
            } else if installed {
                found.append(DetectedImportSource(
                    id: id,
                    displayName: name,
                    url: dirURL,
                    itemCount: nil,
                    icon: appIcon(bundleID: bundleID, fallbackSymbol: "doc.on.clipboard"),
                    adapterKind: .genericSQLite,
                    requiresAccessPrompt: true
                ))
            }
        }

        // 3. Flycut plist
        let flycutURL = home.appendingPathComponent("Library/Preferences/com.generalarcade.flycut.plist")
        let flycutInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.generalarcade.flycut") != nil
        if fm.fileExists(atPath: flycutURL.path) || flycutInstalled {
            let count = fm.fileExists(atPath: flycutURL.path) ? quickCountPlist(at: flycutURL) : nil
            if count != 0 {
                found.append(DetectedImportSource(
                    id: "flycut",
                    displayName: "Flycut",
                    url: flycutURL,
                    itemCount: count,
                    icon: appIcon(bundleID: "com.generalarcade.flycut", fallbackSymbol: "scissors"),
                    adapterKind: .plist,
                    requiresAccessPrompt: (count == nil)
                ))
            }
        }

        // 4. Jumpcut plist
        let jumpcutURL = home.appendingPathComponent("Library/Preferences/net.sf.Jumpcut.plist")
        let jumpcutInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.sf.Jumpcut") != nil
        if fm.fileExists(atPath: jumpcutURL.path) || jumpcutInstalled {
            let count = fm.fileExists(atPath: jumpcutURL.path) ? quickCountPlist(at: jumpcutURL) : nil
            if count != 0 {
                found.append(DetectedImportSource(
                    id: "jumpcut",
                    displayName: "Jumpcut",
                    url: jumpcutURL,
                    itemCount: count,
                    icon: appIcon(bundleID: "net.sf.Jumpcut", fallbackSymbol: "doc.on.doc"),
                    adapterKind: .plist,
                    requiresAccessPrompt: (count == nil)
                ))
            }
        }

        // 5. Maccy Storage.sqlite (sandboxed App Store container OR unsandboxed Application Support)
        let maccyCandidates: [URL] = [
            home.appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy/Storage.sqlite"),
            home.appendingPathComponent("Library/Application Support/Maccy/Storage.sqlite")
        ]
        let maccyInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.p0deje.Maccy") != nil
        let existingMaccyURL = maccyCandidates.first(where: { fm.fileExists(atPath: $0.path) })
        if let maccyURL = existingMaccyURL {
            let count = quickCountMaccy(at: maccyURL)
            if count != 0 {
                found.append(DetectedImportSource(
                    id: "maccy",
                    displayName: "Maccy",
                    url: maccyURL,
                    itemCount: count,
                    icon: appIcon(bundleID: "org.p0deje.Maccy", fallbackSymbol: "list.clipboard"),
                    adapterKind: .maccySQLite,
                    requiresAccessPrompt: (count == nil)
                ))
            }
        } else if maccyInstalled {
            found.append(DetectedImportSource(
                id: "maccy",
                displayName: "Maccy",
                url: maccyCandidates[0],
                itemCount: nil,
                icon: appIcon(bundleID: "org.p0deje.Maccy", fallbackSymbol: "list.clipboard"),
                adapterKind: .maccySQLite,
                requiresAccessPrompt: true
            ))
        }

        return found.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    // MARK: - Unified Entry Points

    static func importSource(
        _ source: DetectedImportSource,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool = { false },
        onProgress: ((Int, Int) -> Void)? = nil
    ) throws -> ImportResult {
        switch source.adapterKind {
        case .maccySQLite:
            return try importMaccySQLite(at: source.url, sourceName: source.displayName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case .alfredSQLite:
            return try importAlfredSQLite(at: source.url, sourceName: source.displayName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case .genericSQLite:
            return try importGenericSQLite(at: source.url, sourceName: source.displayName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case .plist:
            return try importPlist(at: source.url, sourceName: source.displayName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case .json:
            return try importJSON(at: source.url, sourceName: source.displayName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case .csv:
            return try importCSV(at: source.url, sourceName: source.displayName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case .plainText:
            return try importPlainText(at: source.url, sourceName: source.displayName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        }
    }

    static func importFromURL(
        _ url: URL,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool = { false },
        onProgress: ((Int, Int) -> Void)? = nil
    ) throws -> ImportResult {
        var resolvedURL = url
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            if let dbURL = findFirstSQLiteFile(in: url) {
                resolvedURL = dbURL
            } else {
                throw NSError(
                    domain: "ZeroClip.Import",
                    code: 9,
                    userInfo: [NSLocalizedDescriptionKey: "No supported database file found in \(url.lastPathComponent)."]
                )
            }
        }
        let ext = resolvedURL.pathExtension.lowercased()
        let sourceName = resolvedURL.lastPathComponent
        switch ext {
        case "sqlite", "sqlite3", "store", "storedata", "db", "alfdb":
            return try importAutoDetectedSQLite(at: resolvedURL, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case "plist":
            return try importPlist(at: resolvedURL, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case "json":
            return try importJSON(at: resolvedURL, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        case "csv":
            return try importCSV(at: resolvedURL, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        default:
            return try importPlainText(at: resolvedURL, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let err = current {
            if err.domain == NSCocoaErrorDomain && (err.code == NSFileReadNoPermissionError || err.code == NSFileReadUnknownError) {
                if let underlying = err.userInfo[NSUnderlyingErrorKey] as? NSError,
                   underlying.domain == NSPOSIXErrorDomain,
                   underlying.code == Int(EPERM) || underlying.code == Int(EACCES) {
                    return true
                }
                if err.code == NSFileReadNoPermissionError {
                    return true
                }
            }
            if err.domain == NSPOSIXErrorDomain && (err.code == Int(EPERM) || err.code == Int(EACCES)) {
                return true
            }
            if err.domain == "ZeroClip.Import" && err.code == Int(SQLITE_CANTOPEN) {
                return true
            }
            current = err.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    // MARK: - WAL-Safe Read-Only SQLite Snapshot

    private static func withWALSafeSnapshot<T>(of url: URL, body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("zeroclip-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let copiedDB = tempDir.appendingPathComponent(url.lastPathComponent)
        try fm.copyItem(at: url, to: copiedDB)

        // Always copy WAL/SHM sidecar files together so recent uncheckpointed items are preserved.
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: sidecar.path) {
                let dest = URL(fileURLWithPath: copiedDB.path + suffix)
                try? fm.copyItem(at: sidecar, to: dest)
            }
        }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(copiedDB.path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open SQLite database"
            if let db { sqlite3_close(db) }
            throw NSError(domain: "ZeroClip.Import", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
        defer { sqlite3_close(db) }
        return try body(db)
    }

    private static func importAutoDetectedSQLite(
        at url: URL,
        sourceName: String,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool,
        onProgress: ((Int, Int) -> Void)?
    ) throws -> ImportResult {
        let tables = try withWALSafeSnapshot(of: url) { listTables(db: $0) }
        if tables.contains("ZHISTORYITEM") {
            return try importMaccySQLite(at: url, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        }
        if tables.contains("CLIPBOARD") {
            return try importAlfredSQLite(at: url, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
        }
        return try importGenericSQLite(at: url, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
    }

    // MARK: - Maccy / SwiftData Adapter

    static func importMaccySQLite(
        at url: URL,
        sourceName: String = "Maccy",
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool = { false },
        onProgress: ((Int, Int) -> Void)? = nil
    ) throws -> ImportResult {
        try withWALSafeSnapshot(of: url) { db in
            let itemCols = tableColumns(db: db, table: "ZHISTORYITEM")
            guard !itemCols.isEmpty else {
                throw NSError(domain: "ZeroClip.Import", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported SQLite schema."])
            }

            let total = queryInt(db: db, sql: "SELECT COUNT(*) FROM ZHISTORYITEM;") ?? 0
            let contentCols = tableColumns(db: db, table: "ZHISTORYITEMCONTENT")
            let hasApp = itemCols.contains("ZAPPLICATION")
            let hasPin = itemCols.contains("ZPIN")
            let hasLastCopied = itemCols.contains("ZLASTCOPIEDAT")
            let hasFirstCopied = itemCols.contains("ZFIRSTCOPIEDAT")
            let hasTitle = itemCols.contains("ZTITLE")

            let selectCols = [
                "Z_PK",
                hasLastCopied ? "ZLASTCOPIEDAT" : (hasFirstCopied ? "ZFIRSTCOPIEDAT" : "NULL"),
                hasApp ? "ZAPPLICATION" : "NULL",
                hasPin ? "ZPIN" : "NULL",
                hasTitle ? "ZTITLE" : "NULL"
            ].joined(separator: ", ")

            let itemsSQL = "SELECT \(selectCols) FROM ZHISTORYITEM ORDER BY \(hasLastCopied ? "ZLASTCOPIEDAT ASC" : "Z_PK ASC");"
            var itemsStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, itemsSQL, -1, &itemsStmt, nil) == SQLITE_OK, let itemsStmt else {
                throw NSError(domain: "ZeroClip.Import", code: 3, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            defer { sqlite3_finalize(itemsStmt) }

            var contentsByItemID: [Int64: [CapturedRepresentation]] = [:]
            if contentCols.contains("ZITEM") && contentCols.contains("ZTYPE") && contentCols.contains("ZVALUE") {
                var cStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT ZITEM, ZTYPE, ZVALUE FROM ZHISTORYITEMCONTENT WHERE ZVALUE IS NOT NULL;", -1, &cStmt, nil) == SQLITE_OK, let cStmt {
                    defer { sqlite3_finalize(cStmt) }
                    while sqlite3_step(cStmt) == SQLITE_ROW {
                        let itemPK = sqlite3_column_int64(cStmt, 0)
                        guard let typePtr = sqlite3_column_text(cStmt, 1) else { continue }
                        let uti = String(cString: typePtr)
                        if shouldSkipImportedUTI(uti) { continue }
                        guard let blobPtr = sqlite3_column_blob(cStmt, 2) else { continue }
                        let byteCount = Int(sqlite3_column_bytes(cStmt, 2))
                        guard byteCount > 0 else { continue }
                        contentsByItemID[itemPK, default: []].append(
                            CapturedRepresentation(uti: uti, data: Data(bytes: blobPtr, count: byteCount))
                        )
                    }
                }
            }

            var imported = 0
            var skipped = 0
            var failed = 0
            var processed = 0
            var cancelled = false

            while sqlite3_step(itemsStmt) == SQLITE_ROW {
                if isCancelled() { cancelled = true; break }
                processed += 1
                let pk = sqlite3_column_int64(itemsStmt, 0)
                let rawDate = sqlite3_column_type(itemsStmt, 1) == SQLITE_NULL ? nil : sqlite3_column_double(itemsStmt, 1)
                let unixTime = normalizeTimestamp(rawDate, defaultValue: Date().timeIntervalSince1970)
                let appBundle = sqlite3_column_text(itemsStmt, 2).map { String(cString: $0) }
                let pinString = sqlite3_column_text(itemsStmt, 3).map { String(cString: $0) }
                let isPinned = (pinString?.isEmpty == false)
                let title = sqlite3_column_text(itemsStmt, 4).map { String(cString: $0) } ?? ""

                var reps = contentsByItemID[pk] ?? []
                if reps.isEmpty && !title.isEmpty {
                    reps = [CapturedRepresentation(uti: UTType.utf8PlainText.identifier, data: Data(title.utf8))]
                }
                guard !reps.isEmpty else {
                    skipped += 1
                    onProgress?(processed, total)
                    continue
                }

                let payload = buildPayload(representations: reps, fallbackTitle: title, sourceBundle: appBundle)
                do {
                    if let (saved, wasBumped) = try storage.upsert(payload: payload, preferHEIC: preferHEIC, timestamp: unixTime) {
                        if isPinned { storage.setPinned(true, for: saved.id) }
                        if wasBumped { skipped += 1 } else { imported += 1 }
                    } else {
                        skipped += 1
                    }
                } catch {
                    failed += 1
                }
                onProgress?(processed, total)
            }

            return ImportResult(sourceName: sourceName, importedCount: imported, skippedCount: skipped, failedCount: failed, wasCancelled: cancelled)
        }
    }

    // MARK: - Alfred clipboard.alfdb Adapter

    static func importAlfredSQLite(
        at url: URL,
        sourceName: String = "Alfred",
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool = { false },
        onProgress: ((Int, Int) -> Void)? = nil
    ) throws -> ImportResult {
        try withWALSafeSnapshot(of: url) { db in
            let cols = tableColumns(db: db, table: "clipboard")
            guard cols.contains("ITEM") else {
                throw NSError(domain: "ZeroClip.Import", code: 4, userInfo: [NSLocalizedDescriptionKey: "Unsupported Alfred database schema."])
            }
            let total = queryInt(db: db, sql: "SELECT COUNT(*) FROM clipboard;") ?? 0
            let hasTS = cols.contains("TS")
            let hasApp = cols.contains("APP")
            let hasDataType = cols.contains("DATATYPE")

            let selectCols = [
                "item",
                hasTS ? "ts" : "NULL",
                hasApp ? "app" : "NULL",
                hasDataType ? "dataType" : "0"
            ].joined(separator: ", ")

            let sql = "SELECT \(selectCols) FROM clipboard ORDER BY \(hasTS ? "ts ASC" : "rowid ASC");"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "ZeroClip.Import", code: 5, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            defer { sqlite3_finalize(stmt) }

            var imported = 0
            var skipped = 0
            var failed = 0
            var processed = 0
            var cancelled = false

            while sqlite3_step(stmt) == SQLITE_ROW {
                if isCancelled() { cancelled = true; break }
                processed += 1
                let dataType = sqlite3_column_int(stmt, 3)
                // Alfred stores dataType 0 for text, 1 for image filename, 2 for file list.
                guard dataType == 0, let ptr = sqlite3_column_text(stmt, 0) else {
                    skipped += 1
                    onProgress?(processed, total)
                    continue
                }
                let text = String(cString: ptr)
                guard !text.isEmpty else {
                    skipped += 1
                    onProgress?(processed, total)
                    continue
                }
                let rawDate = sqlite3_column_type(stmt, 1) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 1)
                let unixTime = normalizeTimestamp(rawDate, defaultValue: Date().timeIntervalSince1970)
                let app = sqlite3_column_text(stmt, 2).map { String(cString: $0) }

                let rep = CapturedRepresentation(uti: UTType.utf8PlainText.identifier, data: Data(text.utf8))
                let payload = buildPayload(representations: [rep], fallbackTitle: text, sourceBundle: app)
                do {
                    if let (_, wasBumped) = try storage.upsert(payload: payload, preferHEIC: preferHEIC, timestamp: unixTime) {
                        if wasBumped { skipped += 1 } else { imported += 1 }
                    } else {
                        skipped += 1
                    }
                } catch {
                    failed += 1
                }
                onProgress?(processed, total)
            }

            return ImportResult(sourceName: sourceName, importedCount: imported, skippedCount: skipped, failedCount: failed, wasCancelled: cancelled)
        }
    }

    // MARK: - Generic SQLite Adapter (CopyClip / CoreData / Custom)

    private static func findGenericTextColumn(db: OpaquePointer) -> (table: String, textCol: String, tsCol: String?)? {
        let preferredTables = ["ZCLIP", "ZCLIPITEM", "ZHISTORY", "ITEMS", "CLIPS", "HISTORY", "CLIPBOARD"]
        let allTables = listTables(db: db)
        let candidateTables = preferredTables.filter { allTables.contains($0) } + allTables.sorted().filter { !preferredTables.contains($0) && !$0.hasPrefix("SQLITE_") && !$0.hasPrefix("Z_") }

        let preferredTextCols = ["ZCONTENTS", "ZCONTENT", "ZTEXT", "ZVALUE", "ZSTRING", "ZTITLE", "CONTENT", "TEXT", "ITEM", "VALUE", "BODY", "STRING"]
        let preferredTSCols = ["ZLASTCOPIEDAT", "ZTIMESTAMP", "ZDATE", "ZCREATEDAT", "TIMESTAMP", "CREATED_AT", "LAST_COPIED_AT", "DATE", "TS"]

        for table in candidateTables {
            let cols = tableColumns(db: db, table: table)
            if let textCol = preferredTextCols.first(where: { cols.contains($0) }) {
                let tsCol = preferredTSCols.first(where: { cols.contains($0) })
                return (table, textCol, tsCol)
            }
        }
        return nil
    }

    private static func importGenericSQLite(
        at url: URL,
        sourceName: String,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool,
        onProgress: ((Int, Int) -> Void)?
    ) throws -> ImportResult {
        try withWALSafeSnapshot(of: url) { db in
            guard let target = findGenericTextColumn(db: db) else {
                throw NSError(domain: "ZeroClip.Import", code: 6, userInfo: [NSLocalizedDescriptionKey: "No readable clipboard text table found."])
            }
            let total = queryInt(db: db, sql: "SELECT COUNT(*) FROM \"\(target.table)\";") ?? 0
            let tsExpr = target.tsCol.map { "\"\($0)\"" } ?? "NULL"
            let sql = "SELECT \"\(target.textCol)\", \(tsExpr) FROM \"\(target.table)\" WHERE \"\(target.textCol)\" IS NOT NULL;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "ZeroClip.Import", code: 7, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            defer { sqlite3_finalize(stmt) }

            var imported = 0
            var skipped = 0
            var failed = 0
            var processed = 0
            var cancelled = false
            let baseTime = Date().timeIntervalSince1970 - Double(max(total, 1))

            while sqlite3_step(stmt) == SQLITE_ROW {
                if isCancelled() { cancelled = true; break }
                processed += 1
                guard let ptr = sqlite3_column_text(stmt, 0) else {
                    skipped += 1
                    onProgress?(processed, total)
                    continue
                }
                let text = String(cString: ptr)
                guard !text.isEmpty else {
                    skipped += 1
                    onProgress?(processed, total)
                    continue
                }
                let rawDate = sqlite3_column_type(stmt, 1) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 1)
                let unixTime = normalizeTimestamp(rawDate, defaultValue: baseTime + Double(processed))
                let rep = CapturedRepresentation(uti: UTType.utf8PlainText.identifier, data: Data(text.utf8))
                let payload = buildPayload(representations: [rep], fallbackTitle: text, sourceBundle: nil)
                do {
                    if let (_, wasBumped) = try storage.upsert(payload: payload, preferHEIC: preferHEIC, timestamp: unixTime) {
                        if wasBumped { skipped += 1 } else { imported += 1 }
                    } else {
                        skipped += 1
                    }
                } catch {
                    failed += 1
                }
                onProgress?(processed, total)
            }

            return ImportResult(sourceName: sourceName, importedCount: imported, skippedCount: skipped, failedCount: failed, wasCancelled: cancelled)
        }
    }

    // MARK: - Plist Adapter (Flycut / Jumpcut / Generic)

    static func importPlist(
        at url: URL,
        sourceName: String,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool = { false },
        onProgress: ((Int, Int) -> Void)? = nil
    ) throws -> ImportResult {
        let texts = try extractStringsFromPlist(at: url)
        return importTextEntries(texts.map { ($0, false, nil, nil) }, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
    }

    private static func extractStringsFromPlist(at url: URL) throws -> [String] {
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.xml
        let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)

        var rawArray: [Any] = []
        if let arr = obj as? [Any] {
            rawArray = arr
        } else if let dict = obj as? [String: Any] {
            if let store = dict["store"] as? [String: Any], let jcList = store["jcList"] as? [Any] {
                rawArray = jcList
            } else if let jcList = dict["jcList"] as? [Any] {
                rawArray = jcList
            } else if let store = dict["store"] as? [Any] {
                rawArray = store
            } else if let clippings = dict["clippings"] as? [Any] {
                rawArray = clippings
            }
        }

        var result: [String] = []
        for entry in rawArray {
            if let str = entry as? String, !str.isEmpty {
                result.append(str)
            } else if let dict = entry as? [String: Any] {
                if let str = (dict["Contents"] ?? dict["contents"] ?? dict["text"] ?? dict["content"] ?? dict["string"] ?? dict["value"]) as? String, !str.isEmpty {
                    result.append(str)
                }
            }
        }
        return result
    }

    // MARK: - JSON / CSV / Plain Text Adapters

    private static func importJSON(
        at url: URL,
        sourceName: String,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool,
        onProgress: ((Int, Int) -> Void)?
    ) throws -> ImportResult {
        let data = try Data(contentsOf: url)
        let rawObj = try JSONSerialization.jsonObject(with: data, options: [])

        let array: [Any]
        if let arr = rawObj as? [Any] {
            array = arr
        } else if let dict = rawObj as? [String: Any],
                  let nested = (dict["items"] ?? dict["history"] ?? dict["clips"] ?? dict["entries"]) as? [Any] {
            array = nested
        } else {
            throw NSError(domain: "ZeroClip.Import", code: 8, userInfo: [NSLocalizedDescriptionKey: "Unsupported JSON structure."])
        }

        var entries: [(String, Bool, Double?, String?)] = []
        for element in array {
            if let str = element as? String, !str.isEmpty {
                entries.append((str, false, nil, nil))
            } else if let dict = element as? [String: Any],
                      let text = (dict["text"] ?? dict["content"] ?? dict["value"] ?? dict["string"] ?? dict["title"]) as? String,
                      !text.isEmpty {
                let pinned = (dict["pinned"] as? Bool) ?? false
                let source = (dict["source"] as? String) ?? (dict["application"] as? String)
                let rawTS = (dict["timestamp"] as? Double) ?? (dict["lastCopiedAt"] as? Double) ?? (dict["createdAt"] as? Double)
                let ts = rawTS.map { $0 > 10_000_000_000 ? $0 / 1000.0 : $0 }
                entries.append((text, pinned, ts, source))
            }
        }

        return importTextEntries(entries, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
    }

    private static func importCSV(
        at url: URL,
        sourceName: String,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool,
        onProgress: ((Int, Int) -> Void)?
    ) throws -> ImportResult {
        let raw = try String(contentsOf: url, encoding: .utf8)
        let lines = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var entries: [(String, Bool, Double?, String?)] = []
        for (idx, line) in lines.enumerated() {
            let lower = line.lowercased()
            if idx == 0 && (lower == "text" || lower == "content" || lower.hasPrefix("text,") || lower.hasPrefix("content,")) {
                continue
            }
            let val = parseFirstCSVField(line)
            if !val.isEmpty { entries.append((val, false, nil, nil)) }
        }
        return importTextEntries(entries, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
    }

    private static func importPlainText(
        at url: URL,
        sourceName: String,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool,
        onProgress: ((Int, Int) -> Void)?
    ) throws -> ImportResult {
        let raw = try String(contentsOf: url, encoding: .utf8)
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return importTextEntries(lines.map { ($0, false, nil, nil) }, sourceName: sourceName, into: storage, preferHEIC: preferHEIC, isCancelled: isCancelled, onProgress: onProgress)
    }

    private static func importTextEntries(
        _ entries: [(text: String, pinned: Bool, timestamp: Double?, source: String?)],
        sourceName: String,
        into storage: StorageEngine,
        preferHEIC: Bool,
        isCancelled: () -> Bool,
        onProgress: ((Int, Int) -> Void)?
    ) -> ImportResult {
        var imported = 0
        var skipped = 0
        var failed = 0
        var cancelled = false
        let total = entries.count
        let baseTime = Date().timeIntervalSince1970 - Double(max(total, 1))

        for (idx, entry) in entries.enumerated() {
            if isCancelled() { cancelled = true; break }
            let rep = CapturedRepresentation(uti: UTType.utf8PlainText.identifier, data: Data(entry.text.utf8))
            let payload = buildPayload(representations: [rep], fallbackTitle: entry.text, sourceBundle: entry.source)
            let ts = entry.timestamp ?? (baseTime + Double(idx))
            do {
                if let (saved, wasBumped) = try storage.upsert(payload: payload, preferHEIC: preferHEIC, timestamp: ts) {
                    if entry.pinned { storage.setPinned(true, for: saved.id) }
                    if wasBumped { skipped += 1 } else { imported += 1 }
                } else {
                    skipped += 1
                }
            } catch {
                failed += 1
            }
            onProgress?(idx + 1, total)
        }

        return ImportResult(sourceName: sourceName, importedCount: imported, skippedCount: skipped, failedCount: failed, wasCancelled: cancelled)
    }

    // MARK: - Quick Read-Only Counters (Zero Side Effects)

    private static func quickCountMaccy(at url: URL) -> Int? {
        try? withWALSafeSnapshot(of: url) { queryInt(db: $0, sql: "SELECT COUNT(*) FROM ZHISTORYITEM;") }
    }

    private static func quickCountAlfred(at url: URL) -> Int? {
        try? withWALSafeSnapshot(of: url) { queryInt(db: $0, sql: "SELECT COUNT(*) FROM clipboard;") }
    }

    private static func quickCountGenericSQLite(at url: URL) -> Int? {
        try? withWALSafeSnapshot(of: url) { db in
            guard let target = findGenericTextColumn(db: db) else { return nil }
            return queryInt(db: db, sql: "SELECT COUNT(*) FROM \"\(target.table)\";")
        }
    }

    private static func quickCountPlist(at url: URL) -> Int? {
        (try? extractStringsFromPlist(at: url))?.count
    }

    // MARK: - Helpers

    private static func findFirstSQLiteFile(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        let exts = Set(["sqlite", "sqlite3", "store", "storedata", "db"])
        for case let fileURL as URL in enumerator {
            if exts.contains(fileURL.pathExtension.lowercased()) {
                return fileURL
            }
        }
        return nil
    }

    private static func appIcon(bundleID: String, fallbackSymbol: String) -> NSImage {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        return NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: nil) ?? NSImage()
    }

    private static func listTables(db: OpaquePointer) -> Set<String> {
        var tables = Set<String>()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table';", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return tables
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(stmt, 0) {
                tables.insert(String(cString: ptr).uppercased())
            }
        }
        return tables
    }

    private static func tableColumns(db: OpaquePointer, table: String) -> Set<String> {
        var cols = Set<String>()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\"\(table)\");", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return cols
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(stmt, 1) {
                cols.insert(String(cString: ptr).uppercased())
            }
        }
        return cols
    }

    private static func queryInt(db: OpaquePointer, sql: String) -> Int? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private static func normalizeTimestamp(_ raw: Double?, defaultValue: Double) -> Double {
        guard let raw, raw > 0 else { return defaultValue }
        if raw > 10_000_000_000 { return raw / 1000.0 } // milliseconds
        if raw < 1_000_000_000 { return raw + coreDataEpochOffset } // Core Data reference date
        return raw
    }

    private static func shouldSkipImportedUTI(_ uti: String) -> Bool {
        if PrivacyFilter.shouldSkipRepresentationType(uti) { return true }
        if uti.contains("Maccy") || uti.contains("fromMaccy") || uti == "org.nspasteboard.TransientType" || uti == "org.nspasteboard.ConcealedType" {
            return true
        }
        return false
    }

    private static func buildPayload(
        representations: [CapturedRepresentation],
        fallbackTitle: String,
        sourceBundle: String?
    ) -> CapturedPayload {
        var kind: ClipKind = .text
        var previewText = ""
        var thumb: Data?

        if let imgRep = representations.first(where: { MediaCodec.isImageUTI($0.uti) }) {
            kind = .image
            thumb = MediaCodec.makeThumbnail(from: imgRep.data, maxPixelSize: 128)
        }

        if let textRep = representations.first(where: { $0.uti == UTType.utf8PlainText.identifier || $0.uti == UTType.plainText.identifier }),
           let str = String(data: textRep.data, encoding: .utf8) {
            let clean = MediaCodec.makePreviewText(from: str)
            if !clean.isEmpty {
                previewText = clean
                if kind != .image,
                   let url = URL(string: clean),
                   let scheme = url.scheme,
                   (scheme == "http" || scheme == "https") {
                    kind = .url
                }
            }
        }

        if previewText.isEmpty && !fallbackTitle.isEmpty {
            previewText = MediaCodec.makePreviewText(from: fallbackTitle)
        }
        if kind == .image && previewText.isEmpty {
            previewText = L10n.imagePlaceholder
        }
        if previewText.isEmpty {
            previewText = representations.first?.uti ?? "Clipboard item"
        }

        return CapturedPayload(
            kind: kind,
            previewText: previewText,
            sourceBundle: sourceBundle,
            representations: representations,
            thumbnailData: thumb
        )
    }

    private static func parseFirstCSVField(_ line: String) -> String {
        if line.hasPrefix("\"") {
            var result = ""
            var i = line.index(after: line.startIndex)
            while i < line.endIndex {
                let ch = line[i]
                if ch == "\"" {
                    let next = line.index(after: i)
                    if next < line.endIndex && line[next] == "\"" {
                        result.append("\"")
                        i = line.index(after: next)
                        continue
                    }
                    break
                }
                result.append(ch)
                i = line.index(after: i)
            }
            return result
        }
        return line.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? line
    }
}
