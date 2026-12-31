import SwiftUI
import simd
import os
import ServiceManagement

enum NoiseType: Int32, CaseIterable, Identifiable, Codable {
    case topographic = 0
    case domainWarp = 1
    case simplexFlow = 2
    case worley = 3
    case ridge = 4
    case curl = 5

    var id: Int32 { rawValue }

    var fragmentName: String {
        switch self {
        case .topographic: return "fragmentTopographic"
        case .domainWarp: return "fragmentDomainWarp"
        case .simplexFlow: return "fragmentGyroid"
        case .worley: return "fragmentVoronoi"
        case .ridge: return "fragmentRidge"
        case .curl: return "fragmentTurbulence"
        }
    }

    var title: String {
        switch self {
        case .topographic: return "Topographic"
        case .domainWarp: return "Liquid Silk"
        case .simplexFlow: return "Gyroid Flow"
        case .worley: return "Voronoi Cells"
        case .ridge: return "Tectonic Ridge"
        case .curl: return "Turbulence"
        }
    }

    var subtitle: String {
        switch self {
        case .topographic: return "Sharp isoline contours"
        case .domainWarp: return "Smooth warped waves"
        case .simplexFlow: return "Soft volumetric ribbons"
        case .worley: return "Voronoi cells & caustics"
        case .ridge: return "Crystalline molten veins"
        case .curl: return "Swirling fluid threads"
        }
    }

    var icon: String {
        switch self {
        case .topographic: return "circle.dotted.circle"
        case .domainWarp: return "water.waves"
        case .simplexFlow: return "cloud"
        case .worley: return "hexagon"
        case .ridge: return "mountain.2"
        case .curl: return "tornado"
        }
    }
}

struct RGBColor: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.r = Double(ns.redComponent)
        self.g = Double(ns.greenComponent)
        self.b = Double(ns.blueComponent)
    }

    var swiftUIColor: Color { Color(red: r, green: g, blue: b) }
    var simd4: SIMD4<Float> { SIMD4<Float>(Float(r), Float(g), Float(b), 1.0) }
}

struct ColorPalette: Identifiable, Equatable {
    let id: String
    let name: String
    let bg: Color
    let primary: Color
    let accent: Color

    static let presets: [ColorPalette] = [
        ColorPalette(id: "obsidian_gold", name: "Obsidian Gold",
                     bg: Color(red: 0.055, green: 0.058, blue: 0.048),
                     primary: Color(red: 0.80, green: 0.67, blue: 0.30),
                     accent: Color(red: 0.96, green: 0.85, blue: 0.45)),
        ColorPalette(id: "midnight_cyan", name: "Midnight Cyan",
                     bg: Color(red: 0.025, green: 0.045, blue: 0.075),
                     primary: Color(red: 0.18, green: 0.72, blue: 0.94),
                     accent: Color(red: 0.56, green: 0.91, blue: 1.00)),
        ColorPalette(id: "emerald_void", name: "Emerald Void",
                     bg: Color(red: 0.025, green: 0.062, blue: 0.048),
                     primary: Color(red: 0.18, green: 0.78, blue: 0.56),
                     accent: Color(red: 0.52, green: 0.95, blue: 0.76)),
        ColorPalette(id: "crimson_carbon", name: "Crimson Carbon",
                     bg: Color(red: 0.068, green: 0.030, blue: 0.038),
                     primary: Color(red: 0.88, green: 0.24, blue: 0.35),
                     accent: Color(red: 1.00, green: 0.52, blue: 0.56)),
        ColorPalette(id: "arctic_silver", name: "Arctic Silver",
                     bg: Color(red: 0.048, green: 0.052, blue: 0.062),
                     primary: Color(red: 0.72, green: 0.76, blue: 0.82),
                     accent: Color(red: 0.96, green: 0.97, blue: 1.00)),
        ColorPalette(id: "sunset_copper", name: "Sunset Copper",
                     bg: Color(red: 0.072, green: 0.040, blue: 0.028),
                     primary: Color(red: 0.92, green: 0.52, blue: 0.24),
                     accent: Color(red: 1.00, green: 0.78, blue: 0.44)),
        ColorPalette(id: "amethyst_dusk", name: "Amethyst Dusk",
                     bg: Color(red: 0.052, green: 0.030, blue: 0.078),
                     primary: Color(red: 0.68, green: 0.44, blue: 0.94),
                     accent: Color(red: 0.88, green: 0.70, blue: 1.00))
    ]
}

// Keep memory layout identical to MSL ShaderUniforms (16-byte aligned, 112 bytes stride).
struct ShaderUniforms {
    var resolution: SIMD2<Float>
    var phase: Float
    var seed: Float

    var scale: Float
    var density: Float
    var lineWidth: Float
    var warpStrength: Float

    var glow: Float
    var contrast: Float
    var vignette: Float
    var grain: Float

    var noiseType: Int32
    var contourOverlay: Float
    var padding0: Float = 0
    var padding1: Float = 0

    var bgColor: SIMD4<Float>
    var primaryColor: SIMD4<Float>
    var accentColor: SIMD4<Float>
}

struct RenderSnapshot {
    var uniforms: ShaderUniforms
    var noiseType: NoiseType
    var speed: Double
    var loopDuration: Double
    var isPaused: Bool
}

struct SavedWallState: Codable, Equatable {
    var noiseType: NoiseType
    var selectedPaletteID: String
    var bgColor: RGBColor
    var primaryColor: RGBColor
    var accentColor: RGBColor
    var scale: Double
    var density: Double
    var lineWidth: Double
    var warpStrength: Double
    var glow: Double
    var contrast: Double
    var vignette: Double
    var grain: Double
    var contourOverlay: Double
    var speed: Double
    var loopDuration: Double
    var seed: Double
    var exportFPS: Int
    var exportHEVC: Bool
    var desktopFPS: Int
    var desktopResolutionScale: Double
    var pauseOnBattery: Bool
    var pauseOnFullscreen: Bool
}

struct WallPreset: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var state: SavedWallState
}

final class WallSettings: ObservableObject {
    private static let stateKey = "noisewall.savedState.v1"
    private static let presetsKey = "noisewall.userPresets.v1"

    @Published var noiseType: NoiseType = .topographic { didSet { sync() } }
    @Published var selectedPaletteID: String = "obsidian_gold" { didSet { sync() } }
    @Published var bgColor: Color = ColorPalette.presets[0].bg { didSet { sync() } }
    @Published var primaryColor: Color = ColorPalette.presets[0].primary { didSet { sync() } }
    @Published var accentColor: Color = ColorPalette.presets[0].accent { didSet { sync() } }

    @Published var scale: Double = 2.6 { didSet { sync() } }
    @Published var density: Double = 14.0 { didSet { sync() } }
    @Published var lineWidth: Double = 1.05 { didSet { sync() } }
    @Published var warpStrength: Double = 0.75 { didSet { sync() } }
    @Published var glow: Double = 0.55 { didSet { sync() } }
    @Published var contrast: Double = 1.15 { didSet { sync() } }
    @Published var vignette: Double = 0.35 { didSet { sync() } }
    @Published var grain: Double = 0.025 { didSet { sync() } }
    @Published var contourOverlay: Double = 0.65 { didSet { sync() } }

    @Published var speed: Double = 1.0 { didSet { sync() } }
    @Published var loopDuration: Double = 15.0 { didSet { sync() } }
    @Published var seed: Double = 42.0 { didSet { sync() } }
    @Published var isPaused: Bool = false { didSet { syncSnapshotOnly() } }

    @Published var exportFPS: Int = 30 { didSet { scheduleSave() } }
    @Published var exportHEVC: Bool = false { didSet { scheduleSave() } }
    @Published var desktopFPS: Int = 30 { didSet { scheduleSave(); onDesktopConfigChanged?() } }
    @Published var desktopResolutionScale: Double = 1.0 { didSet { scheduleSave(); onDesktopConfigChanged?() } }
    @Published var pauseOnBattery: Bool = true { didSet { scheduleSave(); onDesktopConfigChanged?() } }
    @Published var pauseOnFullscreen: Bool = true { didSet { scheduleSave(); onDesktopConfigChanged?() } }
    @Published var isDesktopActive: Bool = false
    @Published var userPresets: [WallPreset] = []

    var onDesktopConfigChanged: (() -> Void)?

    private var isBootstrapping = true
    private var saveWorkItem: DispatchWorkItem?
    private let snapshotLock: OSAllocatedUnfairLock<RenderSnapshot>
    private let phaseLock = OSAllocatedUnfairLock<Float>(initialState: 0.0)

    init() {
        let initialUniforms = ShaderUniforms(
            resolution: SIMD2<Float>(1, 1),
            phase: 0,
            seed: 42,
            scale: 2.6,
            density: 14.0,
            lineWidth: 1.05,
            warpStrength: 0.75,
            glow: 0.55,
            contrast: 1.15,
            vignette: 0.35,
            grain: 0.025,
            noiseType: 0,
            contourOverlay: 0.65,
            bgColor: RGBColor(ColorPalette.presets[0].bg).simd4,
            primaryColor: RGBColor(ColorPalette.presets[0].primary).simd4,
            accentColor: RGBColor(ColorPalette.presets[0].accent).simd4
        )
        self.snapshotLock = OSAllocatedUnfairLock(initialState: RenderSnapshot(
            uniforms: initialUniforms,
            noiseType: .topographic,
            speed: 1.0,
            loopDuration: 15.0,
            isPaused: false
        ))
        loadPersisted()
        isBootstrapping = false
        syncSnapshotOnly()
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("NoiseWall LaunchAtLogin error: %@", error.localizedDescription)
            }
        }
    }

    func updateRenderedPhase(_ phase: Float) {
        phaseLock.withLock { $0 = phase }
    }

    func currentPhase() -> Float {
        phaseLock.withLock { $0 }
    }

    /// Thread-safe cached snapshot read by MTKView render thread without touching SwiftUI or AppKit.
    func readSnapshot() -> RenderSnapshot {
        snapshotLock.withLock { $0 }
    }

    private func sync() {
        syncSnapshotOnly()
        scheduleSave()
    }

    private func syncSnapshotOnly() {
        guard !isBootstrapping else { return }
        let uniforms = ShaderUniforms(
            resolution: SIMD2<Float>(1, 1),
            phase: currentPhase(),
            seed: Float(seed),
            scale: Float(scale),
            density: Float(density),
            lineWidth: Float(lineWidth),
            warpStrength: Float(warpStrength),
            glow: Float(glow),
            contrast: Float(contrast),
            vignette: Float(vignette),
            grain: Float(grain),
            noiseType: noiseType.rawValue,
            contourOverlay: Float(contourOverlay),
            bgColor: RGBColor(bgColor).simd4,
            primaryColor: RGBColor(primaryColor).simd4,
            accentColor: RGBColor(accentColor).simd4
        )
        let snap = RenderSnapshot(
            uniforms: uniforms,
            noiseType: noiseType,
            speed: speed,
            loopDuration: loopDuration,
            isPaused: isPaused
        )
        snapshotLock.withLock { $0 = snap }
    }

    private func scheduleSave() {
        guard !isBootstrapping else { return }
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.persistState()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    func exportState() -> SavedWallState {
        SavedWallState(
            noiseType: noiseType,
            selectedPaletteID: selectedPaletteID,
            bgColor: RGBColor(bgColor),
            primaryColor: RGBColor(primaryColor),
            accentColor: RGBColor(accentColor),
            scale: scale,
            density: density,
            lineWidth: lineWidth,
            warpStrength: warpStrength,
            glow: glow,
            contrast: contrast,
            vignette: vignette,
            grain: grain,
            contourOverlay: contourOverlay,
            speed: speed,
            loopDuration: loopDuration,
            seed: seed,
            exportFPS: exportFPS,
            exportHEVC: exportHEVC,
            desktopFPS: desktopFPS,
            desktopResolutionScale: desktopResolutionScale,
            pauseOnBattery: pauseOnBattery,
            pauseOnFullscreen: pauseOnFullscreen
        )
    }

    func applyState(_ state: SavedWallState) {
        let prev = isBootstrapping
        isBootstrapping = true
        noiseType = state.noiseType
        selectedPaletteID = state.selectedPaletteID
        bgColor = state.bgColor.swiftUIColor
        primaryColor = state.primaryColor.swiftUIColor
        accentColor = state.accentColor.swiftUIColor
        scale = state.scale
        density = state.density
        lineWidth = state.lineWidth
        warpStrength = state.warpStrength
        glow = state.glow
        contrast = state.contrast
        vignette = state.vignette
        grain = state.grain
        contourOverlay = state.contourOverlay
        speed = state.speed
        loopDuration = state.loopDuration
        seed = state.seed
        exportFPS = state.exportFPS
        exportHEVC = state.exportHEVC
        desktopFPS = state.desktopFPS
        desktopResolutionScale = state.desktopResolutionScale
        pauseOnBattery = state.pauseOnBattery
        pauseOnFullscreen = state.pauseOnFullscreen
        isBootstrapping = prev
        sync()
        onDesktopConfigChanged?()
    }

    func savePreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = WallPreset(name: trimmed, state: exportState())
        userPresets.append(preset)
        persistPresets()
    }

    func deletePreset(id: UUID) {
        userPresets.removeAll { $0.id == id }
        persistPresets()
    }

    private func persistState() {
        if let data = try? JSONEncoder().encode(exportState()) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(userPresets) {
            UserDefaults.standard.set(data, forKey: Self.presetsKey)
        }
    }

    private func loadPersisted() {
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let state = try? JSONDecoder().decode(SavedWallState.self, from: data) {
            applyState(state)
        }
        if let data = UserDefaults.standard.data(forKey: Self.presetsKey),
           let presets = try? JSONDecoder().decode([WallPreset].self, from: data) {
            userPresets = presets
        }
    }

    func applyPalette(_ palette: ColorPalette) {
        selectedPaletteID = palette.id
        bgColor = palette.bg
        primaryColor = palette.primary
        accentColor = palette.accent
    }

    func randomizeSeed() {
        seed = Double(Int.random(in: 1...9999))
    }

    func resetDefaults() {
        noiseType = .topographic
        applyPalette(ColorPalette.presets[0])
        scale = 2.6
        density = 14.0
        lineWidth = 1.05
        warpStrength = 0.75
        glow = 0.55
        contrast = 1.15
        vignette = 0.35
        grain = 0.025
        contourOverlay = 0.65
        speed = 1.0
        loopDuration = 15.0
        seed = 42.0
    }
}
