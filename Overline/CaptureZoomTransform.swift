import CoreGraphics

/// Zoom of the captured photo: the content layer is scaled about the stage centre, then moved by `offset`.
/// Selection works in unzoomed stage coordinates, so screen touches are mapped back with `contentPoint`.
nonisolated struct CaptureZoomTransform: Equatable {
    static let maximumScale: CGFloat = 4
    static let identity = CaptureZoomTransform(scale: 1, offset: .zero)

    var scale: CGFloat
    var offset: CGSize

    var isZoomed: Bool { scale > 1.001 }

    func contentPoint(fromScreen point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: size.width / 2 + (point.x - size.width / 2 - offset.width) / scale,
            y: size.height / 2 + (point.y - size.height / 2 - offset.height) / scale
        )
    }

    /// The transform that keeps `contentPoint` under `screenPoint` at `scale`, kept inside the stage.
    static func anchored(contentPoint: CGPoint, at screenPoint: CGPoint, scale: CGFloat, in size: CGSize) -> CaptureZoomTransform {
        let scale = min(max(scale, 1), maximumScale)
        let offset = CGSize(
            width: screenPoint.x - size.width / 2 - (contentPoint.x - size.width / 2) * scale,
            height: screenPoint.y - size.height / 2 - (contentPoint.y - size.height / 2) * scale
        )
        return CaptureZoomTransform(scale: scale, offset: offset).clamped(in: size)
    }

    /// The scaled photo always covers the stage: no empty band at any edge.
    func clamped(in size: CGSize) -> CaptureZoomTransform {
        guard isZoomed else { return .identity }
        let limitX = (scale - 1) * size.width / 2
        let limitY = (scale - 1) * size.height / 2
        return CaptureZoomTransform(
            scale: scale,
            offset: CGSize(
                width: min(max(offset.width, -limitX), limitX),
                height: min(max(offset.height, -limitY), limitY)
            )
        )
    }
}
