#if os(macOS)
    import AppKit
    import AtelierStudio
    import QuartzCore
    import SwiftUI

    /// The names of the empty views the animator looks for in the window to find where an import's row, the "Waiting to
    /// import" heading, the sidebar and the sidebar's button stand (decision 701).
    enum ImportShrinkMarkers {
        static func row(_ id: UUID) -> String { "import-shrink.row.\(id.uuidString)" }
        static let sectionHeader = "import-shrink.section-header"
        static let sidebar = "import-shrink.sidebar"
        static let sidebarButton = "import-shrink.sidebar-button"
    }

    /// An empty AppKit view named `identifier` behind a SwiftUI view, so the animator can read its frame on screen.
    struct ImportShrinkMarker: NSViewRepresentable {
        let identifier: String

        func makeNSView(context: Context) -> NSView {
            let view = MarkerView()
            view.identifier = NSUserInterfaceItemIdentifier(identifier)
            return view
        }

        func updateNSView(_ nsView: NSView, context: Context) {
            nsView.identifier = NSUserInterfaceItemIdentifier(identifier)
        }

        private final class MarkerView: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
    }

    extension View {
        /// Marks this view for the import sheet's shrink (decision 701).
        func importShrinkMarker(_ identifier: String) -> some View {
            background(ImportShrinkMarker(identifier: identifier).accessibilityHidden(true))
        }
    }

    /// Sets the window's animator on the model once the window is known.
    struct ImportShrinkInstaller: NSViewRepresentable {
        let model: StudioModel

        func makeNSView(context: Context) -> NSView {
            let view = InstallerView()
            view.model = model
            return view
        }

        func updateNSView(_ nsView: NSView, context: Context) {}

        private final class InstallerView: NSView {
            weak var model: StudioModel?

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard let window, let model else { return }
                if (model.importSheetShrinker as? ImportShrinkAnimator)?.window !== window {
                    model.importSheetShrinker = ImportShrinkAnimator(window: window)
                }
            }
        }
    }

    /// Shrinks the sheet up now into an import's row (decision 701): the sheet's picture, taken by its own layers, is
    /// drawn in a clear borderless window over the studio's, and moved and shrunk by Core Animation from the sheet's
    /// frame onto the row's in `ImportShrink.duration`, fading as it lands; the sheet itself is made clear at once, so
    /// its own slide never shows. Under Reduce Motion the picture fades where it stands while the row lights up.
    @MainActor
    final class ImportShrinkAnimator: ImportSheetShrinking {
        weak var window: NSWindow?
        private var overlays: [NSWindow] = []

        init(window: NSWindow) {
            self.window = window
        }

        func shrinkSheet(into rowID: UUID, then landed: @escaping @MainActor () -> Void) {
            guard let window, let sheet = window.attachedSheet,
                let picture = try? WindowSnapshot.picture(of: sheet, scale: sheet.backingScaleFactor)
            else {
                landed()
                return
            }
            let from = sheet.frame
            sheet.alphaValue = 0
            // Should the sheet not go down after all, it shows again.
            Task { @MainActor [weak sheet] in
                try? await Task.sleep(for: .seconds(ImportShrink.duration + 0.3))
                sheet?.alphaValue = 1
            }
            let overlay = makeOverlay(over: window)
            let layer = CALayer()
            layer.contents = picture
            layer.contentsGravity = .resize
            layer.contentsScale = sheet.backingScaleFactor
            layer.frame = local(from, in: overlay)
            layer.cornerRadius = 12
            layer.masksToBounds = true
            overlay.contentView?.layer?.addSublayer(layer)
            overlay.orderFront(nil)
            let motion = ImportShrink.motion(
                reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            Task { @MainActor [weak self] in
                // A row just added is laid out on the next pass, so its frame is read a moment later.
                try? await Task.sleep(for: .milliseconds(30))
                guard let self else { return }
                switch motion {
                case .crossfade:
                    landed()
                    self.fade(layer)
                case .shrink:
                    let target = self.targetFrame(for: rowID, in: window)
                    self.shrink(layer, to: self.local(target, in: overlay))
                }
                try? await Task.sleep(for: .seconds(ImportShrink.duration))
                if motion == .shrink { landed() }
                self.remove(overlay, from: window)
            }
        }

        /// The row's frame on screen, or the heading's, or the sidebar button's, as `ImportShrink.target` chooses.
        private func targetFrame(for rowID: UUID, in window: NSWindow) -> CGRect {
            let row = frame(of: ImportShrinkMarkers.row(rowID), in: window)
            let header = frame(of: ImportShrinkMarkers.sectionHeader, in: window)
            let sidebar = frame(of: ImportShrinkMarkers.sidebar, in: window)
            switch ImportShrink.target(row: row, sectionHeader: header, sidebar: sidebar) {
            case .row: if let row { return row }
            case .sectionHeader: if let header { return header }
            case .sidebarButton: break
            }
            if let button = frame(of: ImportShrinkMarkers.sidebarButton, in: window) { return button }
            // The toolbar's button sits just past the window's buttons, at the top left.
            return CGRect(x: window.frame.minX + 80, y: window.frame.maxY - 40, width: 28, height: 24)
        }

        /// The frame on screen of the marker named `identifier`, when it is in the window and has a size.
        private func frame(of identifier: String, in window: NSWindow) -> CGRect? {
            guard let root = window.contentView?.superview ?? window.contentView,
                let view = Self.find(NSUserInterfaceItemIdentifier(identifier), under: root), view.window === window
            else { return nil }
            let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
            return rect.width > 0 || rect.height > 0 ? rect : nil
        }

        private static func find(_ identifier: NSUserInterfaceItemIdentifier, under view: NSView) -> NSView? {
            if view.identifier == identifier { return view }
            for child in view.subviews {
                if let found = find(identifier, under: child) { return found }
            }
            return nil
        }

        private func makeOverlay(over window: NSWindow) -> NSWindow {
            let overlay = NSWindow(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
            overlay.isReleasedWhenClosed = false
            overlay.isOpaque = false
            overlay.backgroundColor = .clear
            overlay.hasShadow = false
            overlay.ignoresMouseEvents = true
            overlay.contentView?.wantsLayer = true
            window.addChildWindow(overlay, ordered: .above)
            overlays.append(overlay)
            return overlay
        }

        private func remove(_ overlay: NSWindow, from window: NSWindow) {
            window.removeChildWindow(overlay)
            overlay.orderOut(nil)
            overlays.removeAll { $0 === overlay }
        }

        /// A rectangle on screen in the overlay's content, whose layers have y up, as the screen does.
        private func local(_ rect: CGRect, in overlay: NSWindow) -> CGRect {
            rect.offsetBy(dx: -overlay.frame.minX, dy: -overlay.frame.minY)
        }

        private func shrink(_ layer: CALayer, to target: CGRect) {
            let start = layer.frame
            let position = CABasicAnimation(keyPath: "position")
            position.fromValue = CGPoint(x: start.midX, y: start.midY)
            position.toValue = CGPoint(x: target.midX, y: target.midY)
            let bounds = CABasicAnimation(keyPath: "bounds.size")
            bounds.fromValue = start.size
            bounds.toValue = target.size
            let corner = CABasicAnimation(keyPath: "cornerRadius")
            corner.fromValue = 12
            corner.toValue = 6
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [1, 0.9, 0]
            opacity.keyTimes = [0, 0.7, 1]
            let group = CAAnimationGroup()
            group.animations = [position, bounds, corner, opacity]
            group.duration = ImportShrink.duration
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.frame = target
            layer.cornerRadius = 6
            layer.opacity = 0
            CATransaction.commit()
            layer.add(group, forKey: "shrink")
        }

        private func fade(_ layer: CALayer) {
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 1
            opacity.toValue = 0
            opacity.duration = ImportShrink.duration
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 0
            CATransaction.commit()
            layer.add(opacity, forKey: "fade")
        }
    }
#endif
