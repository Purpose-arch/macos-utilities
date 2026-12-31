import AppKit
import UniformTypeIdentifiers

/// Responsive, low-CPU NSPasteboard monitor.
/// Polls only the integer `changeCount` (zero deserialization on idle ticks)
/// and inspects privacy markers BEFORE reading any payload bytes.
final class ClipboardMonitor {
    private let pasteboard = NSPasteboard.general
    private let queue = DispatchQueue(label: "com.local.zeroclip.monitor", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var lastChangeCount: Int
    private var currentInterval: TimeInterval = 0.2
    private var idleTicks = 0

    // Responsive intervals so rapid consecutive copies are never missed.
    private let activeInterval: TimeInterval = 0.18
    private let idleInterval: TimeInterval = 0.45

    var excludedBundlesProvider: () -> Set<String> = { [] }
    var onCapture: ((CapturedPayload) -> Void)?

    init() {
        self.lastChangeCount = pasteboard.changeCount
    }

    func start() {
        stop()
        currentInterval = activeInterval
        idleTicks = 0
        scheduleNextTick()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func scheduleNextTick() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let leewayMs = 40
        timer.schedule(
            deadline: .now() + currentInterval,
            repeating: .never,
            leeway: .milliseconds(leewayMs)
        )
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        self.timer = timer
        timer.resume()
    }

    private func tick() {
        let currentCount = pasteboard.changeCount
        if currentCount == lastChangeCount {
            idleTicks += 1
            if idleTicks > 40 {
                currentInterval = idleInterval
            }
            scheduleNextTick()
            return
        }

        lastChangeCount = currentCount
        idleTicks = 0
        currentInterval = activeInterval

        if let payload = captureCurrentPasteboard() {
            onCapture?(payload)
        }
        scheduleNextTick()
    }

    /// Call after ZeroClip itself writes to NSPasteboard so the monitor never re-captures self-writes.
    func syncChangeCount() {
        queue.async { [weak self] in
            guard let self else { return }
            self.lastChangeCount = self.pasteboard.changeCount
        }
    }

    private func captureCurrentPasteboard() -> CapturedPayload? {
        let pbItems = pasteboard.pasteboardItems ?? []
        let firstItem = pbItems.first

        let rawTypes = firstItem?.types.map { $0.rawValue }
            ?? (pasteboard.types?.map { $0.rawValue } ?? [])
        let sourceBundle = firstItem?.string(forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            ?? pasteboard.string(forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        // Zero-byte privacy check BEFORE reading any payload bytes.
        if PrivacyFilter.shouldIgnore(
            types: rawTypes,
            sourceBundle: sourceBundle,
            userExcludedBundles: excludedBundlesProvider()
        ) {
            return nil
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

        guard !representations.isEmpty else { return nil }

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

        return CapturedPayload(
            kind: primaryKind,
            previewText: previewText,
            sourceBundle: sourceBundle,
            representations: representations,
            thumbnailData: thumb
        )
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
