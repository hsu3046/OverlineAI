import SwiftUI
import UIKit

/// The capture stage's touch surface: one finger draws, two fingers zoom and move the photo,
/// a double tap returns to the whole page. A second finger cancels the stroke it interrupts.
struct CaptureTouchSurface: UIViewRepresentable {
    var canZoom: Bool
    var zoom: CaptureZoomTransform
    var onDrawChanged: (_ start: CGPoint, _ location: CGPoint) -> Void
    var onDrawEnded: () -> Void
    var onDrawCancelled: () -> Void
    var onZoomChanged: (CaptureZoomTransform) -> Void
    var onZoomReset: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let draw = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.draw(_:)))
        draw.maximumNumberOfTouches = 1
        draw.delegate = context.coordinator
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.transform(_:)))
        pinch.delegate = context.coordinator
        let move = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.transform(_:)))
        move.minimumNumberOfTouches = 2
        move.delegate = context.coordinator
        let reset = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.reset(_:)))
        reset.numberOfTapsRequired = 2
        reset.delegate = context.coordinator

        [draw, pinch, move, reset].forEach(view.addGestureRecognizer)
        context.coordinator.draw = draw
        context.coordinator.pinch = pinch
        context.coordinator.move = move
        context.coordinator.reset = reset
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: CaptureTouchSurface
        weak var draw: UIPanGestureRecognizer?
        weak var pinch: UIPinchGestureRecognizer?
        weak var move: UIPanGestureRecognizer?
        weak var reset: UITapGestureRecognizer?
        private var drawStart: CGPoint?
        private var zoomStart: (transform: CaptureZoomTransform, contentPoint: CGPoint, pinchScale: CGFloat)?

        init(parent: CaptureTouchSurface) {
            self.parent = parent
        }

        @objc func draw(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                let location = recognizer.location(in: view)
                let translation = recognizer.translation(in: view)
                let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                drawStart = start
                parent.onDrawChanged(start, location)
            case .changed:
                guard let drawStart else { return }
                parent.onDrawChanged(drawStart, recognizer.location(in: view))
            case .ended:
                guard drawStart != nil else { return }
                drawStart = nil
                parent.onDrawEnded()
            case .cancelled, .failed:
                guard drawStart != nil else { return }
                drawStart = nil
                parent.onDrawCancelled()
            default:
                break
            }
        }

        /// Pinch and two-finger move share one session: the photo point first under the fingers
        /// stays under their centre while the pinch sets the scale. Each finger change restarts it.
        @objc func transform(_ recognizer: UIGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let size = view.bounds.size
            switch recognizer.state {
            case .began:
                cancelStroke()
                restartZoomSession(in: view)
            case .changed:
                guard let zoomStart, recognizer.numberOfTouches >= 2 else {
                    restartZoomSession(in: view)
                    return
                }
                let pinchScale = isActive(pinch) ? pinch?.scale ?? 1 : 1
                let scale = zoomStart.transform.scale * pinchScale / max(zoomStart.pinchScale, 0.01)
                parent.onZoomChanged(.anchored(
                    contentPoint: zoomStart.contentPoint,
                    at: recognizer.location(in: view),
                    scale: scale,
                    in: size
                ))
            case .ended, .cancelled, .failed:
                if isActive(pinch) || isActive(move) {
                    restartZoomSession(in: view)
                } else {
                    zoomStart = nil
                }
            default:
                break
            }
        }

        @objc func reset(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, parent.zoom.isZoomed else { return }
            parent.onZoomReset()
        }

        private func restartZoomSession(in view: UIView) {
            let centre = (isActive(pinch) ? pinch : move)?.location(in: view) ?? .zero
            zoomStart = (
                parent.zoom,
                parent.zoom.contentPoint(fromScreen: centre, in: view.bounds.size),
                isActive(pinch) ? pinch?.scale ?? 1 : 1
            )
        }

        private func isActive(_ recognizer: UIGestureRecognizer?) -> Bool {
            guard let recognizer else { return false }
            return recognizer.state == .began || recognizer.state == .changed
        }

        private func cancelStroke() {
            guard let draw, draw.isEnabled else { return }
            // Toggling cancels the recognizer, which reports `.cancelled` for a stroke in progress.
            draw.isEnabled = false
            draw.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === pinch || gestureRecognizer === move {
                return parent.canZoom
            }
            if gestureRecognizer === reset {
                return parent.canZoom && parent.zoom.isZoomed
            }
            return true
        }

        private func isOwn(_ recognizer: UIGestureRecognizer) -> Bool {
            recognizer === draw || recognizer === pinch || recognizer === move || recognizer === reset
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // The stroke must be running when a second finger lands so the zoom can cancel it.
            // Never share touches with anything else (the capture screen scrolls).
            isOwn(otherGestureRecognizer)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // The enclosing scroll view waits: a drag on the photo draws, it does not scroll the screen.
            !isOwn(otherGestureRecognizer) && otherGestureRecognizer.view is UIScrollView
        }
    }
}
