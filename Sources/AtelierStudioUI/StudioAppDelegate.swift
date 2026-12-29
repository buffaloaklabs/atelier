#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// Quitting, or closing the window, while something the app started is under way (decision 376): a CLI leads its
    /// own process group, so the app's exit does not end it. Three things are finished on the way out without a
    /// question: what the window is still writing into the house is written (decision 1565), a send's session is closed
    /// (decision 394), and the owner's session of hand edits is written to the taste log (decision 1246). For the rest the question is asked first. Stop and Quit stops the run and the extraction, waits
    /// for their calls to end their CLIs, ends any CLI left, and then quits. Cancel leaves everything running and the
    /// window open. Public so the app's `@main` type can set it with `@NSApplicationDelegateAdaptor`, which SwiftUI
    /// reads only there.
    @MainActor
    public final class StudioAppDelegate: NSObject, NSApplicationDelegate {
        public override init() {
            super.init()
        }

        /// `--appearance` sets the app's appearance before any window opens (decision 404). The options are read again
        /// here rather than through `StudioLaunch.shared`, which would open the house before the app has launched.
        public func applicationWillFinishLaunching(_ notification: Notification) {
            guard let appearance = try? StudioLaunchOptions.parse(CommandLine.arguments).appearance else { return }
            NSApp.appearance = StudioAppDelegate.appearance(for: appearance)
        }

        static func appearance(for appearance: StudioLaunchOptions.Appearance) -> NSAppearance? {
            NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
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
            // The layout on screen for less than `activeLayoutDelay` (decision 1641).
            StudioLaunch.shared.model?.recordActiveLayoutBeforeQuitting()
            // A capture's work folders, which can hold hundreds of megabytes (decision 427).
            StudioLaunch.shared.model?.removeCaptureFolders()
            // A surface page's downloaded swatches, when the finish sheet is up as the app quits (decision 1190).
            StudioLaunch.shared.model?.discardSurfaceRead()
            // The 3D view's exports and its models' copies (decisions 834 and 2040), here, so a quit called off keeps them.
            StudioLaunch.shared.model?.removeRoom3DFolder()
        }
    }

    /// The quit path, apart from AppKit's calls so tests can drive it.
    @MainActor
    enum StudioQuit {
        /// What `applicationShouldTerminate` replies: now with nothing under way, or once a confirmed stop has ended
        /// (even when a call outlived `bound`, so the question is not asked twice); cancel when the person keeps it
        /// running, or while a confirmed stop is still under way, which quits when it ends; else later, once
        /// `StudioModel.stopEverything` has finished, through `reply` (decision 381). `tasteBound` is how long the
        /// taste log's last events may hold the quit (decision 1246), and `houseBound` how long a write into the house
        /// may; past it the quit is called off, saying what is still being written, and the next one does not wait
        /// (decision 1565).
        static func shouldTerminate(
            model: StudioModel?, services: StudioServices, bound: Duration = .seconds(12),
            tasteBound: Duration = .seconds(2), houseBound: Duration = StudioQuit.houseBound,
            clock: any Clock<Duration> = ContinuousClock(), confirm: (String) -> Bool,
            reply: @escaping @MainActor (Bool) -> Void
        ) -> NSApplication.TerminateReply {
            guard let model else { return .terminateNow }
            switch model.quitStop {
            case .stopped: return .terminateNow
            case .stopping: return .terminateCancel
            case .none: break
            }
            guard let question = model.quitQuestion else {
                // A send's session alone asks nothing: it is closed, at most 3 s, before the reply (decision 394). Nor
                // does the taste log, whose last events are written, at most 2 s, meanwhile (decision 1246).
                guard model.quitWaitsForHouse || model.hasSendSession || model.hasTasteToWrite else {
                    return .terminateNow
                }
                model.quitStop = .stopping
                Task {
                    guard await model.finishHouseWrites(bound: houseBound, clock: clock) else {
                        model.quitStop = .none
                        reply(false)
                        return
                    }
                    let writes = Task { await model.finishTaste(bound: tasteBound) }
                    await model.closeSendSession()
                    await writes.value
                    model.quitStop = .stopped
                    reply(true)
                }
                return .terminateLater
            }
            guard confirm(question) else { return .terminateCancel }
            model.quitStop = .stopping
            Task {
                await model.stopEverything(bound: bound, endChildProcesses: services.endChildProcesses)
                guard await model.finishHouseWrites(bound: houseBound, clock: clock) else {
                    model.quitStop = .none
                    reply(false)
                    return
                }
                await model.finishTaste(bound: tasteBound)
                model.quitStop = .stopped
                reply(true)
            }
            return .terminateLater
        }

        /// How long a write into the house may hold a quit: far longer than a write takes, unless the disk or iCloud
        /// Drive does not answer.
        nonisolated static let houseBound = Duration.seconds(30)

        /// What the window's close does: closes at once with nothing under way, or once a confirmed stop has ended;
        /// stays open without asking while a confirmed stop is under way, or while the house is being written, after
        /// which it quits (decision 1565); else asks, and with Stop and Quit stops
        /// everything and then quits the app, of which the window is the one scene; Cancel leaves it open.
        static func shouldClose(
            model: StudioModel?, services: StudioServices, bound: Duration = .seconds(12),
            houseBound: Duration = StudioQuit.houseBound, clock: any Clock<Duration> = ContinuousClock(),
            confirm: (String) -> Bool,
            quit: @escaping @MainActor () -> Void
        ) -> Bool {
            guard let model else { return true }
            switch model.quitStop {
            case .stopped: return true
            case .stopping: return false
            case .none: break
            }
            guard let question = model.quitQuestion else {
                if model.quitWaitsForHouse {
                    // Open until the write lands, so there is a window to say so in when it does not.
                    model.quitStop = .stopping
                    Task {
                        guard await model.finishHouseWrites(bound: houseBound, clock: clock) else {
                            model.quitStop = .none
                            return
                        }
                        let writes = Task { await model.finishTaste() }
                        await model.closeSendSession()
                        await writes.value
                        model.removeRoom3DFolder()
                        model.quitStop = .stopped
                        quit()
                    }
                    return false
                }
                // The window closes at once; its send's session is closed behind it (decision 394), and the 3D view's
                // temporary folder removed (decision 834).
                if model.hasSendSession { Task { await model.closeSendSession() } }
                // So are the taste log's last events; the quit that follows waits for them (decision 1246).
                if model.hasTasteToWrite { Task { await model.finishTaste() } }
                model.hideRoom3D()
                model.removeRoom3DFolder()
                return true
            }
            guard confirm(question) else { return false }
            model.quitStop = .stopping
            Task {
                await model.stopEverything(bound: bound, endChildProcesses: services.endChildProcesses)
                guard await model.finishHouseWrites(bound: houseBound, clock: clock) else {
                    model.quitStop = .none
                    return
                }
                await model.finishTaste()
                model.quitStop = .stopped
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

    /// Puts `WindowCloseGuard` between the studio's window and SwiftUI's own delegate, when the view joins the window and
    /// again on every update, in case SwiftUI sets its delegate again.
    struct WindowCloseGuardInstaller: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { GuardView() }

        func updateNSView(_ nsView: NSView, context: Context) {
            if let window = nsView.window { WindowCloseGuard.install(on: window) }
        }

        private final class GuardView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let window { WindowCloseGuard.install(on: window) }
            }
        }
    }

    /// The window's delegate during the app's life: asks `shouldClose` (`StudioQuit.shouldClose` in the app) before the
    /// window closes, and passes every other message to the delegate SwiftUI set. `NSWindow.delegate` is weak, so the
    /// window holds its guard as an associated object (`install(on:shouldClose:)`); the guard holds SwiftUI's delegate
    /// weakly, as the window did, since SwiftUI keeps it alive itself (decision 379).
    final class WindowCloseGuard: NSObject, NSWindowDelegate {
        private weak var original: (any NSWindowDelegate)?
        private let shouldClose: @MainActor (NSWindow) -> Bool

        private init(
            forwardingTo original: (any NSWindowDelegate)?, shouldClose: @escaping @MainActor (NSWindow) -> Bool
        ) {
            self.original = original
            self.shouldClose = shouldClose
        }

        /// The key of the window's associated guard.
        nonisolated(unsafe) private static var associationKey: UInt8 = 0

        /// Makes a guard the window's delegate, forwarding to the delegate it had, unless its delegate is a guard
        /// already; the window keeps the guard for as long as the window lives. Returns the window's guard.
        @MainActor @discardableResult
        static func install(
            on window: NSWindow,
            shouldClose: @escaping @MainActor (NSWindow) -> Bool = WindowCloseGuard.studioShouldClose
        ) -> WindowCloseGuard {
            if let current = window.delegate as? WindowCloseGuard { return current }
            let closeGuard = WindowCloseGuard(forwardingTo: window.delegate, shouldClose: shouldClose)
            objc_setAssociatedObject(window, &associationKey, closeGuard, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            window.delegate = closeGuard
            return closeGuard
        }

        /// The app's question: `StudioQuit.shouldClose` over the launch's model, quitting once a run has stopped.
        @MainActor static func studioShouldClose(_ window: NSWindow) -> Bool {
            StudioQuit.shouldClose(
                model: StudioLaunch.shared.model, services: StudioLaunch.services, confirm: StudioQuit.askToStop
            ) {
                NSApp.terminate(nil)
            }
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            let allowed = MainActor.assumeIsolated { shouldClose(sender) }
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
