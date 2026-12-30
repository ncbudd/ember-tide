import SwiftUI
import UIKit

/// Reads a sideways slide or a tap over the curve and leaves everything else to the screen's own scrolling: a slide
/// that sets off up or down never belongs to the curve. (A SwiftUI drag gesture here would hold on to those too.)
struct ScrubArea: UIViewRepresentable {
    /// Where the finger is, from the left edge; `sliding` is false for a tap.
    let onMove: (_ x: CGFloat, _ sliding: Bool) -> Void
    let onEnd: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.area = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var area: ScrubArea
        init(_ area: ScrubArea) { self.area = area }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began, .changed: area.onMove(pan.location(in: pan.view).x, true)
            case .ended, .cancelled, .failed: area.onEnd()
            default: break
            }
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            area.onMove(tap.location(in: tap.view).x, false)
            area.onEnd()
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        /// The scrolling waits until this slide turned out not to be a sideways one.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }
}
