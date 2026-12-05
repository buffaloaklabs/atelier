#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import CoreText
    import SwiftUI

    /// Draws a `PlanScene` natively, as `SVGPlanWriter` and `CGPlanRasterizer` do: every element in order, in the
    /// renderer's own theme (`PlanTheme.dark` in dark mode, else `.light`), fitted by `PlanViewport`.
    ///
    /// During a drag (decision 256) the canvas moves the dragged items' existing drawing by `drag`'s translation on
    /// every frame, without a new scene; the caller rebuilds the scene, with the live check's overlays, when
    /// `SceneRebuildSchedule` says so, and always when the drag ends.
    struct PlanCanvas: View {
        /// What to draw beyond the plan itself.
        struct Detail: OptionSet, Sendable {
            let rawValue: Int

            /// Text: the title, labels, tags and widths.
            static let text = Detail(rawValue: 1 << 0)
            /// Dimension lines, rulers, the origin marker, the scale bar, the axis marker, the legend and leaders.
            static let annotations = Detail(rawValue: 1 << 1)

            static let full: Detail = [.text, .annotations]
            /// For thumbnails: the room and its items alone, fitted to the floor rather than the whole canvas.
            static let thumbnail: Detail = []
        }

        /// Items whose drawing moves with a drag: the dragged item and anything resting on it.
        struct Drag: Sendable, Equatable {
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

        @Environment(\.colorScheme) private var colorScheme

        init(
            scene: PlanScene, detail: Detail = .full, zoom: Double = 1, pan: CGSize = .zero, drag: Drag? = nil,
            region: PlanScene.Rect? = nil
        ) {
            self.scene = scene
            self.detail = detail
            self.zoom = zoom
            self.pan = pan
            self.drag = drag
            self.region = region
        }

        var body: some View {
            let theme = colorScheme == .dark ? PlanTheme.dark : PlanTheme.light
            let painter = PlanPainter(scene: scene, detail: detail, theme: theme, drag: drag, fitted: region)
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PlanPainter.color(theme.background)))
                painter.draw(in: &context, size: size, zoom: zoom, pan: pan)
            }
        }
    }

    /// The drawing itself, apart from the view, so it can be tested and reused.
    struct PlanPainter {
        let scene: PlanScene
        let detail: PlanCanvas.Detail
        let theme: PlanTheme
        let drag: PlanCanvas.Drag?
        /// The bounds of the floor's outline, which the builder always draws first.
        let floorBounds: PlanScene.Rect?
        /// The part of a full plan fitted to the view, in place of the whole canvas (decision 298).
        let fitted: PlanScene.Rect?

        init(
            scene: PlanScene, detail: PlanCanvas.Detail, theme: PlanTheme, drag: PlanCanvas.Drag?,
            fitted: PlanScene.Rect? = nil
        ) {
            self.scene = scene
            self.detail = detail
            self.theme = theme
            self.drag = drag
            self.fitted = fitted
            let floor = scene.elements.filter { $0.style == .floor }.compactMap { PlanPainter.bounds($0.shape) }
            floorBounds = floor.dropFirst().reduce(floor.first) { union, next in
                union.map {
                    PlanScene.Rect(
                        minX: min($0.minX, next.minX), minY: min($0.minY, next.minY), maxX: max($0.maxX, next.maxX),
                        maxY: max($0.maxY, next.maxY))
                }
            }
        }

        /// The style classes that are annotations rather than the plan: left out without `.annotations`.
        static let annotationStyles: Set<PlanScene.StyleClass> = [.dimension, .ruler, .scaleBar, .axis]

        /// The part of the scene fitted to the view: the region given, else the whole canvas, or for a thumbnail the
        /// floor's bounds with room for the walls.
        var region: PlanScene.Rect {
            let whole = PlanScene.Rect(minX: 0, minY: 0, maxX: scene.bounds.width, maxY: scene.bounds.height)
            guard !detail.contains(.annotations), let floor = floorBounds else { return fitted ?? whole }
            return floor.expanded(by: PlanScene.wallThickness * 2)
        }

        /// The annotations that sit in the canvas's corners rather than on the plan: a fitted plan leaves them out, since
        /// its region does not reach the corners (decision 298), and the dimension lines give its lengths.
        static let cornerStyles: Set<PlanScene.StyleClass> = [.scaleBar, .axis, .ruler]

        /// Whether an element is drawn at this detail.
        func includes(_ element: PlanScene.Element) -> Bool {
            if fitted != nil, PlanPainter.cornerStyles.contains(element.style) { return false }
            if case .text = element.shape { return detail.contains(.text) }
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

        func draw(in context: inout GraphicsContext, size: CGSize, zoom: Double, pan: CGSize) {
            let viewport = viewport(size: size, zoom: zoom, pan: pan)
            guard viewport.scale > 0 else { return }
            let region = region
            let origin = viewport.viewPoint(PlanScene.Point(x: 0, y: 0))
            context.translateBy(x: origin.x, y: origin.y)
            context.scaleBy(x: viewport.scale, y: viewport.scale)
            context.translateBy(x: -region.minX, y: -region.minY)

            for element in scene.elements where includes(element) {
                if let offset = dragOffset(for: element) {
                    var moved = context
                    moved.translateBy(x: offset.width, y: offset.height)
                    draw(element, in: &moved)
                } else {
                    draw(element, in: &context)
                }
            }
        }

        private func draw(_ element: PlanScene.Element, in context: inout GraphicsContext) {
            let style = theme.style(element.style)
            let stroke = StrokeStyle(
                lineWidth: style.lineWidth, lineCap: .butt, lineJoin: .round, dash: style.dash.map { CGFloat($0) })
            switch element.shape {
            case .polyline(let points):
                guard let color = style.stroke, points.count >= 2 else { return }
                context.stroke(
                    PlanPainter.lines(points, closed: false), with: .color(PlanPainter.color(color)), style: stroke)
            case .polygon(let points):
                guard points.count >= 3 else { return }
                fillAndStroke(PlanPainter.lines(points, closed: true), style: style, stroke: stroke, in: &context)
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
                let halo = theme.background
                context.withCGContext { cg in
                    PlanPainter.drawText(
                        lines, at: position, anchor: anchor, fontSize: fontSize, bold: bold, color: color, halo: halo,
                        in: cg)
                }
            }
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

        /// Text drawn as `CGPlanRasterizer` draws it: Helvetica, each line at `PlanScene.baseline`, over a halo of the
        /// background color `PlanTheme.haloWidth` wide.
        static func drawText(
            _ lines: [String], at position: PlanScene.Point, anchor: PlanScene.TextAnchor, fontSize: Double, bold: Bool,
            color: PlanTheme.Color, halo: PlanTheme.Color, in context: CGContext
        ) {
            let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, fontSize, nil)
            // The canvas has y down, so flip glyphs back upright.
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for (index, line) in lines.enumerated() {
                let baseline = PlanScene.baseline(line: index, of: lines.count, centerY: position.y, fontSize: fontSize)
                // A positive stroke width strokes without filling; it is a percentage of the font size.
                let haloLine = ctLine(line, font: font, color: halo, strokeWidth: PlanTheme.haloWidth / fontSize * 100)
                let fillLine = ctLine(line, font: font, color: color, strokeWidth: 0)
                let width = CTLineGetTypographicBounds(fillLine, nil, nil, nil)
                let x: Double
                switch anchor {
                case .start: x = position.x
                case .middle: x = position.x - width / 2
                case .end: x = position.x - width
                }
                for drawn in [haloLine, fillLine] {
                    context.textPosition = CGPoint(x: x, y: baseline)
                    CTLineDraw(drawn, context)
                }
            }
        }

        private static func ctLine(_ text: String, font: CTFont, color: PlanTheme.Color, strokeWidth: Double) -> CTLine
        {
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
            case .text: return nil
            }
            guard let first = points.first else { return nil }
            return points.reduce(PlanScene.Rect(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)) {
                PlanScene.Rect(
                    minX: min($0.minX, $1.x), minY: min($0.minY, $1.y), maxX: max($0.maxX, $1.x),
                    maxY: max($0.maxY, $1.y))
            }
        }
    }
#endif
