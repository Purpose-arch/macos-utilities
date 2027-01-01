import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let settings = SettingsStore()
    private let monitor = ClipboardMonitor()
    private let captureQueue = DispatchQueue(label: "com.local.engram.capture", qos: .userInitiated)
    private let hotKeyManager = HotKeyManager()
    private var panelController: PanelController!
    private var importWindowController: ImportWindowController?
    private var storage: StorageEngine!
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            NSApp.terminate(nil)
            return
        }
        let dataDir = appSupport.appendingPathComponent("Engram", isDirectory: true)
        do {
            storage = try StorageEngine(directoryURL: dataDir)
        } catch {
            NSLog("Engram failed to open storage: %@", error.localizedDescription)
            NSApp.terminate(nil)
            return
        }

        panelController = PanelController()
        panelController.statsProvider = { [weak self] in
            self?.storage.stats() ?? StorageStats(itemCount: 0, blobCount: 0, logicalBytes: 0, storedBytes: 0, sqliteBytes: 0, casBytes: 0)
        }
        panelController.representationsProvider = { [weak self] itemID in
            self?.storage.loadRepresentations(for: itemID) ?? []
        }
        panelController.onSelect = { [weak self] item, previousApp in
            guard let self else { return }
            let reps = self.storage.loadRepresentations(for: item.id)
            PasteEngine.writeToPasteboard(representations: reps)
            // Keep monitor synced so our own write is never duplicated.
            self.monitor.syncChangeCount()

            if self.settings.autoPaste {
                PasteEngine.pasteIntoPreviousApp(targetApp: previousApp)
            }
            // Bump selected item to top cleanly without any counter or re-hashing.
            self.storage.touchItem(id: item.id)
            self.reloadPanelItems()
        }
        panelController.onTogglePin = { [weak self] item in
            guard let self else { return }
            self.storage.setPinned(!item.pinned, for: item.id)
            self.reloadPanelItems()
        }
        panelController.onDelete = { [weak self] item in
            guard let self else { return }
            try? self.storage.deleteItem(id: item.id)
            self.reloadPanelItems()
        }
        panelController.onClearUnpinned = { [weak self] in
            self?.clearUnpinned()
        }
        panelController.onQuit = { [weak self] in
            self?.quitApp()
        }

        setupStatusItem()
        panelController.statusBarButton = statusItem.button
        setupMemoryPressureHandler()
        registerHotKey()

        // Startup orphan reconciliation on utility queue.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            _ = self?.storage.optimizeAndReclaim()
            DispatchQueue.main.async {
                self?.reloadPanelItems()
            }
        }

        monitor.excludedBundlesProvider = { [weak self] in
            self?.settings.excludedBundles ?? []
        }
        monitor.onCapture = { [weak self] payload in
            guard let self else { return }
            let preferHEIC = self.settings.preferHEIC
            self.captureQueue.async { [weak self] in
                guard let self else { return }
                do {
                    if let _ = try self.storage.upsert(payload: payload, preferHEIC: preferHEIC) {
                        DispatchQueue.main.async {
                            self.reloadPanelItems()
                        }
                    }
                } catch {
                    NSLog("Engram capture error: %@", error.localizedDescription)
                }
            }
        }
        monitor.start()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Engram")
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(handleStatusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            panelController.toggle(anchorToStatusBar: true)
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            panelController.hide()
            let menu = buildContextMenu()
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            panelController.toggle(anchorToStatusBar: true)
        }
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        let stats = storage.stats()

        let openItem = NSMenuItem(title: "\(L10n.menuOpen) (\(settings.hotKeyConfig.displayString))", action: #selector(togglePanelFromMenu), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let statsItem = NSMenuItem(
            title: "\(stats.itemCount) \(L10n.statusItems) · \(ByteFormatter.format(stats.diskBytes))",
            action: nil,
            keyEquivalent: ""
        )
        statsItem.isEnabled = false
        menu.addItem(statsItem)

        menu.addItem(.separator())

        let autoPasteItem = NSMenuItem(title: L10n.menuAutoPaste, action: #selector(toggleAutoPaste), keyEquivalent: "")
        autoPasteItem.target = self
        autoPasteItem.state = settings.autoPaste ? .on : .off
        menu.addItem(autoPasteItem)

        let heicItem = NSMenuItem(title: L10n.menuPreferHEIC, action: #selector(togglePreferHEIC), keyEquivalent: "")
        heicItem.target = self
        heicItem.state = settings.preferHEIC ? .on : .off
        menu.addItem(heicItem)

        let hotKeyMenuItem = NSMenuItem(title: L10n.menuHotkey, action: nil, keyEquivalent: "")
        let hotKeySubmenu = NSMenu()
        for preset in HotKeyConfig.presets {
            let item = NSMenuItem(title: preset.title, action: #selector(selectHotKeyPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.config
            item.state = (preset.config == settings.hotKeyConfig) ? .on : .off
            hotKeySubmenu.addItem(item)
        }
        hotKeyMenuItem.submenu = hotKeySubmenu
        menu.addItem(hotKeyMenuItem)

        let loginItem = NSMenuItem(title: L10n.menuLaunchAtLogin, action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = settings.launchAtLogin ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let importItem = NSMenuItem(title: L10n.menuImport, action: #selector(importHistory), keyEquivalent: "")
        importItem.target = self
        menu.addItem(importItem)

        menu.addItem(.separator())

        let optimizeItem = NSMenuItem(title: L10n.menuOptimize, action: #selector(optimizeStorage), keyEquivalent: "")
        optimizeItem.target = self
        menu.addItem(optimizeItem)

        let clearUnpinnedItem = NSMenuItem(title: L10n.menuClearUnpinned, action: #selector(clearUnpinned), keyEquivalent: "")
        clearUnpinnedItem.target = self
        menu.addItem(clearUnpinnedItem)

        let clearAllItem = NSMenuItem(title: L10n.menuClearAll, action: #selector(clearAll), keyEquivalent: "")
        clearAllItem.target = self
        menu.addItem(clearAllItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.menuQuit, action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func setupMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            self?.panelController.flushThumbnailCache()
        }
        source.resume()
        memoryPressureSource = source
    }

    private func registerHotKey() {
        hotKeyManager.register(config: settings.hotKeyConfig) { [weak self] in
            self?.panelController.toggle(anchorToStatusBar: false)
        }
    }

    private func reloadPanelItems() {
        let items = storage.loadHotItems()
        panelController.setItems(items)
    }

    @objc private func togglePanelFromMenu() { panelController.toggle(anchorToStatusBar: true) }

    @objc private func toggleAutoPaste() {
        settings.autoPaste.toggle()
    }

    @objc private func togglePreferHEIC() {
        settings.preferHEIC.toggle()
    }

    @objc private func selectHotKeyPreset(_ sender: NSMenuItem) {
        guard let config = sender.representedObject as? HotKeyConfig else { return }
        settings.hotKeyConfig = config
        registerHotKey()
    }

    @objc private func toggleLaunchAtLogin() {
        settings.launchAtLogin.toggle()
    }

    @objc private func importHistory() {
        if importWindowController == nil {
            importWindowController = ImportWindowController(
                storage: storage,
                preferHEICProvider: { [weak self] in self?.settings.preferHEIC ?? false },
                onDidImport: { [weak self] in self?.reloadPanelItems() }
            )
        }
        importWindowController?.presentAndScan()
    }

    @objc private func optimizeStorage() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            _ = self.storage.optimizeAndReclaim()
            DispatchQueue.main.async {
                self.reloadPanelItems()
            }
        }
    }

    @objc private func clearUnpinned() {
        try? storage.clearAll(keepPinned: true)
        reloadPanelItems()
    }

    @objc private func clearAll() {
        try? storage.clearAll(keepPinned: false)
        reloadPanelItems()
    }

    @objc private func quitApp() {
        monitor.stop()
        hotKeyManager.unregister()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
