#if os(macOS)
    import AppKit
    import SwiftUI

    /// Keeps `StudioModel.studioWindowIsKey` true while the studio's window is the key window, and false while a sheet,
    /// Settings or another app is, so the Edit menu sends Undo, Redo and Delete to the text that has focus there rather
    /// than to the layout (decision 670). Also keeps `StudioModel.textHasFocus`, whether a text field of the window is
    /// being typed in, so an item added meanwhile does not take the keyboard from it (decision 1702).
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

        /// Whether what is typed goes to text when `responder` has the keyboard: a text field's editor, or a text view
        /// that may be edited, not text that can only be selected.
        static func takesText(_ responder: NSResponder?) -> Bool {
            (responder as? NSTextView)?.isEditable == true
        }

        private final class ObserverView: NSView {
            weak var model: StudioModel?
            private var observers: [any NSObjectProtocol] = []
            private var responder: NSKeyValueObservation?

            /// Observes the window the view joins, and stops observing the one it leaves.
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                for observer in observers { NotificationCenter.default.removeObserver(observer) }
                observers = []
                responder = nil
                guard let window else { return }
                responder = window.observe(\.firstResponder) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.update() }
                }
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
                let textHasFocus = KeyWindowObserver.takesText(window.firstResponder)
                if model.textHasFocus != textHasFocus { model.textHasFocus = textHasFocus }
            }
        }
    }
#endif
