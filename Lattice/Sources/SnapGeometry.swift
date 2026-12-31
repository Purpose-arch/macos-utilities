import CoreGraphics
import Foundation

enum SnapAction: String, CaseIterable, Equatable {
    case full
    case minimize
    case left
    case right
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case leftThird
    case centerThird
    case rightThird
    case leftTwoThirds
    case rightTwoThirds
    case center
    case nextDisplay
    case prevDisplay

    var symbol: String {
        switch self {
        case .full: return "arrow.up.left.and.arrow.down.right"
        case .minimize: return "minus.circle.fill"
        case .left: return "rectangle.lefthalf.filled"
        case .right: return "rectangle.righthalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .leftThird: return "rectangle.split.3x1.fill"
        case .centerThird: return "rectangle.center.inset.filled"
        case .rightThird: return "rectangle.split.3x1"
        case .leftTwoThirds: return "rectangle.leadingthird.inset.filled"
        case .rightTwoThirds: return "rectangle.trailingthird.inset.filled"
        case .center: return "rectangle.inset.filled"
        case .nextDisplay: return "display.and.arrow.down"
        case .prevDisplay: return "display"
        }
    }

    var menuTitleKey: String {
        switch self {
        case .full: return "action.full"
        case .minimize: return "action.minimize"
        case .left: return "action.left"
        case .right: return "action.right"
        case .topLeft: return "action.top_left"
        case .topRight: return "action.top_right"
        case .bottomLeft: return "action.bottom_left"
        case .bottomRight: return "action.bottom_right"
        case .leftThird: return "action.left_third"
        case .centerThird: return "action.center_third"
        case .rightThird: return "action.right_third"
        case .leftTwoThirds: return "action.left_two_thirds"
        case .rightTwoThirds: return "action.right_two_thirds"
        case .center: return "action.center"
        case .nextDisplay: return "action.next_display"
        case .prevDisplay: return "action.prev_display"
        }
    }

    /// Maps swipe vector (dx, dy) in standard screen math coordinates (+x right, +y up) to an 8-way snap action.
    static func actionFor(dx: Double, dy: Double) -> SnapAction {
        let deg = atan2(dy, dx) * 180.0 / .pi
        switch deg {
        case 67.5..<112.5: return .full
        case -112.5..<(-67.5): return .minimize
        case -22.5..<22.5: return .right
        case 22.5..<67.5: return .topRight
        case 112.5..<157.5: return .topLeft
        case -67.5..<(-22.5): return .bottomRight
        case -157.5..<(-112.5): return .bottomLeft
        default: return .left
        }
    }

    func targetRect(in visible: CGRect) -> CGRect {
        let w = visible.width
        let h = visible.height
        let x = visible.origin.x
        let y = visible.origin.y
        switch self {
        case .full, .nextDisplay, .prevDisplay:
            return visible
        case .minimize:
            return CGRect(x: x + w * 0.35, y: y + 8, width: w * 0.3, height: 48)
        case .left:
            return CGRect(x: x, y: y, width: w / 2, height: h)
        case .right:
            return CGRect(x: x + w / 2, y: y, width: w / 2, height: h)
        case .topLeft:
            return CGRect(x: x, y: y + h / 2, width: w / 2, height: h / 2)
        case .topRight:
            return CGRect(x: x + w / 2, y: y + h / 2, width: w / 2, height: h / 2)
        case .bottomLeft:
            return CGRect(x: x, y: y, width: w / 2, height: h / 2)
        case .bottomRight:
            return CGRect(x: x + w / 2, y: y, width: w / 2, height: h / 2)
        case .leftThird:
            return CGRect(x: x, y: y, width: w / 3, height: h)
        case .centerThird:
            return CGRect(x: x + w / 3, y: y, width: w / 3, height: h)
        case .rightThird:
            return CGRect(x: x + (w * 2) / 3, y: y, width: w / 3, height: h)
        case .leftTwoThirds:
            return CGRect(x: x, y: y, width: (w * 2) / 3, height: h)
        case .rightTwoThirds:
            return CGRect(x: x + w / 3, y: y, width: (w * 2) / 3, height: h)
        case .center:
            let cw = w * 0.76
            let ch = h * 0.82
            return CGRect(x: x + (w - cw) / 2, y: y + (h - ch) / 2, width: cw, height: ch)
        }
    }
}
