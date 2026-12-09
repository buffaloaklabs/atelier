#if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
    import CoreGraphics
    import CoreText
    import Foundation
    import ImageIO

    /// Draws a `PlanScene` into a PNG, the form models are shown (they do not accept SVG).
    ///
    /// Always uses the light theme, so the picture never depends on a viewer's appearance setting. CoreText draws the
    /// text and ImageIO encodes the PNG: CoreGraphics alone can do neither.
    public enum CGPlanRasterizer {
        /// The scene as PNG data at `scale` pixels per scene unit, or `nil` when `scale` is not a positive finite
        /// number or drawing fails. A classic scene is always drawn in `PlanTheme.light`; `dark` is read only for a
        /// blueprint scene, for a person's review of it (decision 405). Every model path leaves it false.
        public static func png(_ scene: PlanScene, scale: Double = 1, dark: Bool = false) -> Data? {
            guard scale.isFinite, scale > 0 else { return nil }
            let width = Int((scene.bounds.width * scale).rounded(.up))
            let height = Int((scene.bounds.height * scale).rounded(.up))
            guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }

            let theme = (scene.look == .classic ? PlanTheme.light : PlanTheme.theme(for: scene.look, dark: dark))
                .scalingTextHalo(by: scene.textScale)
            context.setFillColor(cgColor(theme.background))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            // Scene y points down the page; CoreGraphics' points up.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(-scale))
            context.setLineJoin(.round)
            for element in scene.elements {
                draw(element, in: context, theme: theme, monospaced: scene.look == .blueprint)
            }

            guard let image = context.makeImage() else { return nil }
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    data as CFMutableData, "public.png" as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return data as Data
        }

        private static func draw(
            _ element: PlanScene.Element, in context: CGContext, theme: PlanTheme, monospaced: Bool
        ) {
            let style = theme.style(element.style)
            context.saveGState()
            defer { context.restoreGState() }
            context.setLineWidth(CGFloat(style.lineWidth))
            context.setLineDash(phase: 0, lengths: style.dash.map { CGFloat($0) })
            if let stroke = style.stroke { context.setStrokeColor(cgColor(stroke)) }
            if let fill = style.fill { context.setFillColor(cgColor(fill)) }

            switch element.shape {
            case .polyline(let points):
                guard style.stroke != nil, points.count >= 2 else { return }
                context.addLines(between: points.map(cgPoint))
                context.strokePath()
            case .polygon(let points):
                guard points.count >= 3 else { return }
                fillAndStroke(style, in: context) {
                    context.addLines(between: points.map(cgPoint))
                    context.closePath()
                }
            case .circle(let center, let radius):
                fillAndStroke(style, in: context) {
                    context.addEllipse(
                        in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
                }
            case .arc(let center, let radius, let startDegrees, let sweepDegrees):
                guard style.stroke != nil else { return }
                let steps = max(Int(abs(sweepDegrees) / 3), 2)
                let points = (0...steps).map { step in
                    PlanScene.arcPoint(
                        center: center, radius: radius,
                        degrees: startDegrees + sweepDegrees * Double(step) / Double(steps))
                }
                context.addLines(between: points.map(cgPoint))
                context.strokePath()
            case .text(let lines, let position, let anchor, let fontSize, let bold):
                drawText(
                    lines, at: position, anchor: anchor, fontSize: fontSize, bold: bold,
                    color: style.text ?? style.stroke ?? PlanTheme.Color(0x000000), halo: theme.halo(on: element.halo),
                    haloWidth: theme.textHalo, monospaced: monospaced, in: context)
            case .verticalText(let lines, let position, let anchor, let fontSize, let bold):
                // Turned a quarter turn counterclockwise on the page about its position (decision 408).
                context.saveGState()
                context.translateBy(x: position.x, y: position.y)
                context.rotate(by: -.pi / 2)
                drawText(
                    lines, at: PlanScene.Point(x: 0, y: 0), anchor: anchor, fontSize: fontSize, bold: bold,
                    color: style.text ?? style.stroke ?? PlanTheme.Color(0x000000), halo: theme.halo(on: element.halo),
                    haloWidth: theme.textHalo, monospaced: monospaced, in: context)
                context.restoreGState()
            }
        }

        private static func fillAndStroke(_ style: PlanTheme.Style, in context: CGContext, path: () -> Void) {
            if style.fill != nil {
                path()
                context.fillPath()
            }
            if style.stroke != nil {
                path()
                context.strokePath()
            }
        }

        private static func drawText(
            _ lines: [String],
            at position: PlanScene.Point,
            anchor: PlanScene.TextAnchor,
            fontSize: Double,
            bold: Bool,
            color: PlanTheme.Color,
            halo: PlanTheme.Color?,
            haloWidth: Double,
            monospaced: Bool,
            in context: CGContext
        ) {
            // The blueprint look's text is Menlo, its bold Menlo-Bold (decision 407).
            let name = monospaced ? (bold ? "Menlo-Bold" : "Menlo") : (bold ? "Helvetica-Bold" : "Helvetica")
            let font = CTFontCreateWithName(name as CFString, CGFloat(fontSize), nil)
            // The context is flipped, so flip glyphs back upright.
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

        private static func cgColor(_ color: PlanTheme.Color) -> CGColor {
            CGColor(
                srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255,
                alpha: CGFloat(color.alpha))
        }

        private static func cgPoint(_ point: PlanScene.Point) -> CGPoint {
            CGPoint(x: point.x, y: point.y)
        }
    }
#endif
