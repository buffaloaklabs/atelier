import AtelierCore
import AtelierStudio
import AtelierStudioUI
import ImageIO
import SwiftUI

/// How far a plan is zoomed and moved by fingers: 1 and no pan fit it to the view.
public struct PlanZoom: Sendable, Equatable {
    public var zoom = 1.0
    public var pan = CGSize.zero
    static let zooms = 1.0...10.0

    public init() {}

    /// Fingers spread by `scale` about `focus`, a point of a view of `size`: what is under them stays there.
    public mutating func zoom(by scale: Double, about focus: CGPoint, in size: CGSize) {
        guard scale > 0, scale.isFinite else { return }
        let next = min(max(zoom * scale, Self.zooms.lowerBound), Self.zooms.upperBound)
        let change = next / zoom
        let fromCenter = CGSize(width: focus.x - size.width / 2, height: focus.y - size.height / 2)
        pan.width = fromCenter.width - (fromCenter.width - pan.width) * change
        pan.height = fromCenter.height - (fromCenter.height - pan.height) * change
        zoom = next
        clamp(in: size)
    }

    public mutating func move(x: Double, y: Double, in size: CGSize) {
        pan.width += x
        pan.height += y
        clamp(in: size)
    }

    /// Keeps the plan in reach: at no zoom it stays put, and zoomed in its edges stop at the view's.
    private mutating func clamp(in size: CGSize) {
        let slack = CGSize(width: size.width * (zoom - 1) / 2, height: size.height * (zoom - 1) / 2)
        pan.width = min(max(pan.width, -slack.width), slack.width)
        pan.height = min(max(pan.height, -slack.height), slack.height)
    }
}

/// A layout's plan as the Mac's canvas draws it (decision 1467), its text sized for this view (decision 420).
public struct PlanView: View {
    private let open: OpenRoom
    private let zoom: PlanZoom
    @State private var drawn: DrawnPlan?
    @State private var images: [String: PlanCanvas.RugImage] = [:]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ open: OpenRoom, zoom: PlanZoom) {
        self.open = open
        self.zoom = zoom
    }

    private struct Request: Equatable {
        var open: OpenRoom
        var size: CGSize
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let drawn {
                    PlanCanvas(
                        scene: drawn.scene, zoom: zoom.zoom, pan: zoom.pan, region: drawn.region, rugImages: images)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: Request(open: open, size: geometry.size)) {
                let (open, size) = (open, geometry.size)
                let plan = await Task.detached { DrawnPlan(open, in: size) }.value
                if !Task.isCancelled { drawn = plan }
            }
        }
        .task(id: open) {
            let open = open
            images = await Task.detached { Self.rugImages(open) }.value
        }
        .environment(
            \.studioAppearance,
            StudioAppearance(increasedContrast: contrast == .increased, reduceTransparency: false)
        )
        .accessibilityElement()
        .accessibilityLabel("Plan of \(open.name)")
    }

    /// The rugs' images that are on this device, decoded.
    nonisolated private static func rugImages(_ open: OpenRoom) -> [String: PlanCanvas.RugImage] {
        var images: [String: PlanCanvas.RugImage] = [:]
        for (id, image) in PlanPieces.rugImages(in: open.layout, pieces: open.pieces) {
            let file = open.house.appending(path: "images").appending(path: image.fileName)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024,
            ]
            guard let item = open.layout.item(id), let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { continue }
            images[id] = PlanCanvas.RugImage(image: decoded, quarterTurns: image.quarterTurns, item: item)
        }
        return images
    }
}

/// A plan built for one view's size: the scene, and the part of it that fills the view.
struct DrawnPlan: Sendable {
    let scene: PlanScene
    let region: PlanScene.Rect?

    init(_ open: OpenRoom, in size: CGSize) {
        let outlines = PlanPieces.outlines(of: open.pieces)
        func scene(textScale: Double) -> PlanScene {
            var options = PlanOptions.canvas
            options.textScale = textScale
            options.pieceOutlines = outlines
            return PlanSceneBuilder.build(room: open.room, layout: open.layout, report: nil, options: options)
        }
        func region(of scene: PlanScene) -> PlanScene.Rect? {
            scene.contentBounds(leavingOut: PlanPainter.cornerStyles)?.expanded(by: 8)
        }
        let plain = scene(textScale: 1)
        var scale = 0.0
        if let region = region(of: plain) {
            scale =
                PlanViewport(
                    sceneSize: PlanScene.Size(width: region.maxX - region.minX, height: region.maxY - region.minY),
                    viewWidth: size.width, viewHeight: size.height
                ).scale
        }
        let chosen = PlanTextScale.choose(from: PlanTextScale.candidates(viewportScale: scale)) {
            scene(textScale: $0).unplacedLabels.count
        }
        let drawn = chosen.map(scene(textScale:)) ?? plain
        self.scene = drawn
        self.region = region(of: drawn)
    }
}
