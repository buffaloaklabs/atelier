#if os(macOS)
    import AppKit
    import Foundation
    import SceneKit

    /// A window's content as a PNG, drawn by the window itself, so it needs no screen-recording permission.
    enum WindowSnapshot {
        enum SnapshotError: Error, CustomStringConvertible {
            case noContent
            case encoding

            var description: String {
                switch self {
                case .noContent: "The window has no content to draw."
                case .encoding: "The window's picture could not be encoded as PNG."
                }
            }
        }

        /// Writes the window's content view to `url` as PNG, creating its folder when needed, with the sheet the
        /// window shows, if any, drawn over it where it stands, and a sheet that sheet shows over both (the Catalogs
        /// pane's Update… sheet over the pane, decision 1033). A popover, a child window, is drawn over it all, clipped
        /// to the window (decision 1415).
        @MainActor
        static func write(_ window: NSWindow, to url: URL) throws {
            let scale = window.backingScaleFactor
            var image = try picture(of: window, scale: scale)
            var sheets: [NSWindow] = []
            var holder = window
            while let sheet = holder.attachedSheet, sheets.count < 4 {
                sheets.append(sheet)
                holder = sheet
            }
            let popovers = ([window] + sheets.filter { alertContent(of: $0) == nil })
                .flatMap { $0.childWindows ?? [] }.filter(\.isVisible)
            for sheet in sheets + popovers {
                let over = try picture(of: sheet, scale: scale, isPopover: popovers.contains(sheet))
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                    let context = CGContext(
                        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { throw SnapshotError.noContent }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                // Both frames are in screen points with y up, as the context is.
                let origin = CGPoint(
                    x: (sheet.frame.minX - window.frame.minX) * scale, y: (sheet.frame.minY - window.frame.minY) * scale
                )
                context.draw(over, in: CGRect(origin: origin, size: CGSize(width: over.width, height: over.height)))
                guard let composed = context.makeImage() else { throw SnapshotError.encoding }
                image = composed
            }
            guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw SnapshotError.encoding
            }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }

        /// The window's frame view, drawn by its layers at `scale`. A popover's own backing is the window server's, so
        /// a rounded box in the window's background color stands for it. So is an alert's, the panel a confirmation is
        /// asked in: its glass is a child window, which would render as plain white over its words, so its content alone
        /// is drawn (decision 1556).
        @MainActor
        static func picture(of window: NSWindow, scale: CGFloat, isPopover: Bool = false) throws -> CGImage {
            // The frame view holds the content, the toolbar and the sidebar's list; `cacheDisplay` leaves out what
            // draws in layers of its own, such as a sidebar's rows, so the layer tree is rendered instead.
            guard let view = window.contentView?.superview ?? window.contentView, let layer = view.layer else {
                throw SnapshotError.noContent
            }
            let width = Int(view.bounds.width * scale)
            let height = Int(view.bounds.height * scale)
            guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw SnapshotError.noContent }
            context.scaleBy(x: scale, y: scale)
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                context.setFillColor(NSColor.windowBackgroundColor.cgColor)
                context.setStrokeColor(NSColor.separatorColor.cgColor)
            }
            let alert = isPopover ? nil : alertContent(of: window)
            if let content = isPopover ? window.contentView : alert {
                let radius: CGFloat = isPopover ? 10 : 20
                let box = CGPath(
                    roundedRect: content.convert(content.bounds, to: nil), cornerWidth: radius, cornerHeight: radius,
                    transform: nil)
                context.addPath(box)
                context.drawPath(using: .fillStroke)
            } else {
                context.fill(view.bounds)
            }
            if !layer.contentsAreFlipped() && view.isFlipped {
                context.translateBy(x: 0, y: view.bounds.height)
                context.scaleBy(x: 1, y: -1)
            }
            if let alert {
                draw(alert, in: view, context)
            } else if isPopover, let hosted = hostedContent(of: window), hosted.layer != nil {
                draw(hosted, in: view, context)
            } else {
                withSceneViewPictures(under: view) { layer.render(in: context) }
            }
            guard let image = context.makeImage() else { throw SnapshotError.encoding }
            return image
        }

        /// Renders `view`'s layer alone where it stands in `root`, whose coordinates the context draws in.
        @MainActor
        private static func draw(_ view: NSView, in root: NSView, _ context: CGContext) {
            guard let layer = view.layer else { return }
            let frame = view.convert(view.bounds, to: root)
            // Rendered alone, a flipped view's layer needs the turn its parent's render would have given it.
            let turns = view.isFlipped && !root.isFlipped
            context.saveGState()
            context.translateBy(x: frame.minX, y: turns ? frame.maxY : frame.minY)
            if turns { context.scaleBy(x: 1, y: -1) }
            layer.render(in: context)
            context.restoreGState()
        }

        /// The content of an alert's panel, which holds its words and buttons; `nil` for any other window.
        @MainActor
        static func alertContent(of window: NSWindow) -> NSView? {
            guard window is NSPanel, let content = window.contentView,
                String(describing: type(of: content)).contains("Alert")
            else { return nil }
            return content
        }

        /// The view a popover's controller holds, without the glass the popover draws behind it.
        @MainActor
        private static func hostedContent(of popover: NSWindow) -> NSView? {
            var queue = popover.contentView.map { [$0] } ?? []
            while !queue.isEmpty {
                let view = queue.removeFirst()
                if String(describing: type(of: view)).contains("HostingView") { return view }
                queue += view.subviews
            }
            return nil
        }

        /// Lays each SceneKit view's own snapshot under `root` over its view as a layer of its own while `draw` runs: a
        /// layer's render leaves out what Metal draws, and a layer added to the view's own draws under the overlays
        /// above it, such as the 3D view's pills (decision 834).
        @MainActor
        static func withSceneViewPictures<T>(under root: NSView, _ draw: () throws -> T) rethrows -> T {
            var added: [CALayer] = []
            var stack = [root]
            while let view = stack.popLast() {
                stack.append(contentsOf: view.subviews)
                guard let scene = view as? SCNView, !scene.isHiddenOrHasHiddenAncestor, let host = scene.layer,
                    let picture = scene.snapshot().cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { continue }
                let layer = CALayer()
                layer.frame = host.bounds
                layer.contents = picture
                layer.contentsGravity = .resize
                host.addSublayer(layer)
                added.append(layer)
            }
            defer { for layer in added { layer.removeFromSuperlayer() } }
            return try draw()
        }
    }
#endif
