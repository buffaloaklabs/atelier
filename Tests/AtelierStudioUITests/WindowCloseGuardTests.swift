#if os(macOS)
    import AppKit
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// `WindowCloseGuard` on a real window: the window keeps it, closing asks through it, and every other message
    /// reaches the delegate it replaced (decisions 376 and 379).
    @MainActor
    struct WindowCloseGuardTests {
        /// A stand-in for SwiftUI's delegate: counts what reaches it.
        private final class RecordingDelegate: NSObject, NSWindowDelegate {
            var resized = 0
            var askedToClose = 0

            func windowDidResize(_ notification: Notification) {
                resized += 1
            }

            func windowShouldClose(_ sender: NSWindow) -> Bool {
                askedToClose += 1
                return false
            }
        }

        private func makeWindow() -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled, .closable],
                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }

        @Test func theWindowKeepsItsGuardAndClosingAsksThroughIt() {
            let window = makeWindow()
            let original = RecordingDelegate()
            window.delegate = original
            let asked = Mutex(0)
            autoreleasepool {
                WindowCloseGuard.install(on: window) { _ in
                    asked.withLock { $0 += 1 }
                    return false
                }
            }
            // The pool has drained, and the weak `delegate` still names the guard.
            #expect(window.delegate is WindowCloseGuard)
            window.performClose(nil)
            #expect(asked.withLock { $0 } == 1)
            // Refused by the guard, so SwiftUI's delegate is not asked.
            #expect(original.askedToClose == 0)
            // A message the guard does not implement reaches the delegate it replaced.
            window.delegate?.windowDidResize?(Notification(name: NSWindow.didResizeNotification, object: window))
            #expect(original.resized == 1)
        }

        @Test func aCloseTheGuardAllowsAsksTheOriginalToo() {
            let window = makeWindow()
            let original = RecordingDelegate()
            window.delegate = original
            autoreleasepool {
                WindowCloseGuard.install(on: window) { _ in true }
            }
            window.performClose(nil)
            #expect(original.askedToClose == 1)
        }

        @Test func installingTwiceKeepsOneGuard() {
            let window = makeWindow()
            let first = WindowCloseGuard.install(on: window) { _ in true }
            let second = WindowCloseGuard.install(on: window) { _ in false }
            #expect(first === second)
            #expect(window.delegate === first)
        }
    }
#endif
