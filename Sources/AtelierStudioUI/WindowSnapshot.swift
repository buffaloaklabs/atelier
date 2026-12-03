#if os(macOS)
    import AppKit
    import Foundation

    /// A window's content as a PNG, drawn by the window itself, so it needs no screen-recording permission.
    public enum WindowSnapshot {
        public enum SnapshotError: Error, CustomStringConvertible {
            case noContent
            case encoding

            public var description: String {
                switch self {
                case .noContent: "The window has no content to draw."
                case .encoding: "The window's picture could not be encoded as PNG."
                }
            }
        }

        /// Writes the window's content view to `url` as PNG, creating its folder when needed.
        @MainActor
        public static func write(_ window: NSWindow, to url: URL) throws {
            // The frame view holds the content, the toolbar and the sidebar's list; `cacheDisplay` leaves out what
            // draws in layers of its own, such as a sidebar's rows, so the layer tree is rendered instead.
            guard let view = window.contentView?.superview ?? window.contentView, let layer = view.layer else {
                throw SnapshotError.noContent
            }
            let scale = window.backingScaleFactor
            let width = Int(view.bounds.width * scale)
            let height = Int(view.bounds.height * scale)
            guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw SnapshotError.noContent }
            context.setFillColor(NSColor.windowBackgroundColor.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            if !layer.contentsAreFlipped() && view.isFlipped {
                context.translateBy(x: 0, y: view.bounds.height)
                context.scaleBy(x: 1, y: -1)
            }
            layer.render(in: context)
            guard let image = context.makeImage(),
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw SnapshotError.encoding }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }
#endif
