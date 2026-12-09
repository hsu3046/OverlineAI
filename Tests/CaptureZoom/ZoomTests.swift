import CoreGraphics
import Foundation

@main
struct ZoomTests {
    static func require(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }

    static func close(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 }

    static func main() {
        let size = CGSize(width: 300, height: 400)
        // Unzoomed: screen and stage coordinates are the same.
        require(close(CaptureZoomTransform.identity.contentPoint(fromScreen: CGPoint(x: 12, y: 34), in: size), CGPoint(x: 12, y: 34)), "identity moved a touch")

        // The pinched photo point stays under the fingers.
        let anchor = CGPoint(x: 220, y: 90)
        let zoomed = CaptureZoomTransform.anchored(contentPoint: anchor, at: anchor, scale: 2, in: size)
        require(close(zoomed.contentPoint(fromScreen: anchor, in: size), anchor), "pinch point drifted: \(zoomed)")
        // Everything else maps back through the scale: 10 screen points are 5 photo points at 2x.
        require(close(zoomed.contentPoint(fromScreen: CGPoint(x: 230, y: 90), in: size), CGPoint(x: 225, y: 90)), "stroke not mapped back through zoom")

        // Moving the fingers moves the photo, but never past its edge.
        let dragged = CaptureZoomTransform.anchored(contentPoint: anchor, at: CGPoint(x: 2000, y: -2000), scale: 2, in: size)
        require(dragged.offset == CGSize(width: 150, height: -200), "photo moved past its edge: \(dragged.offset)")
        // Pushed right and up: the photo's left and bottom edges meet the stage's.
        require(close(dragged.contentPoint(fromScreen: CGPoint(x: 0, y: 400), in: size), CGPoint(x: 0, y: 400)), "photo edge not on the stage edge")

        // Scale stays between the whole page and 4x; zooming out to 1x recentres.
        require(CaptureZoomTransform.anchored(contentPoint: anchor, at: anchor, scale: 9, in: size).scale == CaptureZoomTransform.maximumScale, "zoom beyond 4x")
        require(CaptureZoomTransform.anchored(contentPoint: anchor, at: CGPoint(x: 10, y: 10), scale: 0.5, in: size) == .identity, "zoomed out past the whole page")
        print("PASS capture zoom: pinch anchor kept, strokes mapped back, photo kept on the stage, 1x–4x")
    }
}
