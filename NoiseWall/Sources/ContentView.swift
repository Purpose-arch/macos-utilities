import SwiftUI
import MetalKit
import UniformTypeIdentifiers

private func L(_ key: String, _ fallback: String) -> String {
    let val = NSLocalizedString(key, bundle: .main, value: fallback, comment: "")
    return val.isEmpty ? fallback : val
}

struct MetalPreviewView: NSViewRepresentable {
    @ObservedObject var settings: WallSettings

    func makeCoordinator() -> NoiseMTKRenderer {
        NoiseMTKRenderer(settings: settings, updatesGlobalPhase: true)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: SharedMetalContext.shared.device)
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {}
}

struct ContentView: View {
    @ObservedObject var settings: WallSettings

    @State private var isExporting = false
    @State private var exportProgress: Double = 0.0
    @State private var cancelToken: ExportCancelToken?
    @State private var statusMessage: String?
    @State private var isErrorStatus = false
    @State private var newPresetName = ""
    @State private var showSavePreset = false

    var body: some View {
        if let metalError = SharedMetalContext.shared.initError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 36))
                    .foregroundColor(.orange)
                Text("Metal Renderer Unavailable")
                    .font(.headline)
                Text(metalError)
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(minWidth: 520, minHeight: 340)
        } else {
            studioBody
        }
    }

    private var studioBody: some View {
        HSplitView {
            // Left: Live 60 FPS Preview
            ZStack(alignment: .bottomLeading) {
                MetalPreviewView(settings: settings)
                    .frame(minWidth: 560, minHeight: 380)

                HStack(spacing: 10) {
                    Button {
                        settings.isPaused.toggle()
                    } label: {
                        Label(settings.isPaused ? "Play" : "Pause", systemImage: settings.isPaused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.white)

                    Divider()
                        .frame(height: 14)
                        .background(Color.white.opacity(0.25))

                    Text("\(settings.noiseType.title) • 4K Live")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))

                    Button {
                        settings.randomizeSeed()
                    } label: {
                        Image(systemName: "die.face.5.fill")
                            .foregroundColor(.white.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    .help("Randomize pattern seed")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(16)
            }
            .background(Color.black)

            // Right: Controls Sidebar
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NoiseWall 4K")
                                .font(.system(size: 18, weight: .bold))
                            Text(L("app.subtitle", "Live Wallpaper Studio (Metal GPU)"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(L("btn.reset", "Reset")) {
                            settings.resetDefaults()
                        }
                        .font(.system(size: 11))
                        .buttonStyle(.bordered)
                    }

                    // Desktop Live Wallpaper Toggle + Performance Controls
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            DesktopWallpaperManager.shared.toggle()
                        } label: {
                            HStack {
                                Image(systemName: settings.isDesktopActive ? "desktopcomputer.trianglebadge.exclamationmark" : "desktopcomputer")
                                Text(settings.isDesktopActive
                                     ? L("btn.disable_live", "Disable Live Wallpaper")
                                     : L("btn.enable_live", "Set as Live Wallpaper"))
                                    .font(.system(size: 12.5, weight: .semibold))
                                Spacer()
                                Circle()
                                    .fill(settings.isDesktopActive ? Color.green : Color.gray.opacity(0.4))
                                    .frame(width: 8, height: 8)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity)
                            .background(
                                settings.isDesktopActive ? Color.green.opacity(0.18) : Color.accentColor.opacity(0.22),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(settings.isDesktopActive ? Color.green.opacity(0.5) : Color.accentColor.opacity(0.45), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 8) {
                            Text("Desktop FPS:")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Picker("", selection: $settings.desktopFPS) {
                                Text("15").tag(15)
                                Text("24").tag(24)
                                Text("30").tag(30)
                                Text("60").tag(60)
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack(spacing: 8) {
                            Text("Scale:")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Picker("", selection: $settings.desktopResolutionScale) {
                                Text("0.5×").tag(0.5)
                                Text("0.75×").tag(0.75)
                                Text("1.0×").tag(1.0)
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack(spacing: 12) {
                            Toggle(L("toggle.battery", "Pause on Low Power"), isOn: $settings.pauseOnBattery)
                                .font(.system(size: 10.5))
                            Toggle(L("toggle.fullscreen", "Pause in Fullscreen"), isOn: $settings.pauseOnFullscreen)
                                .font(.system(size: 10.5))
                        }
                    }

                    // Noise Type Grid
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("section.noise_type", "NOISE TYPE"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(NoiseType.allCases) { mode in
                                let selected = settings.noiseType == mode
                                Button {
                                    settings.noiseType = mode
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 5) {
                                            Image(systemName: mode.icon)
                                                .font(.system(size: 11.5))
                                            Text(mode.title)
                                                .font(.system(size: 12, weight: .semibold))
                                        }
                                        Text(mode.subtitle)
                                            .font(.system(size: 9.5))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(
                                        selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.2)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Color Palettes
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("section.palette", "PALETTE"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(ColorPalette.presets) { p in
                                    let active = settings.selectedPaletteID == p.id
                                    Button {
                                        settings.applyPalette(p)
                                    } label: {
                                        HStack(spacing: 0) {
                                            Rectangle().fill(p.bg).frame(width: 14, height: 24)
                                            Rectangle().fill(p.primary).frame(width: 12, height: 24)
                                            Rectangle().fill(p.accent).frame(width: 10, height: 24)
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(active ? Color.white : Color.white.opacity(0.18), lineWidth: active ? 2 : 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .help(p.name)
                                }
                            }
                        }

                        HStack(spacing: 12) {
                            ColorPicker("Background", selection: $settings.bgColor, supportsOpacity: false)
                            ColorPicker("Lines", selection: $settings.primaryColor, supportsOpacity: false)
                            ColorPicker("Accent", selection: $settings.accentColor, supportsOpacity: false)
                        }
                        .font(.system(size: 11))
                    }

                    // User Presets
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("section.presets", "USER PRESETS"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button(L("btn.save_preset", "Save Current")) {
                                showSavePreset.toggle()
                            }
                            .font(.system(size: 10.5))
                            .buttonStyle(.bordered)
                        }

                        if showSavePreset {
                            HStack(spacing: 6) {
                                TextField(L("placeholder.preset_name", "Preset name"), text: $newPresetName)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5))
                                Button(L("btn.save", "Save")) {
                                    settings.savePreset(name: newPresetName)
                                    newPresetName = ""
                                    showSavePreset = false
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }

                        if !settings.userPresets.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(settings.userPresets) { preset in
                                        HStack(spacing: 4) {
                                            Button(preset.name) {
                                                settings.applyState(preset.state)
                                            }
                                            .buttonStyle(.plain)
                                            .font(.system(size: 11, weight: .medium))

                                            Button {
                                                settings.deletePreset(id: preset.id)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 9))
                                                    .foregroundColor(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.primary.opacity(0.08), in: Capsule())
                                    }
                                }
                            }
                        }
                    }

                    // Parameters
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("section.params", "PARAMETERS"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)

                        SliderRow(title: "Scale", value: $settings.scale, range: 0.8...7.0, format: "%.2f")
                        SliderRow(title: "Line Density", value: $settings.density, range: 3.0...32.0, format: "%.0f")
                        SliderRow(title: "Line Width", value: $settings.lineWidth, range: 0.4...3.0, format: "%.2f")
                        SliderRow(title: "Warp Strength", value: $settings.warpStrength, range: 0.0...2.0, format: "%.2f")
                        if settings.noiseType != .topographic && settings.noiseType != .curl {
                            SliderRow(title: "Contour Overlay", value: $settings.contourOverlay, range: 0.0...1.0, format: "%.2f")
                        }
                        SliderRow(title: "Glow", value: $settings.glow, range: 0.0...1.5, format: "%.2f")
                        SliderRow(title: "Contrast", value: $settings.contrast, range: 0.5...2.5, format: "%.2f")
                        SliderRow(title: "Vignette", value: $settings.vignette, range: 0.0...0.85, format: "%.2f")
                        SliderRow(title: "Grain", value: $settings.grain, range: 0.0...0.08, format: "%.3f")
                        SliderRow(title: "Speed", value: $settings.speed, range: 0.1...3.0, format: "%.2f×")

                        HStack {
                            Text("Seed: \(Int(settings.seed))")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Random") {
                                settings.randomizeSeed()
                            }
                            .font(.system(size: 11))
                            .buttonStyle(.bordered)
                        }
                    }

                    // 4K Export Section
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("section.export", "4K EXPORT (3840×2160)"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)

                        HStack {
                            Text("Loop:")
                                .font(.system(size: 11.5))
                            Picker("", selection: $settings.loopDuration) {
                                Text("5s").tag(5.0)
                                Text("10s").tag(10.0)
                                Text("15s").tag(15.0)
                                Text("30s").tag(30.0)
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack {
                            Text("FPS:")
                                .font(.system(size: 11.5))
                            Picker("", selection: $settings.exportFPS) {
                                Text("30").tag(30)
                                Text("60").tag(60)
                            }
                            .pickerStyle(.segmented)

                            Toggle("HEVC", isOn: $settings.exportHEVC)
                                .font(.system(size: 11))
                        }

                        HStack(spacing: 8) {
                            Button {
                                startVideoExport()
                            } label: {
                                Label(isExporting ? "Rendering..." : "4K MP4 Video", systemImage: "film")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isExporting)

                            Button {
                                savePNG4K()
                            } label: {
                                Label("4K PNG", systemImage: "photo")
                            }
                            .buttonStyle(.bordered)
                            .disabled(isExporting)
                        }

                        Button {
                            applyStaticWallpaper()
                        } label: {
                            Label(L("btn.static_wallpaper", "Set Current Frame as Static Wallpaper"), systemImage: "sparkles.rectangle.stack")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isExporting)

                        if isExporting {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    ProgressView(value: exportProgress)
                                    Button(L("btn.cancel", "Cancel")) {
                                        cancelToken?.cancel()
                                    }
                                    .font(.system(size: 10.5))
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Text("Seamless loop: \(Int(exportProgress * 100))%")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                            }
                        }

                        if let msg = statusMessage {
                            Text(msg)
                                .font(.system(size: 11))
                                .foregroundColor(isErrorStatus ? .red : .green)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(16)
            }
            .frame(minWidth: 330, idealWidth: 350, maxWidth: 400)
            .background(Color(NSColor.windowBackgroundColor))
        }
        .frame(minWidth: 940, minHeight: 640)
    }

    private func savePNG4K() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "NoiseWall_\(settings.noiseType.rawValue)_4K.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isExporting = true
        statusMessage = nil
        Task {
            do {
                try await WallpaperExporter.shared.exportPNG4KAsync(settings: settings, url: url)
                isErrorStatus = false
                statusMessage = "Saved: \(url.lastPathComponent)"
            } catch {
                isErrorStatus = true
                statusMessage = "Error: \(error.localizedDescription)"
            }
            isExporting = false
        }
    }

    private func applyStaticWallpaper() {
        isExporting = true
        statusMessage = nil
        Task {
            do {
                let url = try await WallpaperExporter.shared.setAsStaticWallpaper4K(settings: settings)
                isErrorStatus = false
                statusMessage = "Wallpaper set: \(url.lastPathComponent)"
            } catch {
                isErrorStatus = true
                statusMessage = "Error: \(error.localizedDescription)"
            }
            isExporting = false
        }
    }

    private func startVideoExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "NoiseWall_\(settings.noiseType.rawValue)_\(Int(settings.loopDuration))s_4K.mp4"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let token = ExportCancelToken()
        cancelToken = token
        isExporting = true
        exportProgress = 0.0
        statusMessage = nil

        Task {
            do {
                let savedURL = try await WallpaperExporter.shared.exportVideo4KAsync(
                    settings: settings,
                    outputURL: url,
                    cancelToken: token,
                    progressHandler: { p in
                        Task { @MainActor in
                            exportProgress = p
                        }
                    }
                )
                isErrorStatus = false
                statusMessage = "Done! \(savedURL.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([savedURL])
            } catch is CancellationError {
                isErrorStatus = false
                statusMessage = "Export canceled."
            } catch {
                isErrorStatus = true
                statusMessage = "Error: \(error.localizedDescription)"
            }
            cancelToken = nil
            isExporting = false
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5))
                Spacer()
                Text(String(format: format, value))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
    }
}
