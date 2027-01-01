import AppKit
import UniformTypeIdentifiers

/// Responsive, low-CPU NSPasteboard monitor.
/// Runs on the main RunLoop (`.common` mode) so AppKit pasteboard/workspace APIs
/// stay strictly main-thread-safe and never stall while menus are open.
/// Polls only the integer `changeCount` on idle ticks and inspects privacy markers
/// BEFORE reading any payload bytes.
final class ClipboardMonitor {
    private enum CaptureOutcome {
        case captured(CapturedPayload)
        case ignored
        case empty
    }

    private let pasteboard = NSPasteboard.general
    private var timer: Timer?
    private var lastChangeCount: Int
    private var currentInterval: TimeInterval = 0.2
    private var idleTicks = 0
    private var pendingRetryCount = 0

    // Responsive intervals so rapid consecutive copies are never missed.
    private let activeInterval: TimeInterval = 0.2
    private let idleInterval: TimeInterval = 0.45
    private let maxEmptyRetries = 4

    var excludedBundlesProvider: () -> Set<String> = { [] }
    var onCapture: ((CapturedPayload) -> Void)?

    init() {
        self.lastChangeCount = pasteboard.changeCount
    }

    func start() {
        stop()
        currentInterval = activeInterval
        idleTicks = 0
        pendingRetryCount = 0
        scheduleTimer(interval: activeInterval)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func scheduleTimer(interval: TimeInterval) {
        timer?.invalidate()
        currentInterval = interval
        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        newTimer.tolerance = min(0.04, interval * 0.2)
        RunLoop.main.add(newTimer, forMode: .common)
        self.timer = newTimer
    }

    private func tick() {
        let currentCount = pasteboard.changeCount
        if currentCount == lastChangeCount && pendingRetryCount == 0 {
            idleTicks += 1
            if idleTicks > 40 && currentInterval != idleInterval {
                scheduleTimer(interval: idleInterval)
            }
            return
        }

        idleTicks = 0
        if currentInterval != activeInterval {
            scheduleTimer(interval: activeInterval)
        }

        switch captureCurrentPasteboard() {
        case .captured(let payload):
            lastChangeCount = currentCount
            pendingRetryCount = 0
            onCapture?(payload)
        case .ignored:
            lastChangeCount = currentCount
            pendingRetryCount = 0
        case .empty:
            // Some apps call clearContents() or expose lazy pasteboard data asynchronously
            // right after bumping changeCount. Retry briefly before giving up.
            if pendingRetryCount < maxEmptyRetries {
                pendingRetryCount += 1
            } else {
                lastChangeCount = currentCount
                pendingRetryCount = 0
            }
        }
    }

    /// Call after Engram itself writes to NSPasteboard so the monitor never re-captures self-writes.
    func syncChangeCount() {
        let update = { [weak self] in
            guard let self else { return }
            self.lastChangeCount = self.pasteboard.changeCount
            self.pendingRetryCount = 0
        }
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async(execute: update)
        }
    }

    private func captureCurrentPasteboard() -> CaptureOutcome {
        let pbItems = pasteboard.pasteboardItems ?? []
        let firstItem = pbItems.first

        // Guard against an empty firstItem.types array preventing fallback to pasteboard.types.
        let firstItemTypes = firstItem?.types.map { $0.rawValue } ?? []
        let rawTypes = firstItemTypes.isEmpty
            ? (pasteboard.types?.map { $0.rawValue } ?? [])
            : firstItemTypes

        if rawTypes.isEmpty {
            return .empty
        }

        let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")
        let itemSource = firstItem?.string(forType: sourceType)
        let pbSource = pasteboard.string(forType: sourceType)
        let rawSource = [itemSource, pbSource].compactMap { $0 }.first { !$0.isEmpty }
        let sourceBundle = rawSource ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        // Zero-byte privacy check BEFORE reading any payload bytes.
        if PrivacyFilter.shouldIgnore(
            types: rawTypes,
            sourceBundle: sourceBundle,
            userExcludedBundles: excludedBundlesProvider()
        ) {
            return .ignored
        }

        var representations: [CapturedRepresentation] = []
        var imageDataForThumb: Data?
        var primaryKind: ClipKind = .text
        var previewText = ""

        let orderedTypes = prioritizeTypes(rawTypes)
        for uti in orderedTypes {
            if PrivacyFilter.shouldSkipRepresentationType(uti) { continue }
            let pbType = NSPasteboard.PasteboardType(uti)
            // Fall back to pasteboard-level read when an app doesn't expose bytes on firstItem.
            guard let data = firstItem?.data(forType: pbType) ?? pasteboard.data(forType: pbType),
                  !data.isEmpty else {
                continue
            }
            representations.append(CapturedRepresentation(uti: uti, data: data))

            if imageDataForThumb == nil && MediaCodec.isImageUTI(uti) {
                imageDataForThumb = data
                primaryKind = .image
            }
        }

        // Fallback if an app only exposes string via NSPasteboard.string(forType: .string)
        if representations.isEmpty, let text = pasteboard.string(forType: .string), !text.isEmpty {
            representations.append(CapturedRepresentation(
                uti: UTType.utf8PlainText.identifier,
                data: Data(text.utf8)
            ))
        }

        guard !representations.isEmpty else { return .empty }

        if let text = firstItem?.string(forType: .string) ?? pasteboard.string(forType: .string) {
            let clean = MediaCodec.makePreviewText(from: text)
            if !clean.isEmpty {
                previewText = clean
                if primaryKind != .image {
                    if let url = URL(string: clean), let scheme = url.scheme,
                       (scheme == "http" || scheme == "https") {
                        primaryKind = .url
                    } else {
                        primaryKind = .text
                    }
                }
            }
        }

        if let fileURLString = firstItem?.string(forType: .fileURL) ?? pasteboard.string(forType: .fileURL),
           let url = URL(string: fileURLString) {
            primaryKind = .file
            if previewText.isEmpty {
                previewText = url.lastPathComponent
            }
        }

        if primaryKind == .image && previewText.isEmpty {
            previewText = L10n.imagePlaceholder
        }

        if previewText.isEmpty {
            previewText = representations.first?.uti ?? "Clipboard item"
        }

        let thumb = imageDataForThumb.flatMap { MediaCodec.makeThumbnail(from: $0, maxPixelSize: 128) }

        return .captured(CapturedPayload(
            kind: primaryKind,
            previewText: previewText,
            sourceBundle: sourceBundle,
            representations: representations,
            thumbnailData: thumb
        ))
    }

    private func prioritizeTypes(_ types: [String]) -> [String] {
        let priority: [String] = [
            UTType.png.identifier,
            UTType.tiff.identifier,
            UTType.jpeg.identifier,
            UTType.heic.identifier,
            UTType.heif.identifier,
            UTType.gif.identifier,
            UTType.webP.identifier,
            UTType.fileURL.identifier,
            UTType.url.identifier,
            UTType.utf8PlainText.identifier,
            UTType.plainText.identifier,
            UTType.html.identifier,
            UTType.rtf.identifier
        ]
        var ordered: [String] = []
        var used = Set<String>()
        for p in priority where types.contains(p) {
            ordered.append(p)
            used.insert(p)
        }
        for t in types where !used.contains(t) {
            ordered.append(t)
        }
        return ordered
    }

    deinit {
        stop()
    }
}
