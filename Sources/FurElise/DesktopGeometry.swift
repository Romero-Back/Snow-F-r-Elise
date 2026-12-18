import CoreGraphics

struct DesktopMove {
    let origin: CGPoint
    let start: CGPoint

    func destination(for point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x - start.x, y: origin.y + point.y - start.y)
    }

    static func anchorOffset(at point: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: min(point.x - frame.minX, frame.width),
                y: min(frame.maxY - point.y, frame.height))
    }
}

enum DockGeometry: Equatable { case hidden, unsupportedSide, bottom }

func classifyDock(_ frame: CGRect, screens: [CGRect]) -> DockGeometry {
    let side = frame.height > frame.width
    let isVisible = screens.contains {
        let intersection = $0.intersection(frame)
        return !intersection.isNull && (side ? intersection.width : intersection.height) > 5
    }
    guard isVisible else { return .hidden }
    return side ? .unsupportedSide : .bottom
}
