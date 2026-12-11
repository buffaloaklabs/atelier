#if os(macOS)
    import AppKit
    import SwiftUI

    /// Keeps `StudioModel.studioWindowIsKey` true while the studio's window is the key window, and false while a sheet,
    /// Settings or another app is, so the Edit menu sends Undo, Redo and Delete to the text that has focus there rather
    /// than to the layout (decision 670).
    struct KeyWindowObserver: NSViewRepresentable {
        let model: StudioModel

        func makeNSView(context: Context) -> NSView {
            let view = ObserverView()
            view.model = model
            return view
        }

        func updateNSView(_ nsView: NSView, context: Context) {
            (nsView as? ObserverView)?.model = model
        }

        private final class ObserverView: NSView {
            weak var model: StudioModel?
            private var observers: [any NSObjectProtocol] = []

            /// Observes the window the view joins, and stops observing the one it leaves.
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                for observer in observers { NotificationCenter.default.removeObserver(observer) }
                observers = []
                guard let window else { return }
                for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                    observers.append(
                        NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                            [weak self] _ in
                            MainActor.assumeIsolated { self?.update() }
                        })
                }
                update()
            }

            private func update() {
                guard let window, let model else { return }
                if model.studioWindowIsKey != window.isKeyWindow { model.studioWindowIsKey = window.isKeyWindow }
            }
        }
    }
#endif
