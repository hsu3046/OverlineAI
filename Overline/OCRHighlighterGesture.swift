import CoreGraphics

nonisolated enum OCRHighlighterGesture {
    static func canBegin(from start: CGPoint, to end: CGPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) >= 14
    }

    static func isValidLine(bounds: CGRect, pathLength: CGFloat) -> Bool {
        let majorLength = max(bounds.width, bounds.height)
        let minorLength = min(bounds.width, bounds.height)
        // The same threshold applies to horizontal underlines and vertical strokes.
        return majorLength >= 54 && pathLength >= 54 && majorLength >= max(minorLength * 1.12, 1)
    }

    /// Width of the drawn highlighter ink, in stage points.
    static let penWidth: CGFloat = 17

    /// The area the ink covers: the stroke's centre line grown by half the pen on every side.
    static func inkBounds(of centerBounds: CGRect) -> CGRect {
        centerBounds.insetBy(dx: -penWidth / 2, dy: -penWidth / 2)
    }

    /// A box or circle drawn around text, as opposed to an underline.
    ///
    /// Sizes are measured on the ink, not the centre line, so a tight box around a single line
    /// (whose centre lines nearly touch) still counts. Instead of an aspect-ratio limit, the stroke
    /// must go round: its direction turns through most of a full circle. Underlines scrubbed back
    /// and forth turn one way and then the other, so their turns cancel out.
    static func isRegion(points: [CGPoint]) -> Bool {
        guard points.count >= 8 else { return false }
        let ink = inkBounds(of: bounds(of: points))
        guard max(ink.width, ink.height) >= 54, min(ink.width, ink.height) >= 28 else { return false }
        return abs(turning(of: points)) >= .pi * 1.4
    }

    /// Total signed change of direction along the stroke, in radians (about ±2π for one loop).
    static func turning(of points: [CGPoint]) -> CGFloat {
        // Hand jitter between nearby samples is not a turn: measure direction over steps of a few points.
        var anchors: [CGPoint] = []
        for point in points {
            if let last = anchors.last, hypot(point.x - last.x, point.y - last.y) < 6 { continue }
            anchors.append(point)
        }
        guard anchors.count >= 3 else { return 0 }
        var total: CGFloat = 0
        var previous = atan2(anchors[1].y - anchors[0].y, anchors[1].x - anchors[0].x)
        for index in 2..<anchors.count {
            let direction = atan2(anchors[index].y - anchors[index - 1].y, anchors[index].x - anchors[index - 1].x)
            var delta = direction - previous
            while delta > .pi { delta -= 2 * .pi }
            while delta <= -.pi { delta += 2 * .pi }
            total += delta
            previous = direction
        }
        return total
    }

    private static func bounds(of points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return .null }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
