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

    /// One step closer or back about the view's middle, for VoiceOver and a keyboard (decision 1712).
    public mutating func step(closer: Bool, in size: CGSize) {
        zoom(
            by: closer ? Self.stepScale : 1 / Self.stepScale, about: CGPoint(x: size.width / 2, y: size.height / 2),
            in: size)
    }

    /// How much one step enlarges what is shown, here and in 3D. Changeable.
    public static let stepScale = 1.5

    /// The view took another size.
    public mutating func fit(in size: CGSize) { clamp(in: size) }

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
    private let pictures: Set<URL>
    @State private var drawn: DrawnPlan?
    @State private var images: [String: PlanCanvas.RugImage] = [:]
    /// The largest label's size, which follows the text size set in iOS (decision 1713).
    @ScaledMetric(relativeTo: .caption2) private var labelPoints = PlanTextScale.targetPoints
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// `pictures` are the rugs' images that are on this device.
    public init(_ open: OpenRoom, zoom: PlanZoom, pictures: Set<URL>) {
        self.open = open
        self.zoom = zoom
        self.pictures = pictures
    }

    private struct Pictures: Equatable {
        var open: OpenRoom
        var here: Set<URL>
    }

    private struct Request: Equatable {
        var open: OpenRoom
        var size: CGSize
        var labelPoints: Double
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
            .task(id: Request(open: open, size: geometry.size, labelPoints: labelPoints)) {
                let (open, size, labelPoints) = (open, geometry.size, labelPoints)
                // The view takes many sizes while a window is resized, and each builds the plan several times over.
                let build = Task.detached {
                    DrawnPlan(open, in: size, labelPoints: labelPoints) { Task.isCancelled }
                }
                let plan = await withTaskCancellationHandler {
                    await build.value
                } onCancel: {
                    build.cancel()
                }
                if !Task.isCancelled, let plan { drawn = plan }
            }
        }
        .task(id: Pictures(open: open, here: pictures)) {
            let (open, pictures) = (open, pictures)
            let decoded = await Task.detached { Self.rugImages(open, here: pictures) }.value
            if !Task.isCancelled { images = decoded }
        }
        .environment(
            \.studioAppearance,
            StudioAppearance(increasedContrast: contrast == .increased, reduceTransparency: false)
        )
        .accessibilityElement()
        .accessibilityLabel("Plan of \(open.name)")
        .accessibilityValue(open.spokenSummary)
    }

    /// The rugs' images that are on this device, decoded.
    nonisolated private static func rugImages(_ open: OpenRoom, here: Set<URL>) -> [String: PlanCanvas.RugImage] {
        var images: [String: PlanCanvas.RugImage] = [:]
        for (id, image) in PlanPieces.rugImages(in: open.layout, pieces: open.pieces) {
            let file = open.house.appending(path: "images").appending(path: image.fileName)
            guard here.contains(file) else { continue }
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

    /// The largest label tried, twice the usual: each size tried is a whole plan built, and larger ones rarely fit.
    static let largestLabelPoints = 2 * PlanTextScale.targetPoints

    /// `shouldStop`, asked before each time the plan is built, abandons it (`nil`; decision 1633).
    init?(
        _ open: OpenRoom, in size: CGSize, labelPoints: Double = PlanTextScale.targetPoints,
        shouldStop: () -> Bool = { false }
    ) {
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
        if shouldStop() { return nil }
        let plain = scene(textScale: 1)
        var scale = 0.0
        if let region = region(of: plain) {
            scale =
                PlanViewport(
                    sceneSize: PlanScene.Size(width: region.maxX - region.minX, height: region.maxY - region.minY),
                    viewWidth: size.width, viewHeight: size.height
                ).scale
        }
        let target = min(labelPoints, Self.largestLabelPoints)
        var stopped = false
        let chosen = PlanTextScale.choose(
            from: PlanTextScale.candidates(viewportScale: scale, target: target),
            shouldStop: {
                stopped = shouldStop()
                return stopped
            },
            unplaced: { scene(textScale: $0).unplacedLabels.count })
        if stopped { return nil }
        let drawn = chosen.map(scene(textScale:)) ?? plain
        self.scene = drawn
        self.region = region(of: drawn)
    }
}
