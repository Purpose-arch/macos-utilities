import Foundation
import ServiceManagement

final class SettingsStore {
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let autoPaste = "autoPaste"
        static let preferHEIC = "preferHEIC"
        static let hotKeyKeyCode = "hotKeyKeyCode"
        static let hotKeyModifiers = "hotKeyModifiers"
        static let excludedBundles = "excludedBundles"
    }

    /// Off by default: clicking an entry copies it straight to the clipboard so the user pastes wherever they want.
    var autoPaste: Bool {
        get { defaults.bool(forKey: Keys.autoPaste) }
        set { defaults.set(newValue, forKey: Keys.autoPaste) }
    }

    /// False by default: strictly lossless PNG optimization for uncompressed TIFF screenshots.
    var preferHEIC: Bool {
        get { defaults.bool(forKey: Keys.preferHEIC) }
        set { defaults.set(newValue, forKey: Keys.preferHEIC) }
    }

    var hotKeyConfig: HotKeyConfig {
        get {
            if defaults.object(forKey: Keys.hotKeyKeyCode) == nil {
                return .defaultConfig
            }
            let code = UInt32(defaults.integer(forKey: Keys.hotKeyKeyCode))
            let mods = UInt32(defaults.integer(forKey: Keys.hotKeyModifiers))
            return HotKeyConfig(keyCode: code, modifiers: mods)
        }
        set {
            defaults.set(Int(newValue.keyCode), forKey: Keys.hotKeyKeyCode)
            defaults.set(Int(newValue.modifiers), forKey: Keys.hotKeyModifiers)
        }
    }

    var excludedBundles: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.excludedBundles) ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: Keys.excludedBundles) }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("ZeroClip SMAppService error: %@", error.localizedDescription)
            }
        }
    }
}

enum L10n {
    private static func tr(_ key: String, _ fallback: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: .main, value: fallback, comment: "")
    }

    static var searchPlaceholder: String { tr("search.placeholder", "Search…") }
    static var emptyTitle: String { tr("empty.title", "Nothing copied yet") }
    static var emptySearch: String { tr("empty.search", "No matches") }
    static var imagePlaceholder: String { tr("item.image", "Image") }
    static var footerClear: String { tr("footer.clear", "Clear") }
    static var footerQuit: String { tr("footer.quit", "Quit") }
    static var menuOpen: String { tr("menu.open", "Show History") }
    static var menuImport: String { tr("menu.import", "Import History…") }
    static var menuOptimize: String { tr("menu.optimize", "Optimize Storage") }
    static var menuAutoPaste: String { tr("menu.autopaste", "Auto-Paste Immediately") }
    static var menuPreferHEIC: String { tr("menu.heic", "Compress Images as HEIC (lossy)") }
    static var menuHotkey: String { tr("menu.hotkey", "Global Hotkey") }
    static var menuLaunchAtLogin: String { tr("menu.launch", "Launch at Login") }
    static var menuClearUnpinned: String { tr("menu.clear_unpinned", "Clear Unpinned") }
    static var menuClearAll: String { tr("menu.clear_all", "Clear All History") }
    static var menuQuit: String { tr("menu.quit", "Quit ZeroClip") }
    static var statusItems: String { tr("status.items", "items") }
    static var optimizedTitle: String { tr("optimize.title", "Storage Optimized") }

    static var importWindowTitle: String { tr("import.window.title", "Import History") }
    static var importSectionDetected: String { tr("import.section.detected", "Found on This Mac") }
    static var importSectionFile: String { tr("import.section.file", "Import from File") }
    static var importDropHint: String { tr("import.drop.hint", "Drop a file here or click to browse") }
    static var importDropFormats: String { tr("import.drop.formats", "SQLite, Alfred, plist, JSON, CSV, or plain text") }
    static var importActionImport: String { tr("import.action.import", "Import") }
    static var importActionChoose: String { tr("import.action.choose", "Choose File…") }
    static var importActionCancel: String { tr("import.action.cancel", "Cancel") }
    static var importActionDone: String { tr("import.action.done", "Done") }
    static var importStatusScanning: String { tr("import.status.scanning", "Scanning installed apps…") }
    static var importStatusNone: String { tr("import.status.none", "No supported clipboard apps found on this Mac.") }
    static var importStatusImportingFormat: String { tr("import.status.importing", "Importing %@… (%d of %d)") }
    static var importStatusCancelledFormat: String { tr("import.status.cancelled", "Import cancelled. Added: %d · Skipped: %d") }
    static var importPanelTitle: String { tr("import.panel.title", "Import Clipboard History") }
    static var importPanelMessage: String { tr("import.panel.message", "Supported formats: SQLite (.sqlite, .store, .db, .alfdb), plist, JSON, CSV, and plain text.") }
    static var importDoneTitle: String { tr("import.done.title", "Import Complete") }
    static var importDoneBodyFormat: String { tr("import.done.body", "Source: %@\nAdded: %d · Skipped: %d") }
    static var importDoneErrorsFormat: String { tr("import.done.errors", " · Errors: %d") }
    static var importErrorTitle: String { tr("import.error.title", "Import Failed") }
    static var importOK: String { tr("import.ok", "OK") }
    static var importPermissionTitleFormat: String { tr("import.permission.title", "macOS Blocked Access to %@") }
    static var importPermissionBodyFormat: String { tr("import.permission.body", "macOS protects data stored inside %@’s app container. Grant Full Disk Access to ZeroClip in System Settings to import in one click, or select %@ manually.") }
    static var importPermissionFDA: String { tr("import.permission.fda", "Open Full Disk Access…") }
    static var importPermissionChoose: String { tr("import.permission.choose", "Choose File Manually…") }
    static var importPermissionPanelMessageFormat: String { tr("import.permission.panel_message", "Select %@ (or its folder) to import history from %@.") }
}
