import AppKit
import UniformTypeIdentifiers

// MARK: - Exact Maccy v2.8.0 (macOS 26/27 Tahoe) Geometry Tokens
private enum MaccyMetrics {
    static let horizontalPadding: CGFloat = 5
    static let verticalPadding: CGFloat = 5
    static let horizontalSeparatorPadding: CGFloat = 6
    static let cornerRadius: CGFloat = 7
    static let windowCornerRadius: CGFloat = cornerRadius + horizontalPadding // 12
    static let itemHeight: CGFloat = 24
    static let separatorRowHeight: CGFloat = 9
    static let searchFieldHeight: CGFloat = 23
    static let contentWidth: CGFloat = 330
    static let slideoutWidth: CGFloat = 360
    static let maxVisibleItems: Int = 14
    static let minimumPreviewHeight: CGFloat = 170
    static let slideoutAnimationDuration: TimeInterval = 0.25
    static let verticalResizeDuration: TimeInterval = 0.20
    static let previewAutoOpenDelay: TimeInterval = 0.35
}

/// Non-activating floating NSPanel mirroring Maccy/FloatingPanel.swift.
final class MaccyStylePanel: NSPanel {
    var isAnchoredToStatusBar = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override var isMovable: Bool {
        get { !isAnchoredToStatusBar }
        set {}
    }
}

/// NSTableView subclass that fires single-click reliably on mouseDown
/// even when searchField is focused inside a non-activating floating panel.
private final class ClickThroughTableView: NSTableView {
    var onRowSingleClick: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let clicked = row(at: pt)
        if clicked >= 0 && delegate?.tableView?(self, shouldSelectRow: clicked) != false {
            selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
            onRowSingleClick?(clicked)
            return
        }
        super.mouseDown(with: event)
    }
}

/// Builds Maccy's exact Liquid Glass background layer (NSGlassEffectView with style=.regular on macOS 26+,
/// NSVisualEffectView(.popover, .behindWindow) fallback on macOS 14–15).
private func makeLiquidGlassBackground(frame: NSRect) -> NSView {
    if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
        let glass = glassClass.init(frame: frame)
        glass.autoresizingMask = [.width, .height]
        if glass.responds(to: NSSelectorFromString("setStyle:")) {
            glass.setValue(0, forKey: "style")
        }
        return glass
    }

    let effect = NSVisualEffectView(frame: frame)
    effect.autoresizingMask = [.width, .height]
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    return effect
}

private func applyContinuousCornerRadius(_ view: NSView?, radius: CGFloat) {
    guard let view else { return }
    view.wantsLayer = true
    view.layer?.cornerRadius = radius
    view.layer?.cornerCurve = .continuous
    view.layer?.masksToBounds = true
}

/// Ultra-thin translucent overlay scrollbar matching modern macOS Liquid Glass aesthetics.
private final class SleekOverlayScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        7
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // Completely invisible track for a cleaner, floating look.
    }

    override func drawKnob() {
        let knobRect = rect(for: .knob)
        guard knobRect.height > 4 else { return }
        let thumbWidth: CGFloat = 3.5
        let insetX = knobRect.maxX - thumbWidth - 2.0
        let pillRect = NSRect(
            x: insetX,
            y: knobRect.minY + 2,
            width: thumbWidth,
            height: max(12, knobRect.height - 4)
        )
        let path = NSBezierPath(roundedRect: pillRect, xRadius: thumbWidth / 2, yRadius: thumbWidth / 2)
        NSColor.labelColor.withAlphaComponent(0.28).setFill()
        path.fill()
    }
}

// MARK: - Maccy List Row Views

private final class MaccyHighlightRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let path = NSBezierPath(roundedRect: bounds, xRadius: MaccyMetrics.cornerRadius, yRadius: MaccyMetrics.cornerRadius)
        NSColor.controlAccentColor.withAlphaComponent(0.8).setFill()
        path.fill()
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}

private enum DisplayRow {
    case item(ClipItem, shortcutIndex: Int?)
    case separator
}

private final class MaccySeparatorCellView: NSTableCellView {
    private let line = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        line.translatesAutoresizingMaskIntoConstraints = false
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MaccyMetrics.horizontalSeparatorPadding),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -MaccyMetrics.horizontalSeparatorPadding),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 0.75)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Exact Maccy KeyboardShortcutView: plain "⌘1"…"⌘9" typography (no pill/capsule),
/// 1pt gap between modifier and fixed 12pt centered digit, 0.7 opacity.
private final class ShortcutBadgeView: NSView {
    private let modifierLabel = NSTextField(labelWithString: "⌘")
    private let digitLabel = NSTextField(labelWithString: "")
    private var isRowSelected = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        modifierLabel.translatesAutoresizingMaskIntoConstraints = false
        modifierLabel.font = .systemFont(ofSize: 13, weight: .regular)
        modifierLabel.alignment = .center

        digitLabel.translatesAutoresizingMaskIntoConstraints = false
        digitLabel.font = .systemFont(ofSize: 13, weight: .regular)
        digitLabel.alignment = .center

        addSubview(modifierLabel)
        addSubview(digitLabel)

        NSLayoutConstraint.activate([
            modifierLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            modifierLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            digitLabel.leadingAnchor.constraint(equalTo: modifierLabel.trailingAnchor, constant: 1),
            digitLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            digitLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            digitLabel.widthAnchor.constraint(equalToConstant: 12),

            heightAnchor.constraint(equalToConstant: 18)
        ])
        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(number: Int, isSelected: Bool) {
        digitLabel.stringValue = "\(number)"
        isRowSelected = isSelected
        updateColors()
    }

    private func updateColors() {
        let color: NSColor = isRowSelected ? .white : .labelColor
        modifierLabel.textColor = color.withAlphaComponent(0.7)
        digitLabel.textColor = color.withAlphaComponent(0.7)
    }
}

/// Exact Maccy ListItemView: pure typography for text (zero text icons, zero file sizes),
/// crisp small thumbnail only for images, pin indicator when pinned, capsule shortcut badge 1…9.
private final class MaccyClipCellView: NSTableCellView {
    private let thumbView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let pinBadge = NSImageView()
    private let shortcutBadge = ShortcutBadgeView()
    private var titleLeadingConstraint: NSLayoutConstraint?
    private var currentShortcutNumber: Int?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.wantsLayer = true
        thumbView.layer?.cornerRadius = 4
        thumbView.layer?.masksToBounds = true

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true

        pinBadge.translatesAutoresizingMaskIntoConstraints = false
        pinBadge.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")
        pinBadge.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        pinBadge.contentTintColor = .secondaryLabelColor
        pinBadge.setContentHuggingPriority(.required, for: .horizontal)

        shortcutBadge.translatesAutoresizingMaskIntoConstraints = false
        shortcutBadge.setContentHuggingPriority(.required, for: .horizontal)
        shortcutBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(thumbView)
        addSubview(titleLabel)
        addSubview(pinBadge)
        addSubview(shortcutBadge)

        let leading = titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        self.titleLeadingConstraint = leading

        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 26),
            thumbView.heightAnchor.constraint(equalToConstant: 18),

            leading,
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: pinBadge.leadingAnchor, constant: -5),

            pinBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinBadge.trailingAnchor.constraint(equalTo: shortcutBadge.leadingAnchor, constant: -5),
            pinBadge.widthAnchor.constraint(equalToConstant: 11),
            pinBadge.heightAnchor.constraint(equalToConstant: 11),

            shortcutBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            shortcutBadge.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func configure(with item: ClipItem, shortcutIndex: Int?, thumbnail: NSImage?, isSelected: Bool) {
        if let thumbnail {
            thumbView.image = thumbnail
            thumbView.isHidden = false
            titleLeadingConstraint?.constant = 41
            titleLabel.stringValue = item.previewText
        } else {
            thumbView.image = nil
            thumbView.isHidden = true
            titleLeadingConstraint?.constant = 10
            titleLabel.stringValue = item.previewText
        }

        pinBadge.isHidden = !item.pinned
        if let shortcutIndex, shortcutIndex < 9 {
            currentShortcutNumber = shortcutIndex + 1
            shortcutBadge.configure(number: shortcutIndex + 1, isSelected: isSelected)
            shortcutBadge.isHidden = false
        } else {
            currentShortcutNumber = nil
            shortcutBadge.isHidden = true
        }

        updateColors(isSelected: isSelected)
    }

    private func updateColors(isSelected: Bool) {
        titleLabel.textColor = isSelected ? .white : .labelColor
        pinBadge.contentTintColor = isSelected ? NSColor.white.withAlphaComponent(0.9) : .secondaryLabelColor
        if let num = currentShortcutNumber {
            shortcutBadge.configure(number: num, isSelected: isSelected)
        }
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            updateColors(isSelected: backgroundStyle == .emphasized)
        }
    }
}

/// Interactive hoverable row for the slim Maccy footer ("очистить" / "выход").
private final class FooterActionButton: NSButton {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .inline
        alignment = .left
        font = .systemFont(ofSize: 12.5, weight: .regular)
        contentTintColor = .secondaryLabelColor
        wantsLayer = true
        layer?.cornerRadius = MaccyMetrics.cornerRadius
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        contentTintColor = .white
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
        contentTintColor = .secondaryLabelColor
    }
}

// MARK: - Main Unified Maccy-Style PanelController

final class PanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private static let rowIdentifier = NSUserInterfaceItemIdentifier("MaccyClipRow")
    private static let sepIdentifier = NSUserInterfaceItemIdentifier("MaccySepRow")

    private enum PreviewPlacement {
        case right
        case left
    }

    private let panel: MaccyStylePanel
    private let rootContainer = NSView()

    // Main list pane
    private let mainPane = NSView()
    private let searchContainer = NSView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let searchClearButton = NSButton()
    private let scrollView = NSScrollView()
    private let tableView = ClickThroughTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footerDivider = NSBox()
    private let clearButton = FooterActionButton()
    private let quitButton = FooterActionButton()

    // Seamless slideout preview pane inside the SAME Liquid Glass window (clipped curtain reveal)
    private let previewDivider = NSBox()
    private let previewClipView = NSView()
    private let previewInnerView = NSView()
    private let previewTextScroll = NSScrollView()
    private let previewTextView = NSTextView()
    private let previewImageView = NSImageView()
    private let previewMetaDivider = NSBox()
    private let previewMetaLabel = NSTextField(labelWithString: "")

    private let thumbnailCache = NSCache<NSNumber, NSImage>()
    private let dateFormatter: DateFormatter

    private var allItems: [ClipItem] = []
    private var displayRows: [DisplayRow] = []
    private let searchArena = SearchArena()

    private var isPreviewOpen = false
    private var currentPreviewItemID: Int64?
    private var previewSuppressedManually = false
    private var previewPlacement: PreviewPlacement = .right
    private var previewAutoOpenWork: DispatchWorkItem?
    private var isAnimatingSlideout = false
    private var lastHideTime: CFAbsoluteTime = 0

    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var localMouseMoveMonitor: Any?
    private weak var previousApp: NSRunningApplication?

    weak var statusBarButton: NSStatusBarButton?

    var onSelect: ((ClipItem, NSRunningApplication?) -> Void)?
    var onTogglePin: ((ClipItem) -> Void)?
    var onDelete: ((ClipItem) -> Void)?
    var onClearUnpinned: (() -> Void)?
    var onQuit: (() -> Void)?
    var representationsProvider: ((Int64) -> [CapturedRepresentation])?
    var statsProvider: (() -> StorageStats)?

    override init() {
        panel = MaccyStylePanel(
            contentRect: NSRect(x: 0, y: 0, width: MaccyMetrics.contentWidth, height: 280),
            styleMask: [.nonactivatingPanel, .resizable, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.timeStyle = .short

        super.init()
        thumbnailCache.countLimit = 200
        configurePanel()
        buildUI()
    }

    private func configurePanel() {
        panel.animationBehavior = .none
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.auxiliary, .stationary, .moveToActiveSpace, .fullScreenAuxiliary]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.titlebarSeparatorStyle = .none
        panel.sharingType = .none

        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
    }

    private func buildUI() {
        let contentRect = panel.contentRect(forFrameRect: panel.frame)
        let container = NSView(frame: contentRect)
        container.autoresizingMask = [.width, .height]

        let glassBackground = makeLiquidGlassBackground(frame: container.bounds)
        container.addSubview(glassBackground)

        rootContainer.frame = container.bounds
        rootContainer.autoresizingMask = [.width, .height]
        container.addSubview(rootContainer)

        panel.contentView = container
        applyContinuousCornerRadius(panel.contentView, radius: MaccyMetrics.windowCornerRadius)
        applyContinuousCornerRadius(panel.contentView?.superview, radius: MaccyMetrics.windowCornerRadius)

        buildMainPane()
        buildPreviewPane()

        previewDivider.boxType = .separator
        previewDivider.isHidden = true

        previewClipView.wantsLayer = true
        previewClipView.layer?.masksToBounds = true
        previewClipView.isHidden = true

        rootContainer.addSubview(mainPane)
        rootContainer.addSubview(previewDivider)
        rootContainer.addSubview(previewClipView)

        layoutPanes(animatedWidth: MaccyMetrics.contentWidth, height: contentRect.height)
    }

    /// Deterministic frame layout: guarantees previewInnerView stays at FULL 360pt width
    /// and mainPane NEVER shifts under the cursor when preview slides out on the LEFT.
    private func layoutPanes(animatedWidth: CGFloat, height: CGFloat) {
        let mainW = MaccyMetrics.contentWidth
        let previewW = max(0, animatedWidth - mainW)

        if previewPlacement == .left {
            mainPane.frame = NSRect(x: previewW, y: 0, width: mainW, height: height)
            previewDivider.frame = NSRect(x: previewW - 0.75, y: 12, width: 0.75, height: max(0, height - 24))
            previewClipView.frame = NSRect(x: 0, y: 0, width: previewW, height: height)
            previewInnerView.frame = NSRect(x: previewW - MaccyMetrics.slideoutWidth, y: 0, width: MaccyMetrics.slideoutWidth, height: height)
        } else {
            mainPane.frame = NSRect(x: 0, y: 0, width: mainW, height: height)
            previewDivider.frame = NSRect(x: mainW, y: 12, width: 0.75, height: max(0, height - 24))
            previewClipView.frame = NSRect(x: mainW, y: 0, width: previewW, height: height)
            previewInnerView.frame = NSRect(x: 0, y: 0, width: MaccyMetrics.slideoutWidth, height: height)
        }

        mainPane.layoutSubtreeIfNeeded()
        previewInnerView.layoutSubtreeIfNeeded()
    }

    private func buildMainPane() {
        mainPane.autoresizingMask = []

        searchContainer.translatesAutoresizingMaskIntoConstraints = false
        searchContainer.wantsLayer = true
        searchContainer.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.10).cgColor
        searchContainer.layer?.cornerRadius = MaccyMetrics.cornerRadius
        searchContainer.layer?.cornerCurve = .continuous

        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        searchIcon.contentTintColor = NSColor.labelColor.withAlphaComponent(0.72)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = L10n.searchPlaceholder
        searchField.font = .systemFont(ofSize: 13, weight: .regular)
        searchField.isBordered = false
        searchField.focusRingType = .none
        searchField.drawsBackground = false
        searchField.delegate = self

        searchClearButton.translatesAutoresizingMaskIntoConstraints = false
        searchClearButton.isBordered = false
        searchClearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear search")
        searchClearButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        searchClearButton.contentTintColor = NSColor.secondaryLabelColor
        searchClearButton.target = self
        searchClearButton.action = #selector(clearSearch)
        searchClearButton.isHidden = true

        searchContainer.addSubview(searchIcon)
        searchContainer.addSubview(searchField)
        searchContainer.addSubview(searchClearButton)

        let column = NSTableColumn(identifier: Self.rowIdentifier)
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.onRowSingleClick = { [weak self] clickedRow in
            guard let self, let item = self.item(at: clickedRow) else { return }
            self.selectItem(item)
        }

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScroller = SleekOverlayScroller()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        footerDivider.boxType = .separator

        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.title = "  \(L10n.footerClear)"
        clearButton.target = self
        clearButton.action = #selector(handleClearClick)

        quitButton.translatesAutoresizingMaskIntoConstraints = false
        quitButton.title = "  \(L10n.footerQuit)"
        quitButton.target = self
        quitButton.action = #selector(handleQuitClick)

        mainPane.addSubview(searchContainer)
        mainPane.addSubview(scrollView)
        mainPane.addSubview(emptyLabel)
        mainPane.addSubview(footerDivider)
        mainPane.addSubview(clearButton)
        mainPane.addSubview(quitButton)

        NSLayoutConstraint.activate([
            searchIcon.leadingAnchor.constraint(equalTo: searchContainer.leadingAnchor, constant: 6),
            searchIcon.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 12),
            searchIcon.heightAnchor.constraint(equalToConstant: 12),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 5),
            searchField.trailingAnchor.constraint(equalTo: searchClearButton.leadingAnchor, constant: -2),
            searchField.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),

            searchClearButton.trailingAnchor.constraint(equalTo: searchContainer.trailingAnchor, constant: -5),
            searchClearButton.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),
            searchClearButton.widthAnchor.constraint(equalToConstant: 14),
            searchClearButton.heightAnchor.constraint(equalToConstant: 14),

            searchContainer.topAnchor.constraint(equalTo: mainPane.topAnchor, constant: 8),
            searchContainer.leadingAnchor.constraint(equalTo: mainPane.leadingAnchor, constant: 10),
            searchContainer.trailingAnchor.constraint(equalTo: mainPane.trailingAnchor, constant: -10),
            searchContainer.heightAnchor.constraint(equalToConstant: MaccyMetrics.searchFieldHeight),

            scrollView.topAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: mainPane.leadingAnchor, constant: MaccyMetrics.horizontalPadding),
            scrollView.trailingAnchor.constraint(equalTo: mainPane.trailingAnchor, constant: -MaccyMetrics.horizontalPadding),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -4),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            footerDivider.leadingAnchor.constraint(equalTo: mainPane.leadingAnchor, constant: MaccyMetrics.horizontalSeparatorPadding + MaccyMetrics.horizontalPadding),
            footerDivider.trailingAnchor.constraint(equalTo: mainPane.trailingAnchor, constant: -(MaccyMetrics.horizontalSeparatorPadding + MaccyMetrics.horizontalPadding)),
            footerDivider.bottomAnchor.constraint(equalTo: clearButton.topAnchor, constant: -4),

            clearButton.leadingAnchor.constraint(equalTo: mainPane.leadingAnchor, constant: MaccyMetrics.horizontalPadding),
            clearButton.trailingAnchor.constraint(equalTo: mainPane.trailingAnchor, constant: -MaccyMetrics.horizontalPadding),
            clearButton.heightAnchor.constraint(equalToConstant: MaccyMetrics.itemHeight),
            clearButton.bottomAnchor.constraint(equalTo: quitButton.topAnchor),

            quitButton.leadingAnchor.constraint(equalTo: mainPane.leadingAnchor, constant: MaccyMetrics.horizontalPadding),
            quitButton.trailingAnchor.constraint(equalTo: mainPane.trailingAnchor, constant: -MaccyMetrics.horizontalPadding),
            quitButton.heightAnchor.constraint(equalToConstant: MaccyMetrics.itemHeight),
            quitButton.bottomAnchor.constraint(equalTo: mainPane.bottomAnchor, constant: -MaccyMetrics.verticalPadding)
        ])
    }

    private func buildPreviewPane() {
        previewInnerView.frame = NSRect(x: 0, y: 0, width: MaccyMetrics.slideoutWidth, height: 280)
        previewClipView.addSubview(previewInnerView)

        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.drawsBackground = false
        previewTextView.font = .systemFont(ofSize: 13, weight: .regular)
        previewTextView.textColor = .labelColor
        previewTextView.textContainerInset = NSSize(width: 12, height: 12)
        previewTextView.isVerticallyResizable = true
        previewTextView.isHorizontallyResizable = false
        previewTextView.textContainer?.widthTracksTextView = true
        previewTextView.minSize = NSSize(width: 0, height: 0)
        previewTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        previewTextView.frame = NSRect(x: 0, y: 0, width: MaccyMetrics.slideoutWidth, height: 220)

        previewTextScroll.translatesAutoresizingMaskIntoConstraints = false
        previewTextScroll.documentView = previewTextView
        previewTextScroll.scrollerStyle = .overlay
        previewTextScroll.verticalScroller = SleekOverlayScroller()
        previewTextScroll.hasVerticalScroller = true
        previewTextScroll.autohidesScrollers = true
        previewTextScroll.drawsBackground = false
        previewTextScroll.borderType = .noBorder

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.wantsLayer = true
        previewImageView.layer?.cornerRadius = 5
        previewImageView.layer?.masksToBounds = true
        previewImageView.isHidden = true

        previewMetaDivider.translatesAutoresizingMaskIntoConstraints = false
        previewMetaDivider.boxType = .separator

        previewMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        previewMetaLabel.font = .systemFont(ofSize: 11, weight: .regular)
        previewMetaLabel.textColor = .secondaryLabelColor
        previewMetaLabel.lineBreakMode = .byTruncatingTail

        previewInnerView.addSubview(previewTextScroll)
        previewInnerView.addSubview(previewImageView)
        previewInnerView.addSubview(previewMetaDivider)
        previewInnerView.addSubview(previewMetaLabel)

        NSLayoutConstraint.activate([
            previewTextScroll.topAnchor.constraint(equalTo: previewInnerView.topAnchor, constant: 6),
            previewTextScroll.leadingAnchor.constraint(equalTo: previewInnerView.leadingAnchor),
            previewTextScroll.trailingAnchor.constraint(equalTo: previewInnerView.trailingAnchor),
            previewTextScroll.bottomAnchor.constraint(equalTo: previewMetaDivider.topAnchor, constant: -6),

            previewImageView.topAnchor.constraint(equalTo: previewInnerView.topAnchor, constant: 12),
            previewImageView.leadingAnchor.constraint(equalTo: previewInnerView.leadingAnchor, constant: 12),
            previewImageView.trailingAnchor.constraint(equalTo: previewInnerView.trailingAnchor, constant: -12),
            previewImageView.bottomAnchor.constraint(equalTo: previewMetaDivider.topAnchor, constant: -10),

            previewMetaDivider.leadingAnchor.constraint(equalTo: previewInnerView.leadingAnchor, constant: 12),
            previewMetaDivider.trailingAnchor.constraint(equalTo: previewInnerView.trailingAnchor, constant: -12),
            previewMetaDivider.bottomAnchor.constraint(equalTo: previewMetaLabel.topAnchor, constant: -6),

            previewMetaLabel.leadingAnchor.constraint(equalTo: previewInnerView.leadingAnchor, constant: 12),
            previewMetaLabel.trailingAnchor.constraint(equalTo: previewInnerView.trailingAnchor, constant: -12),
            previewMetaLabel.bottomAnchor.constraint(equalTo: previewInnerView.bottomAnchor, constant: -10)
        ])
    }

    // MARK: - Public API

    var isVisible: Bool { panel.isVisible }

    func setItems(_ items: [ClipItem]) {
        self.allItems = items
        self.searchArena.rebuild(from: items)
        if panel.isVisible {
            applyFilter()
        }
    }

    func flushThumbnailCache() {
        thumbnailCache.removeAllObjects()
    }

    func toggle(anchorToStatusBar: Bool) {
        if !panel.isVisible && (CFAbsoluteTimeGetCurrent() - lastHideTime) < 0.14 {
            return
        }
        if panel.isVisible {
            hide()
        } else {
            show(anchorToStatusBar: anchorToStatusBar)
        }
    }

    func show(anchorToStatusBar: Bool) {
        previousApp = NSWorkspace.shared.frontmostApplication
        panel.isAnchoredToStatusBar = anchorToStatusBar
        previewSuppressedManually = false
        setPreviewClosedImmediate()

        searchField.stringValue = ""
        searchClearButton.isHidden = true
        applyFilter()

        let size = NSSize(width: MaccyMetrics.contentWidth, height: computeDesiredHeight())
        let origin = computeOrigin(size: size, anchorToStatusBar: anchorToStatusBar)
        let targetFrame = NSRect(origin: origin, size: size)

        var startFrame = targetFrame
        startFrame.origin.y += 6

        panel.setFrame(startFrame, display: false)
        layoutPanes(animatedWidth: size.width, height: size.height)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(searchField)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            panel.animator().alphaValue = 1.0
            panel.animator().setFrame(targetFrame, display: true)
        }

        if anchorToStatusBar {
            DispatchQueue.main.async { [weak self] in
                self?.statusBarButton?.isHighlighted = true
            }
        }

        installMonitors()
        schedulePreviewAutoOpen()
    }

    func hide(completion: (() -> Void)? = nil) {
        cancelPreviewAutoOpen()
        guard panel.isVisible else {
            completion?()
            return
        }
        lastHideTime = CFAbsoluteTimeGetCurrent()
        removeMonitors()
        statusBarButton?.isHighlighted = false

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.panel.orderOut(nil)
            self.panel.alphaValue = 1.0
            self.setPreviewClosedImmediate()
            completion?()
        })
    }

    // MARK: - Unified Hover Slideout Preview (Exact Maccy SlideoutController behavior)

    private func setPreviewClosedImmediate() {
        isPreviewOpen = false
        currentPreviewItemID = nil
        isAnimatingSlideout = false
        previewDivider.isHidden = true
        previewClipView.isHidden = true
        previewPlacement = .right
        layoutPanes(animatedWidth: MaccyMetrics.contentWidth, height: panel.frame.height)
    }

    private func togglePreview(manual: Bool) {
        if !isPreviewOpen {
            guard selectedItem() != nil else { return }
        }
        if manual {
            previewSuppressedManually = isPreviewOpen
        }
        cancelPreviewAutoOpen()
        if isPreviewOpen {
            closePreviewAnimated()
        } else {
            openPreviewAnimated()
        }
    }

    private func openPreviewAnimated() {
        guard let item = selectedItem(), !isAnimatingSlideout, !isPreviewOpen else { return }

        let screen = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let fitsRight = (panel.frame.minX + MaccyMetrics.contentWidth + MaccyMetrics.slideoutWidth) <= screen.maxX - 8
        previewPlacement = fitsRight ? .right : .left

        let targetHeight = computeDesiredHeight(includingPreview: true)
        let targetWidth = MaccyMetrics.contentWidth + MaccyMetrics.slideoutWidth
        var targetOrigin = panel.frame.origin
        targetOrigin.y += (panel.frame.height - targetHeight)
        if previewPlacement == .left {
            targetOrigin.x -= MaccyMetrics.slideoutWidth
        }

        // Pre-populate and lay out the FULL 360pt preview BEFORE animating the curtain open!
        isPreviewOpen = true
        isAnimatingSlideout = true
        previewDivider.isHidden = false
        previewClipView.isHidden = false
        populatePreview(for: item)
        previewInnerView.frame = NSRect(
            x: 0,
            y: 0,
            width: MaccyMetrics.slideoutWidth,
            height: targetHeight
        )
        previewInnerView.layoutSubtreeIfNeeded()
        layoutPanes(animatedWidth: panel.frame.width, height: panel.frame.height)

        let targetFrame = NSRect(origin: targetOrigin, size: NSSize(width: targetWidth, height: targetHeight))

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = MaccyMetrics.slideoutAnimationDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrame(targetFrame, display: true)
            if previewPlacement == .left {
                mainPane.animator().frame = NSRect(x: MaccyMetrics.slideoutWidth, y: 0, width: MaccyMetrics.contentWidth, height: targetHeight)
                previewDivider.animator().frame = NSRect(x: MaccyMetrics.slideoutWidth - 0.75, y: 12, width: 0.75, height: max(0, targetHeight - 24))
                previewClipView.animator().frame = NSRect(x: 0, y: 0, width: MaccyMetrics.slideoutWidth, height: targetHeight)
                previewInnerView.animator().frame = NSRect(x: 0, y: 0, width: MaccyMetrics.slideoutWidth, height: targetHeight)
            } else {
                mainPane.animator().frame = NSRect(x: 0, y: 0, width: MaccyMetrics.contentWidth, height: targetHeight)
                previewDivider.animator().frame = NSRect(x: MaccyMetrics.contentWidth, y: 12, width: 0.75, height: max(0, targetHeight - 24))
                previewClipView.animator().frame = NSRect(x: MaccyMetrics.contentWidth, y: 0, width: MaccyMetrics.slideoutWidth, height: targetHeight)
                previewInnerView.animator().frame = NSRect(x: 0, y: 0, width: MaccyMetrics.slideoutWidth, height: targetHeight)
            }
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.isAnimatingSlideout = false
            self.layoutPanes(animatedWidth: targetWidth, height: targetHeight)
        })
    }

    private func closePreviewAnimated() {
        guard isPreviewOpen, !isAnimatingSlideout else { return }
        isPreviewOpen = false
        isAnimatingSlideout = true

        let targetHeight = computeDesiredHeight(includingPreview: false)
        var targetOrigin = panel.frame.origin
        targetOrigin.y += (panel.frame.height - targetHeight)
        if previewPlacement == .left {
            targetOrigin.x += MaccyMetrics.slideoutWidth
        }
        let targetFrame = NSRect(origin: targetOrigin, size: NSSize(width: MaccyMetrics.contentWidth, height: targetHeight))

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = MaccyMetrics.slideoutAnimationDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrame(targetFrame, display: true)
            mainPane.animator().frame = NSRect(x: 0, y: 0, width: MaccyMetrics.contentWidth, height: targetHeight)
            if previewPlacement == .left {
                previewClipView.animator().frame = NSRect(x: 0, y: 0, width: 0, height: targetHeight)
                previewInnerView.animator().frame = NSRect(x: -MaccyMetrics.slideoutWidth, y: 0, width: MaccyMetrics.slideoutWidth, height: targetHeight)
            } else {
                previewClipView.animator().frame = NSRect(x: MaccyMetrics.contentWidth, y: 0, width: 0, height: targetHeight)
            }
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.previewDivider.isHidden = true
            self.previewClipView.isHidden = true
            self.isAnimatingSlideout = false
            self.layoutPanes(animatedWidth: MaccyMetrics.contentWidth, height: targetHeight)
        })
    }

    private func populatePreview(for item: ClipItem) {
        let shouldAnimate = isPreviewOpen && currentPreviewItemID != nil && currentPreviewItemID != item.id
        if currentPreviewItemID == item.id { return }
        currentPreviewItemID = item.id

        let reps = representationsProvider?(item.id) ?? []

        if shouldAnimate {
            previewInnerView.wantsLayer = true
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.16
            transition.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            previewInnerView.layer?.add(transition, forKey: "previewCrossfade")
        }

        if item.kind == .image,
           let imgRep = reps.first(where: { MediaCodec.isImageUTI($0.uti) }),
           let image = NSImage(data: imgRep.data) {
            previewImageView.image = image
            previewImageView.isHidden = false
            previewTextScroll.isHidden = true

            var dim = ""
            if let rep = image.representations.first {
                dim = "\(rep.pixelsWide)×\(rep.pixelsHigh)  ·  "
            }
            previewMetaLabel.stringValue = "\(dim)\(dateFormatter.string(from: Date(timeIntervalSince1970: item.lastCopiedAt)))"
        } else {
            previewImageView.isHidden = true
            previewTextScroll.isHidden = false

            let text: String
            if let textRep = reps.first(where: { $0.uti == UTType.utf8PlainText.identifier || $0.uti == UTType.plainText.identifier }),
               let str = String(data: textRep.data.prefix(65_536), encoding: .utf8) {
                text = str
            } else {
                text = item.previewText
            }

            let textWidth = MaccyMetrics.slideoutWidth - 24
            previewTextView.textContainer?.containerSize = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
            previewTextView.string = text
            previewTextView.frame.size.width = MaccyMetrics.slideoutWidth
            if let tc = previewTextView.textContainer {
                previewTextView.layoutManager?.ensureLayout(for: tc)
            }
            previewTextView.scrollToBeginningOfDocument(nil)
            previewMetaLabel.stringValue = dateFormatter.string(from: Date(timeIntervalSince1970: item.lastCopiedAt))
        }
    }

    private func schedulePreviewAutoOpen() {
        cancelPreviewAutoOpen()
        guard !previewSuppressedManually, !isPreviewOpen, selectedItem() != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.panel.isVisible, !self.isPreviewOpen, !self.previewSuppressedManually else { return }
            self.openPreviewAnimated()
        }
        previewAutoOpenWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + MaccyMetrics.previewAutoOpenDelay, execute: work)
    }

    private func cancelPreviewAutoOpen() {
        previewAutoOpenWork?.cancel()
        previewAutoOpenWork = nil
    }

    // MARK: - Sizing & Placement

    private func computeDesiredHeight(includingPreview: Bool? = nil) -> CGFloat {
        let withPreview = includingPreview ?? isPreviewOpen
        let headerH: CGFloat = 8 + MaccyMetrics.searchFieldHeight + 6
        let footerH: CGFloat = 4 + 1 + 4 + (MaccyMetrics.itemHeight * 2) + MaccyMetrics.verticalPadding
        let maxListH = CGFloat(MaccyMetrics.maxVisibleItems) * MaccyMetrics.itemHeight

        var listH: CGFloat = 0
        for row in displayRows {
            switch row {
            case .item: listH += MaccyMetrics.itemHeight
            case .separator: listH += MaccyMetrics.separatorRowHeight
            }
            if listH >= maxListH { break }
        }
        listH = max(MaccyMetrics.itemHeight * 3, min(maxListH, listH))
        var total = headerH + listH + footerH
        if withPreview {
            total = max(total, MaccyMetrics.minimumPreviewHeight + 80)
        }
        return total
    }

    private func computeOrigin(size: NSSize, anchorToStatusBar: Bool) -> NSPoint {
        if anchorToStatusBar,
           let button = statusBarButton,
           let btnWindow = button.window {
            let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let visible = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            var x = btnRect.midX - size.width / 2
            var y = btnRect.minY - size.height - 4
            if x + size.width > visible.maxX - 8 { x = visible.maxX - size.width - 8 }
            if x < visible.minX + 8 { x = visible.minX + 8 }
            if y < visible.minY + 8 { y = visible.minY + 8 }
            return NSPoint(x: x, y: y)
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = mouse.x - size.width / 2
        var y = mouse.y - size.height - 8
        if x < visible.minX + 8 { x = visible.minX + 8 }
        if x + size.width > visible.maxX - 8 { x = visible.maxX - size.width - 8 }
        if y < visible.minY + 8 { y = visible.midY - size.height / 2 }
        if y + size.height > visible.maxY - 8 { y = visible.maxY - size.height - 8 }
        return NSPoint(x: x, y: y)
    }

    private func verticallyResizeIfNeeded() {
        guard panel.isVisible, !isAnimatingSlideout else { return }
        let targetH = computeDesiredHeight()
        guard abs(targetH - panel.frame.height) > 1 else { return }
        var frame = panel.frame
        frame.origin.y += (frame.height - targetH)
        frame.size.height = targetH
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = MaccyMetrics.verticalResizeDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
            layoutPanes(animatedWidth: frame.width, height: targetH)
        }
    }

    // MARK: - Filtering & Monitors

    private func applyFilter() {
        let query = searchField.stringValue
        searchClearButton.isHidden = query.isEmpty

        let filtered: [ClipItem]
        if let matchedIDs = searchArena.search(query: query) {
            filtered = allItems.filter { matchedIDs.contains($0.id) }
        } else {
            filtered = allItems
        }

        let pinned = filtered.filter { $0.pinned }
        let unpinned = filtered.filter { !$0.pinned }
        var rows: [DisplayRow] = []
        var shortcutCounter = 0

        for item in pinned {
            rows.append(.item(item, shortcutIndex: shortcutCounter < 9 ? shortcutCounter : nil))
            shortcutCounter += 1
        }
        if !pinned.isEmpty && !unpinned.isEmpty {
            rows.append(.separator)
        }
        for item in unpinned {
            rows.append(.item(item, shortcutIndex: shortcutCounter < 9 ? shortcutCounter : nil))
            shortcutCounter += 1
        }

        displayRows = rows
        tableView.reloadData()

        if filtered.isEmpty {
            emptyLabel.stringValue = query.isEmpty ? L10n.emptyTitle : L10n.emptySearch
            emptyLabel.isHidden = false
            if isPreviewOpen { closePreviewAnimated() }
        } else {
            emptyLabel.isHidden = true
            if let first = displayRows.firstIndex(where: { if case .item = $0 { return true }; return false }) {
                tableView.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false)
                tableView.scrollRowToVisible(first)
                if isPreviewOpen, let firstItem = item(at: first) {
                    populatePreview(for: firstItem)
                }
            }
        }
        verticallyResizeIfNeeded()
    }

    private func installMonitors() {
        removeMonitors()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            let location = NSEvent.mouseLocation
            if let btnWindow = self.statusBarButton?.window, btnWindow.frame.contains(location) {
                return
            }
            if !self.panel.frame.contains(location) {
                self.hide()
            }
        }

        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            guard let self, self.panel.isVisible, event.window === self.panel else { return event }
            let pt = self.tableView.convert(event.locationInWindow, from: nil)
            let row = self.tableView.row(at: pt)
            if row >= 0 && row < self.displayRows.count, case .item(let hovered, _) = self.displayRows[row] {
                if row != self.tableView.selectedRow {
                    self.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    if self.isPreviewOpen {
                        self.populatePreview(for: hovered)
                    } else {
                        self.schedulePreviewAutoOpen()
                    }
                }
            }
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            return self.handleKeyEvent(event) ? nil : event
        }
    }

    private func removeMonitors() {
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor); self.globalMouseMonitor = nil }
        if let localMouseMoveMonitor { NSEvent.removeMonitor(localMouseMoveMonitor); self.localMouseMoveMonitor = nil }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor); self.localKeyMonitor = nil }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Ctrl+Space toggles slideout preview manually (exact Maccy shortcut)
        if flags.contains(.control) && event.keyCode == 49 {
            togglePreview(manual: true)
            return true
        }

        // Cmd+1..9 quick copy
        if flags.contains(.command), let chars = event.charactersIgnoringModifiers, let digit = Int(chars), (1...9).contains(digit) {
            let targetIdx = digit - 1
            for row in displayRows {
                if case .item(let item, let sIdx) = row, sIdx == targetIdx {
                    selectItem(item)
                    return true
                }
            }
        }

        switch event.keyCode {
        case 53: // Escape
            hide()
            return true
        case 125: // Down
            moveSelection(delta: 1)
            return true
        case 126: // Up
            moveSelection(delta: -1)
            return true
        case 36, 76: // Return
            if let item = selectedItem() { selectItem(item) }
            return true
        case 35 where flags.contains(.command): // Cmd+P
            if let item = selectedItem() { onTogglePin?(item) }
            return true
        case 51 where flags.contains(.command): // Cmd+Delete
            if let item = selectedItem() { onDelete?(item) }
            return true
        default:
            return false
        }
    }

    private func moveSelection(delta: Int) {
        guard !displayRows.isEmpty else { return }
        var row = tableView.selectedRow + delta
        while row >= 0 && row < displayRows.count {
            if case .item(let item, _) = displayRows[row] {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                tableView.scrollRowToVisible(row)
                if isPreviewOpen {
                    populatePreview(for: item)
                } else {
                    schedulePreviewAutoOpen()
                }
                return
            }
            row += delta
        }
    }

    private func item(at row: Int) -> ClipItem? {
        guard row >= 0 && row < displayRows.count, case .item(let item, _) = displayRows[row] else {
            return nil
        }
        return item
    }

    private func selectedItem() -> ClipItem? {
        let row = tableView.selectedRow
        return item(at: row)
    }

    private func selectItem(_ item: ClipItem) {
        let targetApp = previousApp
        // Write to NSPasteboard SYNCHRONOUSLY FIRST so immediate Cmd+V always gets the selected item.
        onSelect?(item, targetApp)
        hide()
    }

    // MARK: - Actions

    @objc private func clearSearch() {
        searchField.stringValue = ""
        searchClearButton.isHidden = true
        applyFilter()
        panel.makeFirstResponder(searchField)
    }

    @objc private func handleClearClick() {
        onClearUnpinned?()
    }

    @objc private func handleQuitClick() {
        onQuit?()
    }

    // MARK: - NSTextFieldDelegate
    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
    }

    // MARK: - NSTableViewDataSource / Delegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        displayRows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < displayRows.count else { return MaccyMetrics.itemHeight }
        switch displayRows[row] {
        case .item: return MaccyMetrics.itemHeight
        case .separator: return MaccyMetrics.separatorRowHeight
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard row >= 0 && row < displayRows.count else { return false }
        if case .separator = displayRows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        MaccyHighlightRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < displayRows.count else { return nil }
        switch displayRows[row] {
        case .separator:
            let sep = (tableView.makeView(withIdentifier: Self.sepIdentifier, owner: self) as? MaccySeparatorCellView)
                ?? MaccySeparatorCellView(frame: .zero)
            sep.identifier = Self.sepIdentifier
            return sep

        case .item(let item, let shortcutIndex):
            let cell = (tableView.makeView(withIdentifier: Self.rowIdentifier, owner: self) as? MaccyClipCellView)
                ?? MaccyClipCellView(frame: .zero)
            cell.identifier = Self.rowIdentifier

            var thumb: NSImage?
            if item.kind == .image, let data = item.thumbnailData {
                let key = NSNumber(value: item.id)
                thumb = thumbnailCache.object(forKey: key)
                if thumb == nil, let img = NSImage(data: data) {
                    thumbnailCache.setObject(img, forKey: key)
                    thumb = img
                }
            }
            cell.configure(with: item, shortcutIndex: shortcutIndex, thumbnail: thumb, isSelected: row == tableView.selectedRow)
            return cell
        }
    }
}
