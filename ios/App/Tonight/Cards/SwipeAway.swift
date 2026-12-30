import SwiftUI
import UIKit

/// Swipe a card sideways to send it away; its × does the same. A slide that sets off up or down is the screen's own
/// scrolling, and one that starts on a button moves the card instead of pressing the button.
struct SwipeAway: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let onAway: () -> Void
    @State private var x: CGFloat = 0
    @State private var leaving = false
    @State private var width: CGFloat = 0

    /// Past 30% of the card's width, or a quick flick the same way.
    static func sendsAway(_ dx: CGFloat, width: CGFloat, speed: CGFloat) -> Bool {
        abs(dx) >= width * 0.3 || (abs(dx) >= 40 && abs(speed) >= 500 && (dx < 0) == (speed < 0))
    }

    /// Fainter the further it is out.
    private var shown: Double { leaving ? 0 : max(0.35, 1 - Double(abs(x)) / 500) }

    func body(content: Content) -> some View {
        content
            .offset(x: x)
            .opacity(shown)
            .background {
                SidewaysPan { if !leaving { x = $0 } } onEnd: { dx, speed in
                    guard !leaving else { return }
                    if let dx, Self.sendsAway(dx, width: width, speed: speed) { away(dx < 0 ? -1 : 1) }
                    else { withAnimation(.easeOut(duration: 0.2)) { x = 0 } }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func away(_ side: CGFloat) {
        guard !still else { gone(); return }
        withAnimation(.easeOut(duration: 0.2)) {
            leaving = true
            x = side * 600
        } completion: { gone() }
    }

    /// A card that could not be put away is shown again, and then in its place: refused at once, it comes back as the
    /// same view, still out at the side.
    private func gone() {
        onAway()
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            leaving = false
            x = 0
        }
    }
}

/// Follows a finger that slides sideways over the view it lies behind. The recogniser sits on the scroll view around
/// it, so it sees slides that start on a button too, and takes them over from the button and from the scrolling.
private struct SidewaysPan: UIViewRepresentable {
    let onMove: (CGFloat) -> Void
    /// How far and how fast (points a second); nil when the slide was taken away, by a call for example.
    let onEnd: (_ dx: CGFloat?, _ speed: CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        anchor.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        anchor.pan = pan
        context.coordinator.anchor = anchor
        return anchor
    }

    func updateUIView(_ view: Anchor, context: Context) { context.coordinator.area = self }

    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) { view.letGo() }

    final class Anchor: UIView {
        var pan: UIPanGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            letGo()
            guard window != nil, let pan else { return }
            var up = superview
            while let view = up, !(view is UIScrollView) { up = view.superview }
            up?.addGestureRecognizer(pan)
        }

        func letGo() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var area: SidewaysPan
        weak var anchor: Anchor?
        init(_ area: SidewaysPan) { self.area = area }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            let dx = pan.translation(in: pan.view).x
            switch pan.state {
            case .began, .changed: area.onMove(dx)
            case .ended: area.onEnd(dx, pan.velocity(in: pan.view).x)
            case .cancelled, .failed: area.onEnd(nil, 0)
            default: break
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let anchor else { return false }
            return anchor.bounds.contains(touch.location(in: anchor))
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.5
        }

        /// The scrolling waits until this slide turned out not to be a sideways one.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other === (gesture.view as? UIScrollView)?.panGestureRecognizer
        }
    }
}
