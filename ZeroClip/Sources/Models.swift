import Foundation

enum ClipKind: Int, Codable {
    case text = 0
    case image = 1
    case file = 2
    case url = 3
    case richText = 4
}

enum BlobCodec: Int, Codable {
    case raw = 0
    case lzfse = 1
    case png = 2
    case heic = 3
}

struct ClipItem: Equatable {
    let id: Int64
    let createdAt: Double
    var lastCopiedAt: Double
    let sourceBundle: String?
    let kind: ClipKind
    let previewText: String
    let totalBytes: Int64
    let storedBytes: Int64
    var pinned: Bool
    let primaryHash: Data
    let thumbnailData: Data?
}

struct CapturedRepresentation {
    let uti: String
    let data: Data
}

struct CapturedPayload {
    let kind: ClipKind
    let previewText: String
    let sourceBundle: String?
    let representations: [CapturedRepresentation]
    let thumbnailData: Data?
}

struct StorageStats: Equatable {
    let itemCount: Int
    let blobCount: Int
    let logicalBytes: Int64
    let storedBytes: Int64
    let sqliteBytes: Int64
    let casBytes: Int64

    var diskBytes: Int64 { sqliteBytes + casBytes }
}

struct HotKeyConfig: Equatable, Codable {
    let keyCode: UInt32
    let modifiers: UInt32

    // Default: Cmd + Shift + C (ANSI C = 8, cmdKey = 256, shiftKey = 512)
    static let defaultConfig = HotKeyConfig(keyCode: 8, modifiers: 256 | 512)

    static let presets: [(title: String, config: HotKeyConfig)] = [
        ("⌘⇧C", HotKeyConfig(keyCode: 8, modifiers: 256 | 512)),
        ("⌘⇧V", HotKeyConfig(keyCode: 9, modifiers: 256 | 512)),
        ("⌃⌥V", HotKeyConfig(keyCode: 9, modifiers: 4096 | 2048)),
        ("⌃⌥C", HotKeyConfig(keyCode: 8, modifiers: 4096 | 2048)),
        ("⌥⇧V", HotKeyConfig(keyCode: 9, modifiers: 2048 | 512))
    ]

    var displayString: String {
        if let preset = Self.presets.first(where: { $0.config == self }) {
            return preset.title
        }
        return "⌘⇧C"
    }
}

enum ByteFormatter {
    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(0, bytes))
    }
}
