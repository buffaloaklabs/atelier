import AtelierCore
import AtelierStudio
import CoreText
import SwiftUI

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

#if canImport(AppKit)
    private typealias PlatformFont = NSFont
#else
    private typealias PlatformFont = UIFont
#endif

/// Draws a `PlanScene` natively, as `SVGPlanWriter` and `CGPlanRasterizer` do: every element in order, fitted by
/// `PlanViewport`, in the blueprint theme `StudioColors` resolves for the color scheme and Increase Contrast (a
/// classic scene in the renderer's own `light` or `dark`), over the blueprint grid at full detail, with the
/// selected item filled in the selection color (decision 411).
///
/// During a drag (decision 256) the canvas moves the dragged items' existing drawing by `drag`'s translation on
/// every frame, without a new scene; the caller rebuilds the scene, with the live check's overlays, when
/// `SceneRebuildSchedule` says so, and always when the drag ends.
package struct PlanCanvas: View {
    /// What to draw beyond the plan itself.
    package struct Detail: OptionSet, Sendable {
        package let rawValue: Int

        package init(rawValue: Int) { self.rawValue = rawValue }

        /// Text: the title, labels, tags and widths.
        static let text = Detail(rawValue: 1 << 0)
        /// Dimension lines, rulers, the origin marker, the scale bar, the axis marker, the legend and leaders.
        static let annotations = Detail(rawValue: 1 << 1)

        package static let full: Detail = [.text, .annotations]
        /// For thumbnails: the room and its items alone, fitted to the floor rather than the whole canvas.
        static let thumbnail: Detail = []
    }

    /// A rug's image, decoded, with its quarter turns and the rug as the drawn scene has it (decision 828).
    package struct RugImage {
        let image: CGImage
        let quarterTurns: Int
        let item: PlacedItem

        package init(image: CGImage, quarterTurns: Int, item: PlacedItem) {
            self.image = image
            self.quarterTurns = quarterTurns
            self.item = item
        }
    }

    /// Items whose drawing moves with a drag: the dragged item and anything resting on it.
    package struct Drag: Sendable, Equatable {
        var itemIDs: Set<String>
        /// In room meters.
        var translation: Vec2
    }

    let scene: PlanScene
    let detail: Detail
    let zoom: Double
    let pan: CGSize
    let drag: Drag?
    /// The part of the scene fitted to the view, for a full plan; the whole canvas when `nil` (decision 298).
    let region: PlanScene.Rect?
    /// The selected items, drawn in the selection style (decision 620).
    let selectedItemIDs: Set<String>
    /// The rugs' images, by item ID, drawn over their rugs in the blueprint look only (decision 828).
    let rugImages: [String: RugImage]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.studioAppearance) private var appearance
    @Environment(\.displayScale) private var displayScale
    /// The grid's tiles, one per scale and theme, kept across frames.
    @State private var tiles = GridTileCache()

    package init(
        scene: PlanScene, detail: Detail = .full, zoom: Double = 1, pan: CGSize = .zero, drag: Drag? = nil,
        region: PlanScene.Rect? = nil, selectedItemIDs: Set<String> = [], rugImages: [String: RugImage] = [:]
    ) {
        self.rugImages = rugImages
        self.scene = scene
        self.detail = detail
        self.zoom = zoom
        self.pan = pan
        self.drag = drag
        self.region = region
        self.selectedItemIDs = selectedItemIDs
    }

    /// The theme a scene is drawn in: the blueprint one `StudioColors` resolves, or a classic scene's own.
    static func theme(for scene: PlanScene, colorScheme: ColorScheme, appearance: StudioAppearance) -> PlanTheme {
        scene.look == .blueprint
            ? StudioColors.resolve(colorScheme: colorScheme, appearance: appearance).plan
            : PlanTheme.theme(for: scene.look, dark: colorScheme == .dark)
    }

    package var body: some View {
        let theme = PlanCanvas.theme(for: scene, colorScheme: colorScheme, appearance: appearance)
        let painter = PlanPainter(
            scene: scene, detail: detail, theme: theme, drag: drag, fitted: region,
            selectedItemIDs: selectedItemIDs, rugImages: rugImages,
            tiles: tiles, backingScale: displayScale)
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PlanPainter.color(theme.background)))
            painter.draw(in: &context, size: size, zoom: zoom, pan: pan)
        }
    }
}

/// The drawing itself, apart from the view, so it can be tested and reused.
package struct PlanPainter {
    let scene: PlanScene
    let detail: PlanCanvas.Detail
    let theme: PlanTheme
    let drag: PlanCanvas.Drag?
    /// The bounds of the floor's outline, which the builder always draws first, and of any closet's floor (decision
    /// 1325).
    let floorBounds: PlanScene.Rect?
    /// The part of a full plan fitted to the view, in place of the whole canvas (decision 298).
    let fitted: PlanScene.Rect?
    /// The selected items, drawn in `.selection` (decisions 411 and 620).
    let selectedItemIDs: Set<String>
    /// Where the grid's tile is kept; `nil` draws no grid.
    let tiles: GridTileCache?
    /// The window's backing scale, at which the grid's tile is made.
    let backingScale: Double
    /// The rugs' images by item ID; drawn only in the blueprint look.
    let rugImages: [String: PlanCanvas.RugImage]

    init(
        scene: PlanScene, detail: PlanCanvas.Detail, theme: PlanTheme, drag: PlanCanvas.Drag?,
        fitted: PlanScene.Rect? = nil, selectedItemIDs: Set<String> = [],
        rugImages: [String: PlanCanvas.RugImage] = [:], tiles: GridTileCache? = nil, backingScale: Double = 2
    ) {
        self.rugImages = scene.look == .blueprint ? rugImages : [:]
        self.scene = scene
        self.detail = detail
        self.theme = theme
        self.drag = drag
        self.fitted = fitted
        self.selectedItemIDs = selectedItemIDs
        self.tiles = tiles
        self.backingScale = backingScale
        let floor = scene.elements.filter(PlanPainter.isFloor).compactMap { PlanPainter.bounds($0.shape) }
        floorBounds = floor.dropFirst().reduce(floor.first) { union, next in
            union.map {
                PlanScene.Rect(
                    minX: min($0.minX, next.minX), minY: min($0.minY, next.minY), maxX: max($0.maxX, next.maxX),
                    maxY: max($0.maxY, next.maxY))
            }
        }
    }

    /// Whether `element` is the room's floor or a closet's, which the grid is drawn over.
    static func isFloor(_ element: PlanScene.Element) -> Bool {
        element.style == .floor || element.style == .closetFloor
    }

    /// The style classes that are annotations rather than the plan: left out without `.annotations`.
    static let annotationStyles: Set<PlanScene.StyleClass> = [
        .dimension, .ruler, .scaleBar, .axis, .dimensionBreak,
    ]

    /// The styles a tag's box, text and leader are drawn in, and the dimension break under a wall's label: text in
    /// any shape, so left out without `.text` (decisions 408 and 410).
    static let textStyles: Set<PlanScene.StyleClass> = [.violationTag, .softViolationTag, .dimensionBreak]

    /// The styles drawn in `.selection` when their subject is the selected item: every item's own drawing, a
    /// ceiling light's fixture symbol included (decision 411, the review's I2).
    static let selectableStyles: Set<PlanScene.StyleClass> = [.item, .raisedItem, .rug, .ceilingFixture]

    /// The part of the scene fitted to the view: the region given, else for a thumbnail the floor's bounds with room
    /// for the walls, else the whole canvas.
    var region: PlanScene.Rect {
        let whole = PlanScene.Rect(minX: 0, minY: 0, maxX: scene.bounds.width, maxY: scene.bounds.height)
        if let fitted { return fitted }
        guard !detail.contains(.annotations), let floor = floorBounds else { return whole }
        return floor.expanded(by: PlanScene.wallThickness * 2)
    }

    /// The annotations that sit in the canvas's corners rather than on the plan: a fitted plan leaves them out,
    /// since its region does not reach the corners (decision 298), and the dimension lines give its lengths.
    package static let cornerStyles: Set<PlanScene.StyleClass> = [.scaleBar, .axis, .ruler]

    /// Whether an element is drawn at this detail.
    func includes(_ element: PlanScene.Element) -> Bool {
        if fitted != nil, PlanPainter.cornerStyles.contains(element.style) { return false }
        if element.shape.textLines != nil { return detail.contains(.text) }
        if PlanPainter.textStyles.contains(element.style), !detail.contains(.text) { return false }
        if detail.contains(.annotations) { return true }
        if PlanPainter.annotationStyles.contains(element.style) { return false }
        // Leaders are drawn in the label style; nothing else is.
        if element.style == .label { return false }
        // The legend's swatches lie outside the room, as nothing else drawn in an overlay's style does.
        if let floor = floorBounds, let bounds = PlanPainter.bounds(element.shape),
            !bounds.intersects(floor.expanded(by: PlanScene.wallThickness))
        {
            return false
        }
        return true
    }

    /// The viewport over `region`: its scene points are relative to the region's top-left corner, so map through
    /// `scenePoint(viewX:viewY:size:zoom:pan:)`, not the viewport alone.
    func viewport(size: CGSize, zoom: Double, pan: CGSize) -> PlanViewport {
        let region = region
        return PlanViewport(
            sceneSize: PlanScene.Size(width: region.maxX - region.minX, height: region.maxY - region.minY),
            viewWidth: size.width, viewHeight: size.height, zoom: zoom, panX: pan.width, panY: pan.height)
    }

    /// The scene point drawn at a view point, for hit-testing: the one entry point that accounts for the region
    /// drawn (a thumbnail's starts at the floor, not at the canvas's origin). `PlanFrame.roomPoint` takes it on to
    /// room meters.
    func scenePoint(viewX: Double, viewY: Double, size: CGSize, zoom: Double, pan: CGSize) -> PlanScene.Point {
        let local = viewport(size: size, zoom: zoom, pan: pan).scenePoint(x: viewX, y: viewY)
        return PlanScene.Point(x: local.x + region.minX, y: local.y + region.minY)
    }

    /// How far an element moves with the drag, in scene units: the drag's translation for an element whose subject
    /// is a dragged item, else `nil`.
    func dragOffset(for element: PlanScene.Element) -> CGSize? {
        guard let drag, let frame = scene.frame, let subject = element.subject, drag.itemIDs.contains(subject)
        else { return nil }
        return CGSize(
            width: drag.translation.x * frame.pixelsPerMeter, height: drag.translation.z * frame.pixelsPerMeter)
    }

    /// Three passes (decision 411): the floor in the scene's transform; the grid in view points, at full detail
    /// only, one fill of the pane from the cached tile; then every other element, in order.
    func draw(in context: inout GraphicsContext, size: CGSize, zoom: Double, pan: CGSize) {
        let viewport = viewport(size: size, zoom: zoom, pan: pan)
        guard viewport.scale > 0 else { return }
        var grid = context
        let region = region
        let origin = viewport.viewPoint(PlanScene.Point(x: 0, y: 0))
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: viewport.scale, y: viewport.scale)
        context.translateBy(x: -region.minX, y: -region.minY)

        let drawn = scene.elements.filter(includes)
        for element in drawn where PlanPainter.isFloor(element) {
            drawMoving(element, in: &context)
        }
        if detail == .full { drawGrid(in: &grid, size: size, viewport: viewport) }
        for element in drawn where !PlanPainter.isFloor(element) {
            drawMoving(element, in: &context)
        }
    }

    private func drawMoving(_ element: PlanScene.Element, in context: inout GraphicsContext) {
        if let offset = dragOffset(for: element) {
            var moved = context
            moved.translateBy(x: offset.width, y: offset.height)
            draw(element, in: &moved)
        } else {
            draw(element, in: &context)
        }
    }

    /// The grid at this viewport: its tile from the room's origin, or `nil` in a theme without one or below the
    /// smallest scale.
    func grid(size: CGSize, viewport: PlanViewport) -> BlueprintGrid? {
        guard theme.grid != nil, let frame = scene.frame else { return nil }
        let region = region
        let roomOrigin = frame.scenePoint(Vec2(x: 0, z: 0))
        let origin = viewport.viewPoint(
            PlanScene.Point(x: roomOrigin.x - region.minX, y: roomOrigin.y - region.minY))
        let grid = BlueprintGrid(
            origin: PlanScene.Point(x: origin.x, y: origin.y),
            pointsPerMeter: viewport.scale * frame.pixelsPerMeter)
        return grid.marks == .none ? nil : grid
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize, viewport: PlanViewport) {
        guard let tiles, let colors = theme.grid, let grid = grid(size: size, viewport: viewport),
            let tile = tiles.tile(for: grid, colors: colors, backingScale: backingScale)
        else { return }
        let image = Image(decorative: tile, scale: 1)
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .tiledImage(
                image, origin: CGPoint(x: grid.phase.x, y: grid.phase.y),
                sourceRect: CGRect(x: 0, y: 0, width: 1, height: 1), scale: grid.tileSize / Double(tile.width)))
    }

    /// Whether the element is drawn in `.selection`: an item's own shape whose subject is selected.
    func isSelected(_ element: PlanScene.Element) -> Bool {
        guard let subject = element.subject, selectedItemIDs.contains(subject),
            PlanPainter.selectableStyles.contains(element.style)
        else { return false }
        switch element.shape {
        case .polygon, .circle: return true
        default: return false
        }
    }

    private func draw(_ element: PlanScene.Element, in context: inout GraphicsContext) {
        let style = theme.style(isSelected(element) ? .selection : element.style)
        let stroke = StrokeStyle(
            lineWidth: style.lineWidth, lineCap: .butt, lineJoin: .round, dash: style.dash.map { CGFloat($0) })
        switch element.shape {
        case .polyline(let points):
            guard let color = style.stroke, points.count >= 2 else { return }
            context.stroke(
                PlanPainter.lines(points, closed: false), with: .color(PlanPainter.color(color)), style: stroke)
        case .polygon(let points):
            guard points.count >= 3 else { return }
            let path = PlanPainter.lines(points, closed: true)
            if element.style == .rug, let subject = element.subject, let rug = rugImages[subject],
                let frame = scene.frame
            {
                // The fill, the image clipped to the rug's own outline, then the stroke over its edge (decision 828).
                if let fill = style.fill { context.fill(path, with: .color(PlanPainter.color(fill))) }
                PlanPainter.drawRugImage(rug, clippedTo: path, frame: frame, in: context)
                if let color = style.stroke {
                    context.stroke(path, with: .color(PlanPainter.color(color)), style: stroke)
                }
            } else {
                fillAndStroke(path, style: style, stroke: stroke, in: &context)
            }
        case .circle(let center, let radius):
            let path = Path(
                ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
            )
            fillAndStroke(path, style: style, stroke: stroke, in: &context)
        case .arc(let center, let radius, let startDegrees, let sweepDegrees):
            guard let color = style.stroke else { return }
            let path = PlanPainter.arc(
                center: center, radius: radius, startDegrees: startDegrees, sweepDegrees: sweepDegrees)
            context.stroke(path, with: .color(PlanPainter.color(color)), style: stroke)
        case .text(let lines, let position, let anchor, let fontSize, let bold):
            let color = style.text ?? style.stroke ?? theme.background
            let halo = halo(of: element)
            let monospaced = scene.look == .blueprint
            let haloWidth = theme.textHalo * scene.textScale
            drawPlate(under: element, in: context)
            context.withCGContext { cg in
                PlanPainter.drawText(
                    lines, at: position, anchor: anchor, fontSize: fontSize, bold: bold, color: color, halo: halo,
                    haloWidth: haloWidth, monospaced: monospaced, in: cg)
            }
        case .verticalText(let lines, let position, let anchor, let fontSize, let bold):
            let color = style.text ?? style.stroke ?? theme.background
            let halo = halo(of: element)
            let monospaced = scene.look == .blueprint
            let haloWidth = theme.textHalo * scene.textScale
            drawPlate(under: element, in: context)
            context.withCGContext { cg in
                // Turned a quarter turn counterclockwise on the page about its position (decision 408).
                cg.translateBy(x: position.x, y: position.y)
                cg.rotate(by: -.pi / 2)
                PlanPainter.drawText(
                    lines, at: PlanScene.Point(x: 0, y: 0), anchor: anchor, fontSize: fontSize, bold: bold,
                    color: color, halo: halo, haloWidth: haloWidth, monospaced: monospaced, in: cg)
            }
        }
    }

    /// `rug`'s image stretched over the rug as `RugImagePlacement` lays it, inside `path`: the unit square mapped to
    /// the image's three corners, so the drag's translation already in `context` moves it with the rug.
    static func drawRugImage(
        _ rug: PlanCanvas.RugImage, clippedTo path: Path, frame: PlanFrame, in context: GraphicsContext
    ) {
        let corners = RugImagePlacement.corners(of: rug.item, quarterTurns: rug.quarterTurns, in: frame)
        var drawing = context
        drawing.clip(to: path)
        drawing.concatenate(
            CGAffineTransform(
                a: corners.topRight.x - corners.topLeft.x, b: corners.topRight.y - corners.topLeft.y,
                c: corners.bottomLeft.x - corners.topLeft.x, d: corners.bottomLeft.y - corners.topLeft.y,
                tx: corners.topLeft.x, ty: corners.topLeft.y))
        drawing.draw(
            Image(decorative: rug.image, scale: 1).interpolation(.medium),
            in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Fills a text's plate, when it has one, in the color of its halo.
    private func drawPlate(under element: PlanScene.Element, in context: GraphicsContext) {
        guard let plate = plate(under: element), let color = halo(of: element) else { return }
        let rect = CGRect(
            x: plate.minX, y: plate.minY, width: plate.maxX - plate.minX, height: plate.maxY - plate.minY)
        context.fill(
            Path(roundedRect: rect, cornerRadius: 2 * scene.textScale), with: .color(PlanPainter.color(color)))
    }

    /// The box filled behind a text that stands over a rug's drawn image, in scene units; `nil` for any other text. A
    /// halo alone, a thin outline around each letter, does not set text apart from a dark or busy image (decision
    /// 1760). Text on an item stands on that item's own fill, and a tag's on its box.
    func plate(under element: PlanScene.Element) -> PlanScene.Rect? {
        guard !rugImages.isEmpty, let halo = element.halo, halo != .none else { return nil }
        let text: PlanScene.Rect
        switch element.shape {
        case .text(let lines, let position, let anchor, let fontSize, _):
            text = PlanScene.textBox(
                lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: scene.look == .blueprint)
        case .verticalText(let lines, let position, let anchor, let fontSize, _):
            text = PlanScene.verticalTextBox(
                lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: scene.look == .blueprint)
        default: return nil
        }
        return isOverImage(text, of: element) ? text.expanded(by: theme.textHalo * scene.textScale / 2) : nil
    }

    /// Whether any of `box`, `element`'s text, stands over a rug's drawn image and not over an item on the rug, each
    /// where the drag has it.
    private func isOverImage(_ box: PlanScene.Rect, of element: PlanScene.Element) -> Bool {
        let moved = dragOffset(for: element) ?? .zero
        /// The part of an outline in the text's box, both in the text's own place.
        func part(of other: PlanScene.Element) -> CGPath? {
            guard case .polygon(let outline) = other.shape else { return nil }
            let offset = dragOffset(for: other) ?? .zero
            let (dx, dy) = (offset.width - moved.width, offset.height - moved.height)
            let placed = outline.map { PlanScene.Point(x: $0.x + dx, y: $0.y + dy) }
            guard PlanPainter.bounds(.polygon(placed))?.intersects(box) == true else { return nil }
            let rect = CGRect(x: box.minX, y: box.minY, width: box.maxX - box.minX, height: box.maxY - box.minY)
            return PlanPainter.lines(placed, closed: true).cgPath.intersection(CGPath(rect: rect, transform: nil))
        }
        let images = scene.elements.filter { $0.style == .rug && $0.subject.map { rugImages[$0] != nil } == true }
            .compactMap(part)
        guard !images.isEmpty else { return false }
        let items = scene.elements.filter { $0.style == .item }.compactMap(part)
        return images.contains { image in
            let seen = items.reduce(image) { $0.subtracting($1) }.boundingBoxOfPath
            // A sliver along an item's edge is no reason for a plate.
            return !seen.isNull && min(seen.width, seen.height) > 1
        }
    }

    /// A text's halo: the surface beneath, or the selection's fill on a selected item (decision 411).
    func halo(of element: PlanScene.Element) -> PlanTheme.Color? {
        if element.halo == .item, let subject = element.subject, selectedItemIDs.contains(subject) {
            return theme.style(.selection).fill ?? theme.halo(on: element.halo)
        }
        return theme.halo(on: element.halo)
    }

    private func fillAndStroke(
        _ path: Path, style: PlanTheme.Style, stroke: StrokeStyle, in context: inout GraphicsContext
    ) {
        if let fill = style.fill { context.fill(path, with: .color(PlanPainter.color(fill))) }
        if let color = style.stroke { context.stroke(path, with: .color(PlanPainter.color(color)), style: stroke) }
    }

    static func lines(_ points: [PlanScene.Point], closed: Bool) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
        if closed { path.closeSubpath() }
        return path
    }

    /// An arc in the scene's yaw convention: the direction at angle θ is `(sin θ, cos θ)`, so 0 points down the page,
    /// and a positive sweep turns counterclockwise as seen on the page. On the page, with y down, the usual angle
    /// from +x toward +y is 90° − θ, and a counterclockwise turn on the page lowers it.
    static func arc(center: PlanScene.Point, radius: Double, startDegrees: Double, sweepDegrees: Double) -> Path {
        var path = Path()
        let start = PlanScene.arcPoint(center: center, radius: radius, degrees: startDegrees)
        path.move(to: CGPoint(x: start.x, y: start.y))
        path.addArc(
            center: CGPoint(x: center.x, y: center.y), radius: radius,
            startAngle: .degrees(90 - startDegrees), endAngle: .degrees(90 - startDegrees - sweepDegrees),
            clockwise: sweepDegrees > 0)
        return path
    }

    /// Text drawn as `CGPlanRasterizer` draws it: Helvetica, or in the blueprint look the system's monospaced font
    /// at medium or bold weight (decision 407), each line at `PlanScene.baseline`, over a halo `haloWidth` wide in
    /// the color of the surface beneath, or none.
    static func drawText(
        _ lines: [String], at position: PlanScene.Point, anchor: PlanScene.TextAnchor, fontSize: Double, bold: Bool,
        color: PlanTheme.Color, halo: PlanTheme.Color?, haloWidth: Double = PlanTheme.haloWidth,
        monospaced: Bool = false, in context: CGContext
    ) {
        let font: CTFont =
            monospaced
            ? PlatformFont.monospacedSystemFont(ofSize: fontSize, weight: bold ? .bold : .medium) as CTFont
            : CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, fontSize, nil)
        // The canvas has y down, so flip glyphs back upright.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (index, line) in lines.enumerated() {
            let baseline = PlanScene.baseline(line: index, of: lines.count, centerY: position.y, fontSize: fontSize)
            // A positive stroke width strokes without filling; it is a percentage of the font size.
            let haloLine = halo.map {
                ctLine(line, font: font, color: $0, strokeWidth: haloWidth / fontSize * 100)
            }
            let fillLine = ctLine(line, font: font, color: color, strokeWidth: 0)
            let width = CTLineGetTypographicBounds(fillLine, nil, nil, nil)
            let x: Double
            switch anchor {
            case .start: x = position.x
            case .middle: x = position.x - width / 2
            case .end: x = position.x - width
            }
            for drawn in [haloLine, fillLine].compactMap({ $0 }) {
                context.textPosition = CGPoint(x: x, y: baseline)
                CTLineDraw(drawn, context)
            }
        }
    }

    private static func ctLine(_ text: String, font: CTFont, color: PlanTheme.Color, strokeWidth: Double) -> CTLine {
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor(color),
        ]
        if strokeWidth > 0 {
            attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = strokeWidth
            attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = cgColor(color)
        }
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    static func color(_ color: PlanTheme.Color) -> Color {
        Color(
            .sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255,
            opacity: color.alpha)
    }

    static func cgColor(_ color: PlanTheme.Color) -> CGColor {
        CGColor(
            srgbRed: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255,
            alpha: color.alpha)
    }

    /// The axis-aligned bounds of a shape other than text, in scene units.
    static func bounds(_ shape: PlanScene.Shape) -> PlanScene.Rect? {
        let points: [PlanScene.Point]
        switch shape {
        case .polyline(let line), .polygon(let line): points = line
        case .circle(let center, let radius), .arc(let center, let radius, _, _):
            return PlanScene.Rect(
                minX: center.x - radius, minY: center.y - radius, maxX: center.x + radius, maxY: center.y + radius)
        case .text, .verticalText: return nil
        }
        guard let first = points.first else { return nil }
        return points.reduce(PlanScene.Rect(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)) {
            PlanScene.Rect(
                minX: min($0.minX, $1.x), minY: min($0.minY, $1.y), maxX: max($0.maxX, $1.x),
                maxY: max($0.maxY, $1.y))
        }
    }
}

/// The grid's tiles, one per tile key, theme colors and backing scale, so a drag frame, a hover or a commit at the
/// same scale reuses its tile (decision 411). Drawn on the main thread; the lock keeps it safe anyway.
final class GridTileCache: @unchecked Sendable {
    private let lock = NSLock()
    private var images: [String: CGImage] = [:]
    /// How many tiles were made, for tests.
    private(set) var made = 0

    func tile(for grid: BlueprintGrid, colors: PlanTheme.Grid, backingScale: Double) -> CGImage? {
        let rgba = { (c: PlanTheme.Color) in "\(c.red),\(c.green),\(c.blue),\(c.alpha)" }
        let key = "\(grid.tileKey)|\(rgba(colors.dot))|\(rgba(colors.plus))|\(backingScale)"
        lock.lock()
        defer { lock.unlock() }
        if let image = images[key] { return image }
        guard let image = GridTileCache.makeTile(grid, colors: colors, backingScale: backingScale) else {
            return nil
        }
        if images.count > 8 { images.removeAll() }
        images[key] = image
        made += 1
        return image
    }

    /// One 4 ft square at the backing scale: a dot every foot, and the plus centered on its corner, drawn wrapping
    /// so its arms meet across the tile's edges.
    static func makeTile(_ grid: BlueprintGrid, colors: PlanTheme.Grid, backingScale: Double) -> CGImage? {
        let pixels = Int((grid.tileSize * backingScale).rounded(.up))
        guard pixels > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Pixels per point in the tile, so that the tile spans exactly `tileSize` points when drawn.
        let scale = Double(pixels) / grid.tileSize
        let size = Double(pixels)
        context.setShouldAntialias(true)
        context.setFillColor(PlanPainter.cgColor(colors.dot))
        let radius = BlueprintGrid.dotDiameter / 2 * scale
        for center in grid.dotCenters {
            for dx in [-1.0, 0, 1] {
                for dy in [-1.0, 0, 1] {
                    let x = center.x * scale + dx * size
                    let y = center.y * scale + dy * size
                    context.fillEllipse(
                        in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
                }
            }
        }
        context.setStrokeColor(PlanPainter.cgColor(colors.plus))
        context.setLineWidth(BlueprintGrid.plusLineWidth * scale)
        let arm = BlueprintGrid.plusArm * scale
        for corner in [(0.0, 0.0), (size, 0), (0, size), (size, size)] {
            context.move(to: CGPoint(x: corner.0 - arm, y: corner.1))
            context.addLine(to: CGPoint(x: corner.0 + arm, y: corner.1))
            context.move(to: CGPoint(x: corner.0, y: corner.1 - arm))
            context.addLine(to: CGPoint(x: corner.0, y: corner.1 + arm))
        }
        context.strokePath()
        return context.makeImage()
    }
}
