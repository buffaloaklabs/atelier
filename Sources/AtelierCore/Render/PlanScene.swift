import Foundation

/// A top-down plan as a display list: shapes and text in drawing order, each with a style class, in scene units.
///
/// Scene units are pixels at `PlanOptions.pixelsPerMeter`. The origin is the top-left corner of `bounds`; +x points
/// right and +y points down the page, so a room's +z maps to +y with no flip. `SVGPlanWriter` and `CGPlanRasterizer`
/// draw the same scene; neither measures anything.
public struct PlanScene: Sendable, Equatable {
    public struct Point: Sendable, Hashable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Size: Sendable, Hashable {
        public var width: Double
        public var height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    /// An axis-aligned rectangle in scene units.
    public struct Rect: Sendable, Hashable {
        public var minX: Double
        public var minY: Double
        public var maxX: Double
        public var maxY: Double

        public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
            self.minX = minX
            self.minY = minY
            self.maxX = maxX
            self.maxY = maxY
        }

        public var center: Point { Point(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }

        /// Top-left, top-right, bottom-right, bottom-left.
        public var corners: [Point] {
            [
                Point(x: minX, y: minY), Point(x: maxX, y: minY), Point(x: maxX, y: maxY), Point(x: minX, y: maxY),
            ]
        }

        /// Whether the interiors overlap; rectangles that only touch do not.
        public func intersects(_ other: Rect) -> Bool {
            minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
        }

        public func contains(_ other: Rect) -> Bool {
            other.minX >= minX && other.maxX <= maxX && other.minY >= minY && other.maxY <= maxY
        }

        /// This rectangle grown by `amount` on every side; a negative amount shrinks it.
        public func expanded(by amount: Double) -> Rect {
            Rect(minX: minX - amount, minY: minY - amount, maxX: maxX + amount, maxY: maxY + amount)
        }

        /// The smallest rectangle holding both.
        public func union(_ other: Rect) -> Rect {
            Rect(
                minX: Swift.min(minX, other.minX), minY: Swift.min(minY, other.minY),
                maxX: Swift.max(maxX, other.maxX), maxY: Swift.max(maxY, other.maxY))
        }
    }

    /// What an element depicts, which decides how every back end colors it.
    public enum StyleClass: String, Sendable, CaseIterable {
        /// The room's floor inside its outline.
        case floor
        /// A closet's floor, paler than the room's (the blueprint look; decision 1318).
        case closetFloor
        /// A closet's outline, thinner than a wall (the blueprint look; decision 1318).
        case closetWall
        case wall
        /// A door leaf, a sliding panel, or a passage's threshold.
        case opening
        case doorSwing
        case window
        case feature
        /// A fixed feature hung clear of the floor, dashed and unfilled over the others (decision 1366).
        case featureOverhead
        /// A floor-mounted item other than a rug.
        case item
        /// A wall- or surface-mounted item, drawn dashed above the floor items.
        case raisedItem
        case itemFront
        case rug
        case label
        case dimension
        case clearance
        case walkway
        /// A hard failure: solid red with a heavier stroke, and its tag.
        case violation
        /// A soft failure: amber and dashed.
        case softViolation
        case axis
        case scaleBar
        /// Coordinate ticks in meters along the top and left of the room, and the origin marker: light, so they
        /// never compete with the wall dimensions.
        case ruler
        /// A ceiling light's symbol in the blueprint look; the classic look draws it as a `raisedItem`.
        case ceilingFixture
        /// The ground behind a label on a dimension line, which interrupts the line (the blueprint look).
        case dimensionBreak
        /// A hard failure's filled tag: its box, text and leader (the blueprint look).
        case violationTag
        /// A soft failure's outlined tag: its box, text and leader (the blueprint look).
        case softViolationTag
        /// The selected item, which the studio's painter draws in place of the item's own style; the builder never
        /// emits it.
        case selection
    }

    public enum TextAnchor: String, Sendable {
        case start
        case middle
        case end
    }

    public enum Shape: Sendable, Hashable {
        /// An open line through the points.
        case polyline([Point])
        /// A closed, filled shape.
        case polygon([Point])
        /// A circular arc. Angles use the yaw convention mapped onto the page: the direction at angle θ is
        /// `(sin θ, cos θ)`, so 0 points down the page and 90 to the right, and a positive sweep turns counterclockwise
        /// as seen on the page.
        case arc(center: Point, radius: Double, startDegrees: Double, sweepDegrees: Double)
        case circle(center: Point, radius: Double)
        /// Lines of text, stacked top to bottom. `position` is the anchor's x and the vertical center of the block.
        case text(lines: [String], position: Point, anchor: TextAnchor, fontSize: Double, bold: Bool)
        /// Text turned a quarter turn counterclockwise on the page, read bottom to top: a label along a vertical
        /// dimension line. `position` and `anchor` are along the turned baseline, as `text`'s are along its own; the
        /// blueprint look only (decision 408).
        case verticalText(lines: [String], position: Point, anchor: TextAnchor, fontSize: Double, bold: Bool)
    }

    /// The surface a text sits on, whose color its halo takes in the blueprint look (decision 407); a text with none
    /// is haloed in the background, as in the classic look.
    public enum HaloSurface: String, Sendable, Hashable, CaseIterable {
        case ground
        case floor
        case closetFloor
        case rug
        case feature
        case item
        /// No halo: a tag's text, on its own box.
        case none
    }

    public struct Element: Sendable, Equatable {
        public var shape: Shape
        public var style: StyleClass
        /// The ID of the wall, opening, feature or item the element depicts, if any; `CabinetRun.id` for a run's label.
        public var subject: String?
        /// For text in the blueprint look, the surface under it, whose color its halo takes; `nil` otherwise.
        public var halo: HaloSurface?

        public init(_ shape: Shape, style: StyleClass, subject: String? = nil, halo: HaloSurface? = nil) {
            self.shape = shape
            self.style = style
            self.subject = subject
            self.halo = halo
        }
    }

    /// The canvas, from (0, 0) to (`width`, `height`).
    public var bounds: Size
    /// Back to front.
    public var elements: [Element]
    /// The colors an SVG of this scene uses; the PNG is always light.
    public var theme: PlanOptions.Theme
    /// How the scene is drawn: the classic look models see, or the studio's blueprint (decision 405).
    public var look: PlanOptions.Look
    /// The subjects whose labels could not be placed clear of every other label, wall and dimension line. Each is
    /// still drawn, at the best spot found; callers and tests can see which.
    public var unplacedLabels: [String]
    /// Where the room sits on the canvas, for hit-testing in room meters; `nil` only for a scene built by hand, since
    /// `PlanSceneBuilder` always sets it.
    public var frame: PlanFrame?
    /// The `PlanOptions.textScale` the scene was built at; the back ends draw every text's halo this much wider, the
    /// fixed-size corner annotations' too (decision 420).
    public var textScale: Double

    public init(
        bounds: Size,
        elements: [Element],
        theme: PlanOptions.Theme = .automatic,
        unplacedLabels: [String] = [],
        frame: PlanFrame? = nil,
        look: PlanOptions.Look = .classic,
        textScale: Double = 1
    ) {
        self.bounds = bounds
        self.elements = elements
        self.theme = theme
        self.look = look
        self.unplacedLabels = unplacedLabels
        self.frame = frame
        self.textScale = textScale
    }

    /// How thick walls are drawn, in scene units.
    public static let wallThickness = 6.0

    /// The box an item is drawn as at `pixelsPerMeter`, in room meters. A wall-mounted item is a bar along its wall,
    /// starting at the wall stroke's face on the room side and at least 4 scene units deep, so the wall line never
    /// hides it; anything else is its footprint.
    public static func drawnBox(of item: PlacedItem, pixelsPerMeter: Double) -> OrientedBox {
        let box = item.footprint
        guard item.mount == .wall else { return box }
        let face = wallThickness / 2 / pixelsPerMeter
        let depth = max(box.depth, 4 / pixelsPerMeter)
        let back = box.center - box.forward * (box.depth / 2)
        return OrientedBox(
            center: back + box.forward * (face + depth / 2), width: box.width, depth: depth, yawDegrees: box.yawDegrees)
    }

    /// The box a click, a drop or a selection rectangle on the plan finds an item by: its footprint and what is drawn
    /// of it (decision 2005). A wall-mounted item's bar is drawn off its footprint, so its box runs from the
    /// footprint's back to the bar's front, over the wall's stroke between them.
    public static func hitBox(of item: PlacedItem, pixelsPerMeter: Double) -> OrientedBox {
        let box = item.footprint
        guard item.mount == .wall else { return box }
        let drawn = drawnBox(of: item, pixelsPerMeter: pixelsPerMeter)
        let back = box.center - box.forward * (box.depth / 2)
        let front = drawn.center + drawn.forward * (drawn.depth / 2)
        return OrientedBox(
            center: (back + front) * 0.5, width: box.width, depth: (front - back).length, yawDegrees: box.yawDegrees)
    }

    /// The box every element covers but those of `leftOut` (a text block by `textBox`, a stroke by half the wall
    /// thickness beyond its points), or `nil` when none is left: the drawing without the canvas's empty margin, which a
    /// view fits to its pane (decision 298).
    public func contentBounds(leavingOut leftOut: Set<StyleClass> = []) -> Rect? {
        var union: Rect?
        for element in elements where !leftOut.contains(element.style) {
            let box: Rect?
            switch element.shape {
            case .polyline(let points), .polygon(let points):
                guard let first = points.first else { continue }
                box = points.reduce(Rect(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)) {
                    Rect(
                        minX: Swift.min($0.minX, $1.x), minY: Swift.min($0.minY, $1.y),
                        maxX: Swift.max($0.maxX, $1.x), maxY: Swift.max($0.maxY, $1.y))
                }.expanded(by: PlanScene.wallThickness / 2)
            case .circle(let center, let radius), .arc(let center, let radius, _, _):
                box = Rect(
                    minX: center.x - radius, minY: center.y - radius, maxX: center.x + radius, maxY: center.y + radius)
            case .text(let lines, let position, let anchor, let fontSize, _):
                box = PlanScene.textBox(
                    lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: look == .blueprint)
            case .verticalText(let lines, let position, let anchor, let fontSize, _):
                box = PlanScene.verticalTextBox(
                    lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: look == .blueprint)
            }
            if let box { union = union.map { $0.union(box) } ?? box }
        }
        return union
    }

    /// The point at `degrees` (yaw convention: 0 down the page, 90 to the right) on a circle.
    public static func arcPoint(center: Point, radius: Double, degrees: Double) -> Point {
        let radians = degrees * .pi / 180
        return Point(x: center.x + sin(radians) * radius, y: center.y + cos(radians) * radius)
    }

    /// Line height as a multiple of the font size.
    public static let lineHeight = 1.2

    /// The baseline of line `index` of a text block of `lineCount` lines centered vertically on `centerY`.
    public static func baseline(line index: Int, of lineCount: Int, centerY: Double, fontSize: Double) -> Double {
        let top = centerY - Double(lineCount) * lineHeight * fontSize / 2
        return top + (Double(index) + 0.5) * lineHeight * fontSize + 0.35 * fontSize
    }

    /// An estimate of the box a text block covers, generous enough for common sans-serif fonts. Placement uses it so
    /// that the scene is the same whatever font a back end draws with.
    public static func textBox(lines: [String], at position: Point, anchor: TextAnchor, fontSize: Double) -> Rect {
        textBox(lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: false)
    }

    /// Width estimate of the blueprint look's monospaced text: every character 0.62 em (SF Mono and Menlo advance
    /// 0.60 to 0.602).
    public static let monospacedAdvance = 0.62

    /// `textBox`, measuring each character at `monospacedAdvance` when `monospaced`, as the blueprint look draws it.
    public static func textBox(
        lines: [String], at position: Point, anchor: TextAnchor, fontSize: Double, monospaced: Bool
    ) -> Rect {
        let width = lines.map { estimatedWidth($0, fontSize: fontSize, monospaced: monospaced) }.max() ?? 0
        let height = Double(lines.count) * lineHeight * fontSize
        let minX: Double
        switch anchor {
        case .start: minX = position.x
        case .middle: minX = position.x - width / 2
        case .end: minX = position.x - width
        }
        return Rect(minX: minX, minY: position.y - height / 2, maxX: minX + width, maxY: position.y + height / 2)
    }

    /// The box of turned text: `textBox` turned a quarter turn counterclockwise about `position`, so its width is the
    /// text's height and its height the text's width.
    public static func verticalTextBox(
        lines: [String], at position: Point, anchor: TextAnchor, fontSize: Double, monospaced: Bool
    ) -> Rect {
        let flat = textBox(lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: monospaced)
        // Turning (dx, dy) about the position to (dy, -dx).
        return Rect(
            minX: position.x + (flat.minY - position.y), minY: position.y - (flat.maxX - position.x),
            maxX: position.x + (flat.maxY - position.y), maxY: position.y - (flat.minX - position.x))
    }

    /// The estimated width of a line, monospaced or in the classic look's proportional estimate.
    static func estimatedWidth(_ text: String, fontSize: Double, monospaced: Bool) -> Double {
        monospaced ? Double(text.count) * monospacedAdvance * fontSize : estimatedWidth(text, fontSize: fontSize)
    }

    /// Per-character advance widths, in ems, close to Helvetica's and rounded up.
    static func estimatedWidth(_ text: String, fontSize: Double) -> Double {
        var ems = 0.0
        for character in text {
            switch character {
            case "i", "j", "l", "'", "′", "″", "|", ".", ",", ":", ";", "!": ems += 0.28
            case "f", "t", "r", " ", "-", "(", ")", "/": ems += 0.36
            case "m", "w", "M", "W": ems += 0.86
            case "½": ems += 0.86
            case _ where character.isUppercase: ems += 0.70
            case _ where character.isNumber: ems += 0.58
            default: ems += 0.57
            }
        }
        return ems * fontSize
    }
}

extension PlanScene.Shape {
    /// The lines of a text, or `nil` for a shape that is not text; the one test for "is this text".
    public var textLines: [String]? {
        switch self {
        case .text(let lines, _, _, _, _), .verticalText(let lines, _, _, _, _): return lines
        default: return nil
        }
    }
}
