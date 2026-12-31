import SwiftUI
import simd

enum NoiseType: Int32, CaseIterable, Identifiable {
    case topographic = 0
    case domainWarp = 1
    case simplexFlow = 2
    case worley = 3
    case ridge = 4
    case curl = 5

    var id: Int32 { rawValue }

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

struct ColorPalette: Identifiable, Equatable {
    let id: String
    let name: String
    let bg: Color
    let primary: Color
    let accent: Color

    static let presets: [ColorPalette] = [
        ColorPalette(
            id: "obsidian_gold",
            name: "Obsidian Gold",
            bg: Color(red: 0.055, green: 0.058, blue: 0.048),
            primary: Color(red: 0.80, green: 0.67, blue: 0.30),
            accent: Color(red: 0.96, green: 0.85, blue: 0.45)
        ),
        ColorPalette(
            id: "midnight_cyan",
            name: "Midnight Cyan",
            bg: Color(red: 0.025, green: 0.045, blue: 0.075),
            primary: Color(red: 0.18, green: 0.72, blue: 0.94),
            accent: Color(red: 0.56, green: 0.91, blue: 1.00)
        ),
        ColorPalette(
            id: "emerald_void",
            name: "Emerald Void",
            bg: Color(red: 0.025, green: 0.062, blue: 0.048),
            primary: Color(red: 0.18, green: 0.78, blue: 0.56),
            accent: Color(red: 0.52, green: 0.95, blue: 0.76)
        ),
        ColorPalette(
            id: "crimson_carbon",
            name: "Crimson Carbon",
            bg: Color(red: 0.068, green: 0.030, blue: 0.038),
            primary: Color(red: 0.88, green: 0.24, blue: 0.35),
            accent: Color(red: 1.00, green: 0.52, blue: 0.56)
        ),
        ColorPalette(
            id: "arctic_silver",
            name: "Arctic Silver",
            bg: Color(red: 0.048, green: 0.052, blue: 0.062),
            primary: Color(red: 0.72, green: 0.76, blue: 0.82),
            accent: Color(red: 0.96, green: 0.97, blue: 1.00)
        ),
        ColorPalette(
            id: "sunset_copper",
            name: "Sunset Copper",
            bg: Color(red: 0.072, green: 0.040, blue: 0.028),
            primary: Color(red: 0.92, green: 0.52, blue: 0.24),
            accent: Color(red: 1.00, green: 0.78, blue: 0.44)
        ),
        ColorPalette(
            id: "amethyst_dusk",
            name: "Amethyst Dusk",
            bg: Color(red: 0.052, green: 0.030, blue: 0.078),
            primary: Color(red: 0.68, green: 0.44, blue: 0.94),
            accent: Color(red: 0.88, green: 0.70, blue: 1.00)
        )
    ]
}

// Keep memory layout identical to MSL ShaderUniforms (16-byte aligned)
struct ShaderUniforms {
    var resolution: SIMD2<Float>
    var phase: Float          // 0..2*PI for mathematically seamless loop
    var seed: Float

    var scale: Float
    var density: Float        // contour bands / frequency multiplier
    var lineWidth: Float      // line thickness multiplier
    var warpStrength: Float

    var glow: Float
    var contrast: Float
    var vignette: Float
    var grain: Float

    var noiseType: Int32
    var contourOverlay: Float // 0..1 optional contour overlay on any noise
    var padding0: Float = 0
    var padding1: Float = 0

    var bgColor: SIMD4<Float>
    var primaryColor: SIMD4<Float>
    var accentColor: SIMD4<Float>
}

extension Color {
    func toSIMD4() -> SIMD4<Float> {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.white
        return SIMD4<Float>(
            Float(nsColor.redComponent),
            Float(nsColor.greenComponent),
            Float(nsColor.blueComponent),
            1.0
        )
    }
}

final class WallSettings: ObservableObject {
    @Published var noiseType: NoiseType = .topographic
    @Published var selectedPaletteID: String = "obsidian_gold"
    @Published var bgColor: Color = ColorPalette.presets[0].bg
    @Published var primaryColor: Color = ColorPalette.presets[0].primary
    @Published var accentColor: Color = ColorPalette.presets[0].accent

    @Published var scale: Double = 2.6
    @Published var density: Double = 14.0
    @Published var lineWidth: Double = 1.05
    @Published var warpStrength: Double = 0.75
    @Published var glow: Double = 0.55
    @Published var contrast: Double = 1.15
    @Published var vignette: Double = 0.35
    @Published var grain: Double = 0.025
    @Published var contourOverlay: Double = 0.65

    @Published var speed: Double = 1.0
    @Published var loopDuration: Double = 15.0
    @Published var seed: Double = 42.0
    @Published var isPaused: Bool = false

    @Published var exportFPS: Int = 30
    @Published var exportHEVC: Bool = false
    @Published var isDesktopActive: Bool = false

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

    func makeUniforms(resolution: SIMD2<Float>, phase: Float) -> ShaderUniforms {
        ShaderUniforms(
            resolution: resolution,
            phase: phase,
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
            bgColor: bgColor.toSIMD4(),
            primaryColor: primaryColor.toSIMD4(),
            accentColor: accentColor.toSIMD4()
        )
    }
}
