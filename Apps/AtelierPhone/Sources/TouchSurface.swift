import SwiftUI
import UIKit

/// Fingers on the plan or the 3D view, each event the change since the last. UIKit's recognizers, since SwiftUI's do not
/// tell a two-finger drag from a one-finger one.
struct TouchSurface: UIViewRepresentable {
    enum Touch {
        case drag(CGPoint)
        case twoFingerDrag(CGPoint)
        case pinch(scale: Double, center: CGPoint)
        case doubleTap
    }

    let onTouch: @MainActor (Touch) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTouch: onTouch) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let coordinator = context.coordinator
        let drag = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.dragged))
        drag.maximumNumberOfTouches = 1
        let twoFingers = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.twoFingersDragged))
        twoFingers.minimumNumberOfTouches = 2
        // A trackpad's two-finger scroll on an iPad moves the view too.
        twoFingers.allowedScrollTypesMask = .all
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinched))
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped))
        tap.numberOfTapsRequired = 2
        for recognizer in [drag, twoFingers, pinch, tap] {
            recognizer.delegate = coordinator
            view.addGestureRecognizer(recognizer)
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.onTouch = onTouch
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTouch: @MainActor (Touch) -> Void

        init(onTouch: @escaping @MainActor (Touch) -> Void) {
            self.onTouch = onTouch
        }

        private func change(_ recognizer: UIPanGestureRecognizer) -> CGPoint {
            defer { recognizer.setTranslation(.zero, in: recognizer.view) }
            return recognizer.translation(in: recognizer.view)
        }

        @objc func dragged(_ recognizer: UIPanGestureRecognizer) { onTouch(.drag(change(recognizer))) }

        @objc func twoFingersDragged(_ recognizer: UIPanGestureRecognizer) {
            onTouch(.twoFingerDrag(change(recognizer)))
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            // Lifting one finger moves the center to the other, which is not a movement.
            guard recognizer.numberOfTouches >= 2 else { return }
            onTouch(.pinch(scale: recognizer.scale, center: recognizer.location(in: recognizer.view)))
            recognizer.scale = 1
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) { onTouch(.doubleTap) }

        /// Two fingers pinch and drag at once.
        func gestureRecognizer(
            _ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer
        ) -> Bool {
            first.view === second.view
        }
    }
}
