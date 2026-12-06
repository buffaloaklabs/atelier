#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// Quitting, or closing the window, while something the app started is under way (decision 376): a CLI leads its
    /// own process group, so the app's exit does not end it. The question is asked first; Stop and Quit stops the run
    /// and the extraction, waits for their calls to end their CLIs, ends any CLI left, and then quits. Cancel leaves
    /// everything running and the window open. Public so the app's `@main` type can set it with
    /// `@NSApplicationDelegateAdaptor`, which SwiftUI reads only there.
    @MainActor
    public final class StudioAppDelegate: NSObject, NSApplicationDelegate {
        public override init() {
            super.init()
        }

        public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            StudioQuit.shouldTerminate(
                model: StudioLaunch.shared.model, services: StudioLaunch.services, confirm: StudioQuit.askToStop
            ) { quit in
                sender.reply(toApplicationShouldTerminate: quit)
            }
        }

        /// Synchronous, so it can only kill: the last resort for a CLI the quit path missed.
        public func applicationWillTerminate(_ notification: Notification) {
            StudioLaunch.services.killChildProcesses()
        }
    }

    /// The quit path, apart from AppKit's calls so tests can drive it.
    @MainActor
    enum StudioQuit {
        /// What `applicationShouldTerminate` replies: now with nothing under way; cancel when the person keeps it
        /// running; else later, once `StudioModel.stopEverything` has finished, through `reply`.
        static func shouldTerminate(
            model: StudioModel?, services: StudioServices, confirm: (String) -> Bool,
            reply: @escaping @MainActor (Bool) -> Void
        ) -> NSApplication.TerminateReply {
            guard let model, let question = model.quitQuestion else { return .terminateNow }
            guard confirm(question) else { return .terminateCancel }
            Task {
                await model.stopEverything(endChildProcesses: services.endChildProcesses)
                reply(true)
            }
            return .terminateLater
        }

        /// What the window's close does: closes at once with nothing under way; else asks, and with Stop and Quit
        /// stops everything and then quits the app, of which the window is the one scene; Cancel leaves it open.
        static func shouldClose(
            model: StudioModel?, services: StudioServices, confirm: (String) -> Bool,
            quit: @escaping @MainActor () -> Void
        ) -> Bool {
            guard let model, let question = model.quitQuestion else { return true }
            guard confirm(question) else { return false }
            Task {
                await model.stopEverything(endChildProcesses: services.endChildProcesses)
                quit()
            }
            return false
        }

        /// The question as an alert: Stop and Quit, or Cancel.
        static func askToStop(_ question: String) -> Bool {
            let alert = NSAlert()
            alert.messageText = question
            alert.informativeText = "The model calls under way are stopped and counted; layouts already made are kept."
            alert.addButton(withTitle: "Stop and Quit")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }
    }

    /// Puts `WindowCloseGuard` between the studio's window and SwiftUI's own delegate.
    struct WindowCloseGuardInstaller: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { GuardView() }
        func updateNSView(_ nsView: NSView, context: Context) {}

        private final class GuardView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard let window, !(window.delegate is WindowCloseGuard) else { return }
                window.delegate = WindowCloseGuard(forwardingTo: window.delegate)
            }
        }
    }

    /// The window's delegate during the app's life: asks `StudioQuit.shouldClose` before the window closes, and passes
    /// every other message to the delegate SwiftUI set, which it holds.
    final class WindowCloseGuard: NSObject, NSWindowDelegate {
        private let original: (any NSWindowDelegate)?

        init(forwardingTo original: (any NSWindowDelegate)?) {
            self.original = original
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            let allowed = MainActor.assumeIsolated {
                StudioQuit.shouldClose(
                    model: StudioLaunch.shared.model, services: StudioLaunch.services, confirm: StudioQuit.askToStop
                ) {
                    NSApp.terminate(nil)
                }
            }
            guard allowed else { return false }
            return original?.windowShouldClose?(sender) ?? true
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (original?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if let original, original.responds(to: selector) { return original }
            return super.forwardingTarget(for: selector)
        }
    }
#endif
