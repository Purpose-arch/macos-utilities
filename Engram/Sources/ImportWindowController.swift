import AppKit
import UniformTypeIdentifiers

private final class FileDropZoneView: NSView {
    var onFileDropped: ((URL) -> Void)?
    var onClick: (() -> Void)?
    private var isTargeted = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let insetRect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: insetRect, xRadius: 10, yRadius: 10)
        if isTargeted {
            NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
        } else {
            NSColor.secondaryLabelColor.withAlphaComponent(0.05).setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(0.7).setStroke()
        }
        path.lineWidth = 1.25
        path.setLineDash([5, 4], count: 2, phase: 0)
        path.stroke()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard extractURL(from: sender) != nil else { return [] }
        isTargeted = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isTargeted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isTargeted = false
        guard let url = extractURL(from: sender) else { return false }
        onFileDropped?(url)
        return true
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick?()
        }
    }

    private func extractURL(from info: NSDraggingInfo) -> URL? {
        guard let objs = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]),
              let url = objs.first as? URL else {
            return nil
        }
        return url
    }
}

final class ImportWindowController: NSWindowController {
    private let storage: StorageEngine
    private let preferHEICProvider: () -> Bool
    private let onDidImport: () -> Void

    private let contentStack = NSStackView()
    private let detectedSectionLabel = NSTextField(labelWithString: "")
    private let detectedStack = NSStackView()
    private let fileSectionLabel = NSTextField(labelWithString: "")
    private let dropZone = FileDropZoneView()
    private let chooseFileButton = NSButton()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let footerButton = NSButton()

    private var detectedSources: [DetectedImportSource] = []
    private var isImporting = false
    private let cancelLock = NSLock()
    private var _cancelRequested = false

    private var cancelRequested: Bool {
        get { cancelLock.lock(); defer { cancelLock.unlock() }; return _cancelRequested }
        set { cancelLock.lock(); _cancelRequested = newValue; cancelLock.unlock() }
    }

    init(storage: StorageEngine, preferHEICProvider: @escaping () -> Bool, onDidImport: @escaping () -> Void) {
        self.storage = storage
        self.preferHEICProvider = preferHEICProvider
        self.onDidImport = onDidImport

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 340),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.importWindowTitle
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func presentAndScan() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        scanSources()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 42),
            contentStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            contentStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18)
        ])

        detectedSectionLabel.stringValue = L10n.importSectionDetected
        detectedSectionLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        detectedSectionLabel.textColor = .secondaryLabelColor

        detectedStack.orientation = .vertical
        detectedStack.alignment = .leading
        detectedStack.spacing = 6
        detectedStack.translatesAutoresizingMaskIntoConstraints = false

        fileSectionLabel.stringValue = L10n.importSectionFile
        fileSectionLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        fileSectionLabel.textColor = .secondaryLabelColor

        dropZone.translatesAutoresizingMaskIntoConstraints = false
        dropZone.onFileDropped = { [weak self] url in self?.startImport(url: url) }
        dropZone.onClick = { [weak self] in self?.openFilePicker() }

        let dropIcon = NSImageView(image: NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil) ?? NSImage())
        dropIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        dropIcon.contentTintColor = .secondaryLabelColor
        dropIcon.translatesAutoresizingMaskIntoConstraints = false

        let dropHint = NSTextField(labelWithString: L10n.importDropHint)
        dropHint.font = .systemFont(ofSize: 13, weight: .medium)
        dropHint.textColor = .labelColor
        dropHint.translatesAutoresizingMaskIntoConstraints = false

        let dropFormats = NSTextField(labelWithString: L10n.importDropFormats)
        dropFormats.font = .systemFont(ofSize: 11, weight: .regular)
        dropFormats.textColor = .tertiaryLabelColor
        dropFormats.translatesAutoresizingMaskIntoConstraints = false

        dropZone.addSubview(dropIcon)
        dropZone.addSubview(dropHint)
        dropZone.addSubview(dropFormats)

        NSLayoutConstraint.activate([
            dropZone.heightAnchor.constraint(equalToConstant: 88),
            dropIcon.centerXAnchor.constraint(equalTo: dropZone.centerXAnchor),
            dropIcon.topAnchor.constraint(equalTo: dropZone.topAnchor, constant: 14),
            dropHint.centerXAnchor.constraint(equalTo: dropZone.centerXAnchor),
            dropHint.topAnchor.constraint(equalTo: dropIcon.bottomAnchor, constant: 6),
            dropFormats.centerXAnchor.constraint(equalTo: dropZone.centerXAnchor),
            dropFormats.topAnchor.constraint(equalTo: dropHint.bottomAnchor, constant: 2)
        ])

        chooseFileButton.title = L10n.importActionChoose
        chooseFileButton.bezelStyle = .rounded
        chooseFileButton.target = self
        chooseFileButton.action = #selector(handleChooseFile)

        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.isHidden = true
        progressBar.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = ""
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        footerButton.title = L10n.importActionDone
        footerButton.bezelStyle = .rounded
        footerButton.keyEquivalent = "\r"
        footerButton.target = self
        footerButton.action = #selector(handleFooterButton)

        let bottomBar = NSStackView(views: [statusLabel, footerButton])
        bottomBar.orientation = .horizontal
        bottomBar.alignment = .centerY
        bottomBar.distribution = .fill
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footerButton.setContentHuggingPriority(.required, for: .horizontal)

        contentStack.addArrangedSubview(detectedSectionLabel)
        contentStack.addArrangedSubview(detectedStack)
        contentStack.addArrangedSubview(fileSectionLabel)
        contentStack.addArrangedSubview(dropZone)
        contentStack.addArrangedSubview(chooseFileButton)
        contentStack.addArrangedSubview(progressBar)
        contentStack.addArrangedSubview(bottomBar)

        NSLayoutConstraint.activate([
            detectedStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            dropZone.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            progressBar.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            bottomBar.widthAnchor.constraint(equalTo: contentStack.widthAnchor)
        ])
    }

    private func scanSources() {
        statusLabel.stringValue = L10n.importStatusScanning
        clearDetectedRows()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sources = HistoryImporter.discoverLocalSources()
            DispatchQueue.main.async {
                guard let self else { return }
                self.detectedSources = sources
                self.renderDetectedSources()
                if !self.isImporting {
                    self.statusLabel.stringValue = ""
                }
            }
        }
    }

    private func clearDetectedRows() {
        for view in detectedStack.arrangedSubviews {
            detectedStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func renderDetectedSources() {
        clearDetectedRows()
        if detectedSources.isEmpty {
            let empty = NSTextField(labelWithString: L10n.importStatusNone)
            empty.font = .systemFont(ofSize: 12, weight: .regular)
            empty.textColor = .tertiaryLabelColor
            detectedStack.addArrangedSubview(empty)
            return
        }

        for (index, source) in detectedSources.enumerated() {
            let row = NSView()
            row.wantsLayer = true
            row.layer?.cornerRadius = 8
            row.layer?.cornerCurve = .continuous
            row.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.08).cgColor
            row.translatesAutoresizingMaskIntoConstraints = false

            let iconView = NSImageView(image: source.icon)
            iconView.imageScaling = .scaleProportionallyUpOrDown
            iconView.translatesAutoresizingMaskIntoConstraints = false

            let nameLabel = NSTextField(labelWithString: source.displayName)
            nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
            nameLabel.textColor = .labelColor
            nameLabel.translatesAutoresizingMaskIntoConstraints = false

            let countText: String
            if let count = source.itemCount {
                countText = "\(count) \(L10n.statusItems)"
            } else {
                countText = source.url.lastPathComponent
            }
            let countLabel = NSTextField(labelWithString: countText)
            countLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
            countLabel.textColor = .secondaryLabelColor
            countLabel.translatesAutoresizingMaskIntoConstraints = false

            let importBtn = NSButton(title: L10n.importActionImport, target: self, action: #selector(handleImportSource(_:)))
            importBtn.bezelStyle = .rounded
            importBtn.controlSize = .small
            importBtn.tag = index
            importBtn.isEnabled = !isImporting
            importBtn.translatesAutoresizingMaskIntoConstraints = false

            row.addSubview(iconView)
            row.addSubview(nameLabel)
            row.addSubview(countLabel)
            row.addSubview(importBtn)

            NSLayoutConstraint.activate([
                row.heightAnchor.constraint(equalToConstant: 44),
                iconView.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 10),
                iconView.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 24),
                iconView.heightAnchor.constraint(equalToConstant: 24),

                nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
                nameLabel.topAnchor.constraint(equalTo: row.topAnchor, constant: 7),

                countLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
                countLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 1),

                importBtn.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -10),
                importBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor)
            ])

            detectedStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: detectedStack.widthAnchor).isActive = true
        }
    }

    @objc private func handleImportSource(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0 && idx < detectedSources.count else { return }
        startImport(source: detectedSources[idx])
    }

    @objc private func handleChooseFile() {
        openFilePicker()
    }

    @objc private func handleFooterButton() {
        if isImporting {
            cancelRequested = true
            footerButton.isEnabled = false
        } else {
            close()
        }
    }

    private func openFilePicker(
        initialDirectory: URL? = nil,
        customMessage: String? = nil,
        allowDirectories: Bool = false
    ) {
        guard !isImporting else { return }
        let openPanel = NSOpenPanel()
        openPanel.title = L10n.importPanelTitle
        openPanel.message = customMessage ?? L10n.importPanelMessage
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = allowDirectories
        openPanel.allowedContentTypes = HistoryImporter.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        if let initialDirectory {
            openPanel.directoryURL = initialDirectory
        }
        if openPanel.runModal() == .OK, let url = openPanel.url {
            startImport(url: url)
        }
    }

    private func presentPermissionSheet(for source: DetectedImportSource) {
        let fileName = source.url.hasDirectoryPath ? "database" : source.url.lastPathComponent
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(format: L10n.importPermissionTitleFormat, source.displayName)
        alert.informativeText = String(format: L10n.importPermissionBodyFormat, source.displayName, fileName)
        alert.addButton(withTitle: L10n.importPermissionFDA)
        alert.addButton(withTitle: L10n.importPermissionChoose)
        alert.addButton(withTitle: L10n.importActionCancel)

        let handleChoice: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            case .alertSecondButtonReturn:
                let dir = source.url.hasDirectoryPath ? source.url : source.url.deletingLastPathComponent()
                let msg = String(format: L10n.importPermissionPanelMessageFormat, fileName, source.displayName)
                self.openFilePicker(initialDirectory: dir, customMessage: msg, allowDirectories: true)
            default:
                break
            }
        }

        if let window {
            alert.beginSheetModal(for: window, completionHandler: handleChoice)
        } else {
            handleChoice(alert.runModal())
        }
    }

    private func startImport(source: DetectedImportSource) {
        beginImportUI(name: source.displayName)
        let preferHEIC = preferHEICProvider()
        let storage = self.storage
        let displayName = source.displayName
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                let result = try HistoryImporter.importSource(
                    source,
                    into: storage,
                    preferHEIC: preferHEIC,
                    isCancelled: { [weak self] in self?.cancelRequested ?? true },
                    onProgress: { [weak self] current, total in
                        self?.updateProgress(name: displayName, current: current, total: total)
                    }
                )
                self.finishImport(result: result)
            } catch {
                if HistoryImporter.isPermissionError(error) {
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.isImporting = false
                        self.chooseFileButton.isEnabled = true
                        self.progressBar.isHidden = true
                        self.footerButton.title = L10n.importActionDone
                        self.footerButton.isEnabled = true
                        self.statusLabel.stringValue = ""
                        self.renderDetectedSources()
                        self.presentPermissionSheet(for: source)
                    }
                } else {
                    self.finishImport(error: error)
                }
            }
        }
    }

    private func startImport(url: URL) {
        beginImportUI(name: url.lastPathComponent)
        let preferHEIC = preferHEICProvider()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                let result = try HistoryImporter.importFromURL(
                    url,
                    into: self.storage,
                    preferHEIC: preferHEIC,
                    isCancelled: { [weak self] in self?.cancelRequested ?? true },
                    onProgress: { [weak self] current, total in
                        self?.updateProgress(name: url.lastPathComponent, current: current, total: total)
                    }
                )
                self.finishImport(result: result)
            } catch {
                self.finishImport(error: error)
            }
        }
    }

    private func beginImportUI(name: String) {
        isImporting = true
        cancelRequested = false
        chooseFileButton.isEnabled = false
        footerButton.title = L10n.importActionCancel
        footerButton.isEnabled = true
        progressBar.doubleValue = 0
        progressBar.isHidden = false
        statusLabel.stringValue = String(format: L10n.importStatusImportingFormat, name, 0, 0)
        renderDetectedSources()
    }

    private func updateProgress(name: String, current: Int, total: Int) {
        if current % 10 != 0 && current != total { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.progressBar.doubleValue = total > 0 ? Double(current) / Double(total) : 0
            self.statusLabel.stringValue = String(format: L10n.importStatusImportingFormat, name, current, total)
        }
    }

    private func finishImport(result: ImportResult) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isImporting = false
            self.chooseFileButton.isEnabled = true
            self.progressBar.isHidden = true
            self.footerButton.title = L10n.importActionDone
            self.footerButton.isEnabled = true
            self.renderDetectedSources()
            self.onDidImport()

            if result.wasCancelled {
                self.statusLabel.stringValue = String(format: L10n.importStatusCancelledFormat, result.importedCount, result.skippedCount)
            } else {
                var msg = String(format: L10n.importDoneBodyFormat, result.sourceName, result.importedCount, result.skippedCount)
                if result.failedCount > 0 {
                    msg += String(format: L10n.importDoneErrorsFormat, result.failedCount)
                }
                self.statusLabel.stringValue = msg.replacingOccurrences(of: "\n", with: " · ")
            }
        }
    }

    private func finishImport(error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isImporting = false
            self.chooseFileButton.isEnabled = true
            self.progressBar.isHidden = true
            self.footerButton.title = L10n.importActionDone
            self.footerButton.isEnabled = true
            self.renderDetectedSources()
            self.statusLabel.stringValue = "\(L10n.importErrorTitle): \(error.localizedDescription)"
        }
    }
}
