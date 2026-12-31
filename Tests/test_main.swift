import Foundation
import CoreGraphics

@main
struct TestRunner {
    static var failures = 0

    static func check(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            failures += 1
        }
    }

    static func checkRect(_ a: CGRect, _ b: CGRect, _ message: String, tol: CGFloat = 0.01) {
        let ok = abs(a.origin.x - b.origin.x) <= tol
            && abs(a.origin.y - b.origin.y) <= tol
            && abs(a.width - b.width) <= tol
            && abs(a.height - b.height) <= tol
        if !ok {
            print("FAIL: \(message) — got \(a), expected \(b)")
            failures += 1
        }
    }

    static func main() {
        // MARK: - SwipeSnap Geometry Tests
        check(SnapAction.actionFor(dx: 0, dy: 100) == .full, "Swipe up -> full")
        check(SnapAction.actionFor(dx: 0, dy: -100) == .minimize, "Swipe down -> minimize")
        check(SnapAction.actionFor(dx: 100, dy: 0) == .right, "Swipe right -> right")
        check(SnapAction.actionFor(dx: -100, dy: 0) == .left, "Swipe left -> left")
        check(SnapAction.actionFor(dx: 100, dy: 100) == .topRight, "Swipe up-right -> topRight")
        check(SnapAction.actionFor(dx: -100, dy: 100) == .topLeft, "Swipe up-left -> topLeft")
        check(SnapAction.actionFor(dx: 100, dy: -100) == .bottomRight, "Swipe down-right -> bottomRight")
        check(SnapAction.actionFor(dx: -100, dy: -100) == .bottomLeft, "Swipe down-left -> bottomLeft")

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        checkRect(SnapAction.left.targetRect(in: screen), CGRect(x: 0, y: 0, width: 720, height: 900), "left half")
        checkRect(SnapAction.right.targetRect(in: screen), CGRect(x: 720, y: 0, width: 720, height: 900), "right half")
        checkRect(SnapAction.topLeft.targetRect(in: screen), CGRect(x: 0, y: 450, width: 720, height: 450), "top-left quarter")
        checkRect(SnapAction.bottomRight.targetRect(in: screen), CGRect(x: 720, y: 0, width: 720, height: 450), "bottom-right quarter")
        checkRect(SnapAction.leftThird.targetRect(in: screen), CGRect(x: 0, y: 0, width: 480, height: 900), "left third")
        checkRect(SnapAction.centerThird.targetRect(in: screen), CGRect(x: 480, y: 0, width: 480, height: 900), "center third")
        checkRect(SnapAction.rightThird.targetRect(in: screen), CGRect(x: 960, y: 0, width: 480, height: 900), "right third")
        checkRect(SnapAction.leftTwoThirds.targetRect(in: screen), CGRect(x: 0, y: 0, width: 960, height: 900), "left two-thirds")
        checkRect(SnapAction.rightTwoThirds.targetRect(in: screen), CGRect(x: 480, y: 0, width: 960, height: 900), "right two-thirds")
        checkRect(SnapAction.full.targetRect(in: screen), screen, "full")

        let centered = SnapAction.center.targetRect(in: screen)
        check(abs(centered.midX - screen.midX) < 0.01 && abs(centered.midY - screen.midY) < 0.01, "center rect centered")

        // MARK: - NoiseWall ShaderUniforms Layout Tests (must match MSL struct)
        check(MemoryLayout<ShaderUniforms>.stride == 112, "ShaderUniforms stride == 112 (got \(MemoryLayout<ShaderUniforms>.stride))")
        check(MemoryLayout<ShaderUniforms>.stride % 16 == 0, "ShaderUniforms stride aligned to 16 bytes")
        check(MemoryLayout<ShaderUniforms>.offset(of: \.resolution) == 0, "resolution offset 0")
        check(MemoryLayout<ShaderUniforms>.offset(of: \.scale) == 16, "scale offset 16")
        check(MemoryLayout<ShaderUniforms>.offset(of: \.glow) == 32, "glow offset 32")
        check(MemoryLayout<ShaderUniforms>.offset(of: \.noiseType) == 48, "noiseType offset 48")
        check(MemoryLayout<ShaderUniforms>.offset(of: \.bgColor) == 64, "bgColor offset 64")
        check(MemoryLayout<ShaderUniforms>.offset(of: \.primaryColor) == 80, "primaryColor offset 80")
        check(MemoryLayout<ShaderUniforms>.offset(of: \.accentColor) == 96, "accentColor offset 96")

        // MARK: - SavedWallState Codable Round-Trip Test
        let state = SavedWallState(
            noiseType: .worley,
            selectedPaletteID: "midnight_cyan",
            bgColor: RGBColor(r: 0.1, g: 0.2, b: 0.3),
            primaryColor: RGBColor(r: 0.4, g: 0.5, b: 0.6),
            accentColor: RGBColor(r: 0.7, g: 0.8, b: 0.9),
            scale: 3.1,
            density: 18.0,
            lineWidth: 1.2,
            warpStrength: 0.8,
            glow: 0.6,
            contrast: 1.3,
            vignette: 0.4,
            grain: 0.03,
            contourOverlay: 0.5,
            speed: 1.5,
            loopDuration: 10.0,
            seed: 123.0,
            exportFPS: 60,
            exportHEVC: true,
            desktopFPS: 24,
            desktopResolutionScale: 0.75,
            pauseOnBattery: true,
            pauseOnFullscreen: false
        )
        do {
            let data = try JSONEncoder().encode(state)
            let decoded = try JSONDecoder().decode(SavedWallState.self, from: data)
            check(decoded == state, "SavedWallState JSON round-trip equality")
        } catch {
            check(false, "SavedWallState Codable threw: \(error)")
        }

        if failures == 0 {
            print("ALL TESTS PASSED")
            exit(0)
        } else {
            print("\(failures) TEST(S) FAILED")
            exit(1)
        }
    }
}
