import Foundation

/// What a plan shows and how large it is drawn.
public struct PlanOptions: Sendable, Equatable {
    /// Which colors the SVG uses. The PNG always uses `light`, since models read it.
    public enum Theme: String, Sendable, CaseIterable {
        /// Light, and dark under `prefers-color-scheme: dark`.
        case automatic
        case light
        case dark
    }

    /// How a plan is drawn: `.classic`, the look models, eval reports and the CLI's default see, or `.blueprint`, the
    /// studio's (decision 405).
    public enum Look: String, Sendable, CaseIterable {
        case classic
        case blueprint
    }

    /// Which of a report's clearance zones and walkways to draw.
    public enum ClearanceDisplay: String, Sendable, CaseIterable {
        case none
        /// Those of findings that did not pass.
        case failing
        case all
    }

    /// Which of a report's clearance zones and walkways to draw. Violations are drawn whenever the report has
    /// failures, whatever this says.
    public var showClearances: ClearanceDisplay
    /// Draw a dimension line along every wall and put its length in feet and inches under the wall's ID.
    public var showDimensions: Bool
    public var showWallIDs: Bool
    /// Rulers in meters along the top and left of the room, a tick every 0.5 m and a number every 1 m, and a marker
    /// at the origin (0, 0) when it is on the canvas.
    public var showCoordinateTicks: Bool
    public var pixelsPerMeter: Double
    /// Meters of canvas on every side of the room's outline, which holds the wall and opening labels, the title, the
    /// scale bar and the axis marker.
    public var margin: Double
    public var theme: Theme
    /// The title and, with a report, the status line under it ("VALID · soft score 0.97"). The studio leaves them
    /// out, since its inspector shows both (decision 260).
    public var showTitle: Bool
    /// The legend naming each kind of overlay drawn. The studio leaves it out (decision 260).
    public var showLegend: Bool
    /// The classic look or the blueprint one (decision 405).
    public var look: Look
    /// The failure tags and a walkway's width at its narrowest point, in either look; `false` leaves them out and keeps
    /// the failing areas and outlines (decision 410).
    public var showTags: Bool
    /// How large the text placed on the plan is drawn, as a multiple of its usual size: item, wall, opening and feature
    /// labels, failure tags and widths, with the gaps and boxes measured from them. The studio sets it from its canvas's
    /// fitted scale so that text keeps about one size on screen (decision 420); everything else draws at 1, the
    /// default, which leaves every scene as it was. The title, scale bar, axis marker, rulers and legend, which the
    /// studio does not draw on its canvas, keep their sizes, though the back ends widen every text's halo by it,
    /// theirs included. Spacing measured in meters does not scale.
    public var textScale: Double
    /// The plan outlines of the catalog's pieces, by piece ID: in the blueprint look an item naming one of them is drawn
    /// as that outline, stretched to the item's size and placed by its pose, in place of its rectangle (decision 426).
    /// Empty by default, and read by no other look, so every other plan is unchanged.
    public var pieceOutlines: [String: PieceOutline]
    /// What to call the catalog's pieces, by piece ID: in the blueprint look an item naming one of them is labeled with
    /// that name in place of its ID, and with its ID's number too when another item on the plan has the same name
    /// (decision 1886). Empty by default, and read by no other look, so every other plan is unchanged.
    public var pieceNames: [String: String]
    /// Places the blueprint look's labels off the furniture and looks no further, in place of also trying them anywhere
    /// and keeping the better (decision 2127): a plan drawn again and again during a drag, which must be quick and whose
    /// labels must not all move at once. Read by no other look.
    public var placesLabelsOnce: Bool

    public init(
        showClearances: ClearanceDisplay = .failing,
        showDimensions: Bool = true,
        showWallIDs: Bool = true,
        showCoordinateTicks: Bool = true,
        pixelsPerMeter: Double = 100,
        margin: Double = 1.5,
        theme: Theme = .automatic,
        showTitle: Bool = true,
        showLegend: Bool = true,
        look: Look = .classic,
        showTags: Bool = true,
        textScale: Double = 1,
        pieceOutlines: [String: PieceOutline] = [:],
        pieceNames: [String: String] = [:],
        placesLabelsOnce: Bool = false
    ) {
        self.showClearances = showClearances
        self.showDimensions = showDimensions
        self.showWallIDs = showWallIDs
        self.showCoordinateTicks = showCoordinateTicks
        self.pixelsPerMeter = pixelsPerMeter
        self.margin = margin
        self.theme = theme
        self.showTitle = showTitle
        self.showLegend = showLegend
        self.look = look
        self.showTags = showTags
        self.textScale = textScale
        self.pieceOutlines = pieceOutlines
        self.pieceNames = pieceNames
        self.placesLabelsOnce = placesLabelsOnce
    }

    /// The label sizes the builder tries in `look`, largest first, at a text scale of 1 (decision 407).
    public static func labelSizes(for look: Look) -> [Double] {
        look == .blueprint ? SceneBuilder.blueprintLabelSizes : SceneBuilder.labelSizes
    }
}

/// Builds the `PlanScene` of a room, optionally with a layout and its rule report (spec section 7).
///
/// Every plan shows the walls with gaps at openings, door swings, wall IDs with their lengths, opening IDs with their
/// kind in words ("DOOR door-1"), fixed features, each item's outline with a front marker and its ID, a scale bar, an
/// axis marker and a title. With a report it also shows clearance zones and walkways, and draws in the violation style
/// the items named by failing hard findings and the overlays of every failing finding.
///
/// Labels are placed clear of each other whenever a spot exists; one that cannot be is drawn at the best spot found and
/// listed in `PlanScene.unplacedLabels`. An item at least 0.5 m on its short side is labeled inside its outline when
/// the text fits clear of other items; any other item gets its label outside, joined to it by a leader line.
public enum PlanSceneBuilder {
    public static func build(room: Room, layout: Layout?, report: RuleReport?, options: PlanOptions) -> PlanScene {
        let builder = SceneBuilder(room: room, layout: layout?.measurable, report: report, options: options)
        var plain = builder
        guard builder.isBlueprint else { return plain.build() }
        // Labels off the furniture, unless that leaves more of them with no clean spot (decision 2123).
        var clear = builder
        clear.keepsLabelsOffItems = true
        let scene = clear.build()
        guard !scene.unplacedLabels.isEmpty, !options.placesLabelsOnce else { return scene }
        let other = plain.build()
        return other.unplacedLabels.count < scene.unplacedLabels.count ? other : scene
    }
}

/// The builder's working state. Geometry is converted to scene units first and placed there.
struct SceneBuilder {
    let room: Room
    /// The layout and the report drawn: the classic look leaves out what stands in a closet and the findings about it
    /// (decision 1318).
    let layout: Layout?
    let report: RuleReport?
    /// The report as given, whose verdict and score the line under the title states.
    let verdict: RuleReport?
    let options: PlanOptions
    /// The closets drawn: the room's in the blueprint look, none in the classic one (decision 1318).
    let closets: [Closet]
    /// The fixed features drawn: the room's, then those built into the closets drawn (decision 1812).
    let features: [FixedFeature]
    /// Room meters to scene units: `PlanFrame` holds the origin, the margin actually used and the scale.
    let frame: PlanFrame
    var origin: Vec2 { frame.origin }
    var scale: Double { frame.pixelsPerMeter }
    var margin: Double { frame.margin }
    var bounds: PlanScene.Size

    var placer: LabelPlacer
    var layers = Layers()
    /// What the scale bar and the axis marker cover, so the legend can be laid out against them.
    var scaleBarArea = PlanScene.Rect(minX: 0, minY: 0, maxX: 0, maxY: 0)
    var axisArea = PlanScene.Rect(minX: 0, minY: 0, maxX: 0, maxY: 0)
    /// Whether a label with a leader takes smaller type before it covers another item or a feature (decision 2123).
    var keepsLabelsOffItems = false
    /// Subjects whose labels had to be placed without a clean spot.
    var unplacedLabels: [String] = []
    /// Where each leader so far starts from (its item's center) and which way its label lies.
    var leaderOrigins: [(center: Vec2, direction: Vec2)] = []
    /// Text a report puts beside a shape: a hard failure's tag, or a width at a walkway's narrowest point. Placed after
    /// every item and feature label.
    var annotationLabels: [(lines: [String], subject: String, box: OrientedBox, style: PlanScene.StyleClass)] = []
    /// The blueprint look's tags, hard ones first (decision 410).
    var tags: [BlueprintTag] = []
    /// Each wall's dimension line in scene units, by wall ID.
    var dimensionLineByWall: [String: Segment] = [:]
    /// The closets drawn, in scene units, in the order of `closets`.
    var closetShapes: [ClosetShape] = []
    /// The runs of two or more cabinets, each labeled once.
    var cabinetRunLabels: [CabinetRunLabel] = []

    /// The label sizes to try, largest first, before placing a label where it overlaps: 10, 9 and 8 in the classic
    /// look, 10.5, 9.5 and 8.5 in the blueprint one's monospaced text (decision 407).
    static let labelSizes = [10.0, 9.0, 8.0]
    static let blueprintLabelSizes = [10.5, 9.5, 8.5]
    var labelSizes: [Double] { PlanOptions.labelSizes(for: options.look).map { $0 * textScale } }
    /// `PlanOptions.textScale` (decision 420).
    var textScale: Double { options.textScale }
    var isBlueprint: Bool { options.look == .blueprint }

    /// A text block's box as this look measures it.
    func textBox(
        lines: [String], at position: PlanScene.Point, anchor: PlanScene.TextAnchor, fontSize: Double
    ) -> PlanScene.Rect {
        PlanScene.textBox(lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: isBlueprint)
    }
    static let minimumInsideLabelSide = 0.5
    /// The blueprint look labels an item inside itself from 2 ft on its short side (decision 409).
    static let blueprintMinimumInsideLabelSide = 0.6096
    var minimumInsideLabelSide: Double {
        isBlueprint ? SceneBuilder.blueprintMinimumInsideLabelSide : SceneBuilder.minimumInsideLabelSide
    }

    struct Layers {
        var floor: [PlanScene.Element] = []
        var clearances: [PlanScene.Element] = []
        var features: [PlanScene.Element] = []
        /// Fixed features hung clear of the floor, over those standing on it (decision 1366).
        var overheadFeatures: [PlanScene.Element] = []
        var rugs: [PlanScene.Element] = []
        var items: [PlanScene.Element] = []
        var raisedItems: [PlanScene.Element] = []
        /// Floor items' front markers, above surface items and ceiling-light symbols so nothing covers them.
        var fronts: [PlanScene.Element] = []
        /// Closets' outlines, over the fixed features and under the walls.
        var closetWalls: [PlanScene.Element] = []
        var walls: [PlanScene.Element] = []
        /// Wall-mounted items, drawn above the walls so the wall stroke does not hide them.
        var wallItems: [PlanScene.Element] = []
        var walkways: [PlanScene.Element] = []
        /// Soft failures, under the hard ones.
        var softViolations: [PlanScene.Element] = []
        /// Hard failures.
        var violations: [PlanScene.Element] = []
        var dimensions: [PlanScene.Element] = []
        /// The scale bar, axis marker, rulers, origin marker and legend swatches.
        var annotations: [PlanScene.Element] = []
        var leaders: [PlanScene.Element] = []
        var text: [PlanScene.Element] = []

        var all: [PlanScene.Element] {
            floor + clearances + rugs + items + features + overheadFeatures + closetWalls + raisedItems + fronts
                + walls + wallItems + walkways + softViolations + violations + dimensions + annotations + leaders + text
        }
    }

    init(room: Room, layout: Layout?, report: RuleReport?, options: PlanOptions) {
        self.room = room
        self.verdict = report
        self.options = options
        if options.look == .blueprint {
            self.layout = layout
            self.report = report
            self.closets = room.closets ?? []
        } else {
            (self.layout, self.report) = SceneBuilder.withoutClosets(layout, report, in: room)
            self.closets = []
        }
        self.features = room.fixedFeatures + closets.flatMap { $0.fixedFeatures ?? [] }
        let box = PlanFrame.drawnBox(of: room, look: options.look)
        let frame = PlanFrame(room: room, options: options)
        self.frame = frame
        self.bounds = PlanScene.Size(
            width: (box.width + 2 * frame.margin) * options.pixelsPerMeter,
            height: (box.depth + 2 * frame.margin) * options.pixelsPerMeter)
        self.placer = LabelPlacer(
            canvas: PlanScene.Rect(minX: 0, minY: 0, maxX: bounds.width, maxY: bounds.height))
    }

    // MARK: Coordinates

    /// A room point in scene units, as a `Vec2` so geometry helpers apply.
    func px(_ point: Vec2) -> Vec2 {
        let scenePoint = frame.scenePoint(point)
        return Vec2(x: scenePoint.x, z: scenePoint.y)
    }

    func point(_ scenePoint: Vec2) -> PlanScene.Point {
        PlanScene.Point(x: scenePoint.x, y: scenePoint.z)
    }

    func scenePoint(_ roomPoint: Vec2) -> PlanScene.Point {
        point(px(roomPoint))
    }

    // MARK: Build

    mutating func build() -> PlanScene {
        let outline = room.outline.map(px)
        layers.floor.append(PlanScene.Element(.polygon(outline.map(point)), style: .floor))
        placer.barriers += polygonEdges(outline)
        addClosets()

        addTitleScaleBarAndAxisMarker()
        if options.showCoordinateTicks { addCoordinateTicks() }
        addWalls()
        addOverlays()
        if options.showLegend { addLegend() }
        addFeatures()
        addItems()
        if isBlueprint {
            // The dimension lines first, so the opening labels between them and the walls keep off them.
            addDimensionLines()
            addBlueprintOpeningLabels()
            addBlueprintWallLabels()
        } else {
            addOpeningLabels()
            addDimensionLines()
            addWallLabels()
        }
        // Items before features: a feature is large and can take its label wherever an item's leader leaves room,
        // while a wall-mounted item over it (a TV over a fireplace) has only one way out.
        addItemLabels()
        addClosetLabels()
        addFeatureLabels()
        for annotation in annotationLabels {
            placeLeader(
                annotation.lines, subject: annotation.subject, box: annotation.box, style: annotation.style,
                sizes: [9 * textScale, 8 * textScale], bold: true)
        }
        // Hard tags before soft ones, each kind in the order found (decision 410).
        for tag in tags.filter(\.hard) + tags.filter({ !$0.hard }) {
            placeTag(tag)
        }
        if isBlueprint { setHalos() }
        return PlanScene(
            bounds: bounds, elements: layers.all, theme: options.theme, unplacedLabels: orderedUnique(unplacedLabels),
            frame: frame, look: options.look, textScale: options.textScale)
    }

    // MARK: Title, scale bar, axis marker

    mutating func addTitleScaleBarAndAxisMarker() {
        let left = 0.25 * scale
        var title = room.name
        if let layout { title += " — \(layout.name)" }
        if options.showTitle {
            addFixedText([title], at: PlanScene.Point(x: left, y: 0.25 * scale), anchor: .start, size: 13, bold: true)
        }
        if options.showTitle, let report = verdict {
            let failing = orderedUnique(
                report.findings.filter { $0.severity == .hard && $0.status == .fail }.map {
                    RuleCatalog.displayName(of: $0.ruleID)
                })
            var status = report.isValid ? "VALID" : "INVALID, fails \(failing.joined(separator: ", "))"
            status += String(format: " · soft score %.2f", report.softScore)
            addFixedText(
                [status], at: PlanScene.Point(x: left, y: 0.25 * scale + 17), anchor: .start, size: 11, bold: false,
                style: report.isValid ? .label : .violation)
        }

        // Scale bar: four feet in one-foot blocks, bottom left.
        let foot = Length.metersPerFoot * scale
        let barY = bounds.height - 0.4 * scale
        let barHeight = 6.0
        for block in 0..<4 {
            let x = left + Double(block) * foot
            let corners = [
                PlanScene.Point(x: x, y: barY), PlanScene.Point(x: x + foot, y: barY),
                PlanScene.Point(x: x + foot, y: barY + barHeight), PlanScene.Point(x: x, y: barY + barHeight),
            ]
            layers.annotations.append(
                PlanScene.Element(
                    block.isMultiple(of: 2) ? .polygon(corners) : .polyline(corners + [corners[0]]),
                    style: .scaleBar))
        }
        for (feet, text) in [(0, "0"), (2, "2′"), (4, "4′")] {
            addFixedText(
                [text], at: PlanScene.Point(x: left + Double(feet) * foot, y: barY - 8), anchor: .middle, size: 9,
                bold: false, style: .scaleBar)
        }

        // One meter under the feet.
        let meterY = barY + barHeight + 7
        let meter = [
            PlanScene.Point(x: left, y: meterY), PlanScene.Point(x: left + scale, y: meterY),
            PlanScene.Point(x: left + scale, y: meterY + 4), PlanScene.Point(x: left, y: meterY + 4),
        ]
        layers.annotations.append(PlanScene.Element(.polygon(meter), style: .scaleBar))
        let meterLabel = PlanScene.Point(x: left + scale + 5, y: meterY + 2)
        addFixedText(["1 m"], at: meterLabel, anchor: .start, size: 9, bold: false, style: .scaleBar)
        let meterLabelBox = textBox(lines: ["1 m"], at: meterLabel, anchor: .start, fontSize: 9)
        scaleBarArea = PlanScene.Rect(
            minX: left - 6, minY: barY - 14, maxX: max(left + 4 * foot + 6, meterLabelBox.maxX), maxY: meterY + 4)

        // Axis marker: +x to the right and +z down the page, bottom right.
        let length = 0.4 * scale
        let axisOrigin = PlanScene.Point(
            x: bounds.width - 0.55 * scale - length, y: bounds.height - 0.3 * scale - length)
        layers.annotations.append(PlanScene.Element(.circle(center: axisOrigin, radius: 2.5), style: .axis))
        let xTip = PlanScene.Point(x: axisOrigin.x + length, y: axisOrigin.y)
        let zTip = PlanScene.Point(x: axisOrigin.x, y: axisOrigin.y + length)
        for (tip, direction) in [(xTip, Vec2(x: 1, z: 0)), (zTip, Vec2(x: 0, z: 1))] {
            layers.annotations.append(PlanScene.Element(.polyline([axisOrigin, tip]), style: .axis))
            let side = Vec2(x: -direction.z, z: direction.x)
            let tipVector = Vec2(x: tip.x, z: tip.y)
            let head = [tipVector, tipVector - direction * 8 + side * 4, tipVector - direction * 8 - side * 4]
            layers.annotations.append(PlanScene.Element(.polygon(head.map(point)), style: .axis))
        }
        addFixedText(
            ["+x"], at: PlanScene.Point(x: xTip.x + 5, y: xTip.y), anchor: .start, size: 11, bold: true, style: .axis)
        let zLabel = PlanScene.Point(x: zTip.x, y: zTip.y + 11)
        addFixedText(["+z"], at: zLabel, anchor: .middle, size: 11, bold: true, style: .axis)
        let xLabelBox = textBox(
            lines: ["+x"], at: PlanScene.Point(x: xTip.x + 5, y: xTip.y), anchor: .start, fontSize: 11)
        let zLabelBox = textBox(lines: ["+z"], at: zLabel, anchor: .middle, fontSize: 11)
        axisArea = PlanScene.Rect(
            minX: min(axisOrigin.x - 4, zLabelBox.minX), minY: min(axisOrigin.y - 5, xLabelBox.minY),
            maxX: xLabelBox.maxX, maxY: zLabelBox.maxY)
    }

    /// Rulers in room meters along the top and the left of the box drawn, and a marker at the room origin.
    mutating func addCoordinateTicks() {
        let box = PlanFrame.drawnBox(of: room, look: options.look)
        let topY = px(box.min).z - PlanFrame.topRulerOffset * scale
        let leftX = px(box.min).x - PlanFrame.leftRulerOffset * scale
        let startX = px(Vec2(x: box.min.x, z: box.min.z)).x
        let endX = px(Vec2(x: box.max.x, z: box.min.z)).x
        let startY = px(box.min).z
        let endY = px(Vec2(x: box.min.x, z: box.max.z)).z
        placer.barriers.append(Segment(a: Vec2(x: startX, z: topY), b: Vec2(x: endX, z: topY)))
        placer.barriers.append(Segment(a: Vec2(x: leftX, z: startY), b: Vec2(x: leftX, z: endY)))

        // Each ruler is one line that steps out and back for every tick.
        for (low, high, horizontal) in [(box.min.x, box.max.x, true), (box.min.z, box.max.z, false)] {
            var points = [horizontal ? PlanScene.Point(x: startX, y: topY) : PlanScene.Point(x: leftX, y: startY)]
            var value = (low * 2).rounded(.up) / 2
            while value <= high + 1e-9 {
                let whole = abs(value - value.rounded()) < 1e-9
                let length = whole ? 7.0 : 4.0
                if horizontal {
                    let x = px(Vec2(x: value, z: box.min.z)).x
                    points += [
                        PlanScene.Point(x: x, y: topY), PlanScene.Point(x: x, y: topY + length),
                        PlanScene.Point(x: x, y: topY),
                    ]
                    if whole {
                        addFixedText(
                            [SceneBuilder.meters(value)], at: PlanScene.Point(x: x, y: topY - 8), anchor: .middle,
                            size: 8, bold: false, style: .ruler)
                    }
                } else {
                    let y = px(Vec2(x: box.min.x, z: value)).z
                    points += [
                        PlanScene.Point(x: leftX, y: y), PlanScene.Point(x: leftX + length, y: y),
                        PlanScene.Point(x: leftX, y: y),
                    ]
                    if whole {
                        addFixedText(
                            [SceneBuilder.meters(value)], at: PlanScene.Point(x: leftX - 4, y: y), anchor: .end,
                            size: 8, bold: false, style: .ruler)
                    }
                }
                value += 0.5
            }
            points.append(horizontal ? PlanScene.Point(x: endX, y: topY) : PlanScene.Point(x: leftX, y: endY))
            layers.annotations.append(PlanScene.Element(.polyline(points), style: .ruler))
        }
        addFixedText(
            ["x (m)"], at: PlanScene.Point(x: endX + 8, y: topY), anchor: .start, size: 8, bold: false, style: .ruler)
        addFixedText(
            ["z (m)"], at: PlanScene.Point(x: leftX, y: endY + 10), anchor: .middle, size: 8, bold: false,
            style: .ruler)

        // The origin, where it is on the canvas: a small circled cross.
        let origin = px(.zero)
        guard origin.x >= 0, origin.z >= 0, origin.x <= bounds.width, origin.z <= bounds.height else { return }
        let center = point(origin)
        let arm = 7.0
        layers.annotations.append(PlanScene.Element(.circle(center: center, radius: 4), style: .ruler))
        layers.annotations.append(
            PlanScene.Element(
                .polyline([
                    PlanScene.Point(x: center.x - arm, y: center.y), PlanScene.Point(x: center.x + arm, y: center.y),
                ]),
                style: .ruler))
        layers.annotations.append(
            PlanScene.Element(
                .polyline([
                    PlanScene.Point(x: center.x, y: center.y - arm), PlanScene.Point(x: center.x, y: center.y + arm),
                ]),
                style: .ruler))
    }

    /// A whole number of meters, as the rulers print it.
    static func meters(_ value: Double) -> String {
        PlanFrame.rulerNumber(value)
    }

    mutating func addFixedText(
        _ lines: [String],
        at position: PlanScene.Point,
        anchor: PlanScene.TextAnchor,
        size: Double,
        bold: Bool,
        style: PlanScene.StyleClass = .label
    ) {
        placer.claim(textBox(lines: lines, at: position, anchor: anchor, fontSize: size))
        layers.text.append(
            PlanScene.Element(
                .text(lines: lines, position: position, anchor: anchor, fontSize: size, bold: bold), style: style))
    }

    // MARK: Walls and openings

    mutating func addWalls() {
        var chains: [[Vec2]] = []
        var current: [Vec2] = []
        for wall in room.walls {
            let start = px(wall.start)
            let end = px(wall.end)
            let direction = (end - start).normalized
            let length = wall.length * scale
            let gaps = room.openings.filter { $0.wallID == wall.id }
                .map { ($0.offset * scale, ($0.offset + $0.width) * scale) }
                .sorted { $0.0 < $1.0 }
            var pieces: [(Double, Double)] = []
            var cursor = 0.0
            for (gapStart, gapEnd) in gaps {
                if gapStart > cursor + 1e-6 { pieces.append((cursor, gapStart)) }
                cursor = max(cursor, gapEnd)
            }
            if cursor < length - 1e-6 { pieces.append((cursor, length)) }
            for (from, to) in pieces {
                let a = start + direction * from
                let b = start + direction * to
                if let last = current.last, last.distance(to: a) < 1e-6 {
                    current.append(b)
                } else {
                    if !current.isEmpty { chains.append(current) }
                    current = [a, b]
                }
            }
        }
        if !current.isEmpty { chains.append(current) }
        if chains.count > 1, let first = chains.first, let last = chains.last, let tail = last.last,
            let head = first.first, tail.distance(to: head) < 1e-6
        {
            chains[0] = last + first.dropFirst()
            chains.removeLast()
        } else if chains.count == 1, let only = chains.first, let tail = only.last, let head = only.first,
            tail.distance(to: head) < 1e-6, only.count > 2
        {
            // A room without openings: run past the first corner so it is joined like the others.
            chains[0] = only + [only[1]]
        }
        for chain in chains {
            layers.walls.append(PlanScene.Element(.polyline(chain.map(point)), style: .wall))
        }

        for opening in room.openings {
            addOpening(opening)
        }
    }

    mutating func addOpening(_ opening: Opening) {
        guard let span = opening.segment(in: room), let inward = opening.inwardNormal(in: room) else { return }
        let a = px(span.a)
        let b = px(span.b)
        let along = (b - a).normalized
        let half = PlanScene.wallThickness / 2
        let width = opening.width * scale

        // Jambs across the wall at both ends.
        let jambStyle: PlanScene.StyleClass = opening.kind == .window ? .window : .opening
        for end in [a, b] {
            layers.walls.append(
                PlanScene.Element(
                    .polyline([point(end - inward * half), point(end + inward * half)]), style: jambStyle,
                    subject: opening.id))
        }

        switch opening.kind {
        case .window:
            for offset in [-half, 0, half] {
                layers.walls.append(
                    PlanScene.Element(
                        .polyline([point(a + inward * offset), point(b + inward * offset)]), style: .window,
                        subject: opening.id))
            }
        case .passage:
            // A pass-through, set above the floor, keeps a low wall under it: drawn as that wall's two faces, so the
            // plan never shows it as a way to walk (decision 631). A passage on the floor is a plain gap.
            if !opening.isWayIn() {
                for offset in [-half, half] {
                    layers.walls.append(
                        PlanScene.Element(
                            .polyline([point(a + inward * offset), point(b + inward * offset)]), style: .opening,
                            subject: opening.id))
                }
            }
        case .door, .closetDoor:
            let swing = opening.swing
            switch swing?.style {
            case .sliding, .pocket:
                // Two overlapping panels, one on each face of the wall.
                let panel = width * 0.55
                for (from, direction, face) in [(a, along, inward), (b, -along, -inward)] {
                    let corners = [
                        from, from + direction * panel, from + direction * panel + face * half, from + face * half,
                    ]
                    layers.walls.append(
                        PlanScene.Element(
                            .polyline((corners + [from]).map(point)), style: .opening, subject: opening.id))
                }
            case .bifold:
                let into = swing?.direction == .outward ? -inward : inward
                let depth = width / 4
                let zigzag = [0.0, 0.25, 0.5, 0.75, 1.0].enumerated().map { index, fraction in
                    point(a + along * (width * fraction) + into * (index.isMultiple(of: 2) ? 0 : depth))
                }
                layers.walls.append(PlanScene.Element(.polyline(zigzag), style: .opening, subject: opening.id))
            case .hinged, nil:
                let into = swing?.direction == .outward ? -inward : inward
                // One leaf at its hinge, a pair's two half-width leaves one at each end (decision 860), or an
                // unannotated door's arc from either end, drawn without a leaf.
                for (hinge, leafWidth) in opening.hingedLeaves {
                    let radius = leafWidth * scale
                    let hingePoint = hinge == .nearStart ? a : b
                    let closed = hinge == .nearStart ? along : -along
                    let sweep = closed.rotated(byDegrees: 90).dot(into) > 0 ? 90.0 : -90.0
                    layers.walls.append(
                        PlanScene.Element(
                            .arc(
                                center: point(hingePoint), radius: radius, startDegrees: yawDegrees(of: closed),
                                sweepDegrees: sweep), style: .doorSwing, subject: opening.id))
                    if swing != nil {
                        layers.walls.append(
                            PlanScene.Element(
                                .polyline([point(hingePoint), point(hingePoint + into * radius)]), style: .opening,
                                subject: opening.id))
                    }
                    let sector = Sector(
                        center: hingePoint, radius: radius, startDegrees: yawDegrees(of: closed), sweepDegrees: sweep)
                    placer.obstacles.append(LabelPlacer.Obstacle(shape: sector.shape(), owner: nil, weight: 40))
                }
            }
        }
    }

    // MARK: Report overlays

    /// Clearances and walkways, and failures drawn by severity: a hard failure solid red with a heavier stroke and a
    /// tag beside it naming the rule and the measured value; a soft failure amber and dashed, with no tag. A
    /// measurement overlay with a label (a walkway's width at its narrowest point) gets that label in its failure's
    /// color. A finding a profile deferred or the layout ignores draws nothing.
    mutating func addOverlays() {
        guard let report else { return }
        var seen = Set<PlanScene.Shape>()
        let violatedItems = orderedUnique(
            report.findings.filter { $0.status == .fail && $0.severity == .hard }.flatMap(\.itemIDs))
        // An overlay that is just a violated item's footprint is drawn once, as that item's.
        let footprints = Set(
            violatedItems.compactMap { layout?.item($0) }.map {
                SceneBuilder.outlineKey($0.footprint.corners.map(scenePoint))
            })
        var tagged = Set<String>()
        // A deferred finding is left to the profile and an ignored one was accepted by the owner, so each draws
        // nothing, not even its clearances (decision 1408).
        for finding in report.findings where finding.status != .deferred && finding.status != .ignored {
            let failing = finding.status == .fail
            let failureStyle: PlanScene.StyleClass = finding.severity == .hard ? .violation : .softViolation
            for overlay in finding.overlays {
                let style: PlanScene.StyleClass
                switch overlay.kind {
                case .clearance:
                    guard showsClearance(of: finding) else { continue }
                    style = .clearance
                case .walkway:
                    guard showsClearance(of: finding) else { continue }
                    style = .walkway
                case .measurement, .violation:
                    guard failing else { continue }
                    style = failureStyle
                }
                let shape: PlanScene.Shape
                switch overlay.geometry {
                case .shape(let convex):
                    shape = .polygon(convex.vertices.map(scenePoint))
                case .path(let points):
                    let isArea = overlay.kind == .clearance || overlay.kind == .violation
                    shape = isArea ? .polygon(points.map(scenePoint)) : .polyline(points.map(scenePoint))
                case .segment(let segment):
                    shape = .polyline([scenePoint(segment.a), scenePoint(segment.b)])
                }
                if let label = overlay.label, style == failureStyle, options.showTags {
                    // A soft rule marking the same spot as a hard one (a walkway's narrowest point) adds nothing.
                    let box = SceneBuilder.box(around: overlay.geometry)
                    let repeated = annotationLabels.contains {
                        $0.lines == [label] && $0.box.center.distance(to: box.center) < 0.1
                    }
                    let repeatedTag = tags.contains {
                        $0.text == label && $0.box.center.distance(to: box.center) < 0.1
                    }
                    if isBlueprint, !repeatedTag {
                        // A walkway's width is a tag of its finding's kind, outside the soft tags' cap.
                        tags.append(
                            BlueprintTag(
                                text: label, subject: "\(finding.ruleID.rawValue) width", box: box,
                                hard: finding.severity == .hard))
                    } else if !isBlueprint, !repeated {
                        annotationLabels.append(([label], "\(finding.ruleID.rawValue) width", box, failureStyle))
                    }
                }
                guard seen.insert(shape).inserted else { continue }
                if case .polygon(let points) = shape, style == .violation,
                    footprints.contains(SceneBuilder.outlineKey(points))
                {
                    continue
                }
                let element = PlanScene.Element(shape, style: style)
                switch style {
                case .clearance: layers.clearances.append(element)
                case .walkway: layers.walkways.append(element)
                case .softViolation: layers.softViolations.append(element)
                default: layers.violations.append(element)
                }
            }
            // A rule failing the same way for several items (every item behind one blocked door) is tagged once,
            // beside the first; the others are outlined in red without a tag. A tag left out uses up neither key, so
            // a later finding of the rule on its item with another value is still tagged (decision 331).
            if failing && finding.severity == .hard && options.showTags, let tag = tag(for: finding) {
                let subjectKey = "\(finding.ruleID.rawValue)|\(tag.subject)"
                let textKey = "\(finding.ruleID.rawValue)|text|\(tag.text)"
                guard !tagged.contains(subjectKey), !tagged.contains(textKey) else { continue }
                tagged.insert(subjectKey)
                tagged.insert(textKey)
                if isBlueprint {
                    tags.append(BlueprintTag(text: tag.text, subject: tag.subject, box: tag.box, hard: true))
                } else {
                    annotationLabels.append(([tag.text], tag.subject, tag.box, .violation))
                }
            }
        }
        if isBlueprint && options.showTags { addSoftTags(report) }
        for id in violatedItems {
            guard let item = layout?.item(id) else { continue }
            var outline = item.footprint
            if isBlueprint {
                // Grown outward by half the stroke, so the stroke lies on the floor, not on the item's fill
                // (decisions 406 and 410).
                let grow = 2 * SceneBuilder.outlineGrowth / scale
                outline = OrientedBox(
                    center: outline.center, width: outline.width + grow, depth: outline.depth + grow,
                    yawDegrees: outline.yawDegrees)
            }
            layers.violations.append(
                PlanScene.Element(.polygon(outline.corners.map(scenePoint)), style: .violation, subject: id))
        }
    }

    /// A hard failure's tag, "rule: value" with the rule named for people (`RuleCatalog.displayName(of:)`, decision
    /// 294), and what it goes beside: the first item the finding names, else its first
    /// violation shape, else its first opening. The value is the first measurement outside its acceptable range (else
    /// the first), in feet and inches for a length, followed by what it measures when that is not a width or a clear
    /// depth (`PlanSceneBuilder.valueNoun(of:in:)`).
    func tag(for finding: RuleFinding) -> (text: String, subject: String, box: OrientedBox)? {
        let measurement =
            finding.measurements.first { measurement in
                measurement.acceptable.map { !$0.contains(measurement.value) } ?? false
            } ?? finding.measurements.first
        var text = RuleCatalog.displayName(of: finding.ruleID)
        if let measurement {
            // The blueprint look separates the rule and its value with a middle dot (decision 410).
            text += (isBlueprint ? " · " : ": ") + SceneBuilder.shortValue(measurement)
            if let noun = PlanSceneBuilder.valueNoun(of: measurement, in: finding) { text += " " + noun }
        }
        if let item = finding.itemIDs.lazy.compactMap({ self.layout?.item($0) }).first {
            return (text, item.id, drawnBox(of: item))
        }
        if let overlay = finding.overlays.first(where: { $0.kind == .violation }) {
            return (text, finding.ruleID.rawValue, SceneBuilder.box(around: overlay.geometry))
        }
        if let opening = finding.openingIDs.lazy.compactMap({ self.room.opening($0) }).first,
            let span = opening.segment(in: room)
        {
            return (text, opening.id, SceneBuilder.box(around: .segment(span)))
        }
        return nil
    }

    /// A measured value as a tag prints it: a length in feet and inches, an angle in whole degrees, a ratio to two
    /// decimals.
    static func shortValue(_ measurement: RuleMeasurement) -> String {
        switch measurement.unit {
        case .meters: Length.feetAndInches(measurement.value)
        case .degrees: String(format: "%.0f°", measurement.value)
        case .ratio: String(format: "%.2f", measurement.value)
        }
    }

    /// The axis-aligned box around an overlay's geometry, in room coordinates, at least 1 cm on a side.
    static func box(around geometry: Overlay.Geometry) -> OrientedBox {
        let points: [Vec2]
        switch geometry {
        case .shape(let shape): points = shape.vertices
        case .path(let path): points = path
        case .segment(let segment): points = [segment.a, segment.b]
        }
        let bounds = BoundingBox(enclosing: points)
        return OrientedBox(
            center: (bounds.min + bounds.max) * 0.5, width: max(bounds.width, 0.01), depth: max(bounds.depth, 0.01),
            yawDegrees: 0)
    }

    func showsClearance(of finding: RuleFinding) -> Bool {
        switch options.showClearances {
        case .none: false
        case .failing: finding.status != .pass
        case .all: true
        }
    }

    /// One swatch and name per kind of overlay drawn, hard and soft failures apart, and one for overhead features.
    /// The legend goes in the row between the scale bar and the axis marker when it fits there clear of both; otherwise
    /// the canvas grows and it goes in a row below them.
    mutating func addLegend() {
        let entries = [
            (style: PlanScene.StyleClass.clearance, name: "clearance zone", drawn: !layers.clearances.isEmpty),
            (style: .walkway, name: "walkway", drawn: !layers.walkways.isEmpty),
            (style: .violation, name: "hard failure", drawn: !layers.violations.isEmpty),
            (style: .softViolation, name: "soft failure", drawn: !layers.softViolations.isEmpty),
            (
                style: .featureOverhead, name: "overhead",
                drawn: features.contains(where: \.hangs)
            ),
        ].filter(\.drawn)
        guard !entries.isEmpty else { return }
        let swatch = 16.0
        let gap = 14.0
        let widths = entries.map { entry in
            swatch + 5 + PlanScene.estimatedWidth(entry.name, fontSize: 9, monospaced: isBlueprint)
        }
        let total = widths.reduce(0, +) + gap * Double(entries.count - 1)
        var x = scaleBarArea.maxX + gap
        var y = scaleBarArea.center.y
        let row = PlanScene.Rect(minX: x, minY: y - 7, maxX: x + total, maxY: y + 7)
        if row.intersects(axisArea.expanded(by: gap / 2)) || row.maxX > bounds.width - 4 {
            x = scaleBarArea.minX + 6
            y = max(scaleBarArea.maxY, axisArea.maxY) + 14
            bounds.height = max(bounds.height, y + 14)
        }
        for (entry, width) in zip(entries, widths) {
            let box = [
                PlanScene.Point(x: x, y: y - 5), PlanScene.Point(x: x + swatch, y: y - 5),
                PlanScene.Point(x: x + swatch, y: y + 5), PlanScene.Point(x: x, y: y + 5),
            ]
            let shape: PlanScene.Shape =
                entry.style == .walkway
                ? .polyline([PlanScene.Point(x: x, y: y), PlanScene.Point(x: x + swatch, y: y)]) : .polygon(box)
            layers.annotations.append(PlanScene.Element(shape, style: entry.style))
            addFixedText(
                [entry.name], at: PlanScene.Point(x: x + swatch + 5, y: y), anchor: .start, size: 9, bold: false)
            x += width + gap
        }
    }

    // MARK: Features and items

    mutating func addFeatures() {
        cabinetRunLabels = SceneBuilder.cabinetRunLabels(in: room, closets: closets)
        for feature in features {
            let corners = feature.footprint.corners.map(px)
            let isOverhead = feature.hangs
            var elements = [
                PlanScene.Element(
                    .polygon(corners.map(point)), style: isOverhead ? .featureOverhead : .feature, subject: feature.id)
            ]
            if feature.kind != .column, !feature.kind.isCabinetry {
                elements += frontMarker(of: feature.footprint, subject: feature.id)
            }
            // A label may cover an overhead feature, as it may a rug.
            guard !isOverhead else {
                layers.overheadFeatures += elements
                continue
            }
            layers.features += elements
            // A run's label may cover any of its cabinets.
            placer.obstacles.append(
                LabelPlacer.Obstacle(
                    shape: ConvexShape(vertices: corners), owner: cabinetRunLabel(of: feature)?.run.id ?? feature.id,
                    weight: 100))
        }
    }

    /// The label of the run the feature is in; `nil` when it is labeled on its own.
    func cabinetRunLabel(of feature: FixedFeature) -> CabinetRunLabel? {
        cabinetRunLabels.first { $0.run.memberIDs.contains(feature.id) }
    }

    mutating func addItems() {
        guard let layout else { return }
        let supports = Resting.supports(of: layout.items, tolerance: RuleConstants.standard.restingTolerance)
        // A piece under one that hides its front marker is marked before it, not over it.
        let covered = Set(
            layout.items.filter { !Stacking.needsSupport.contains($0.kind) }.compactMap { supports[$0.id] })
        for item in Self.supportsFirst(layout.items, supports: supports) {
            let box = drawnBox(of: item)
            let corners = box.corners.map(px)
            let style: PlanScene.StyleClass
            if item.kind == .rug {
                style = .rug
            } else {
                style = item.mount == .floor ? .item : .raisedItem
            }
            var elements: [PlanScene.Element]
            var front: [PlanScene.Element] = []
            if item.kind == .ceilingLight {
                elements = ceilingLightSymbol(item)
            } else if let outline = drawnOutline(of: item) {
                elements = [PlanScene.Element(.polygon(outline.map(scenePoint)), style: style, subject: item.id)]
            } else {
                elements = [PlanScene.Element(.polygon(corners.map(point)), style: style, subject: item.id)]
            }
            if item.kind.hasFront {
                front = frontMarker(of: box, subject: item.id)
            }
            switch style {
            case .rug: layers.rugs += elements + front
            case .item:
                layers.items += elements
                if covered.contains(item.id) { layers.items += front } else { layers.fronts += front }
            default:
                if item.mount == .wall {
                    layers.wallItems += elements + front
                } else {
                    layers.raisedItems += elements + front
                }
            }
            if item.kind != .rug {
                placer.obstacles.append(
                    LabelPlacer.Obstacle(shape: ConvexShape(vertices: corners), owner: item.id, weight: 100))
            }
        }
    }

    /// `items` in their own order, but each after the piece it stands on, so a stack is drawn from the bottom up
    /// (decision 1830). `supports` is `Resting.supports`'; a cycle in it is followed once.
    static func supportsFirst(_ items: [PlacedItem], supports: [String: String]) -> [PlacedItem] {
        guard !supports.isEmpty else { return items }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered: [PlacedItem] = []
        var drawn: Set<String> = []
        for item in items {
            var stack: [PlacedItem] = []
            var next: PlacedItem? = item
            while let current = next, drawn.insert(current.id).inserted {
                stack.append(current)
                // Only a raised support shares its rider's layer; one on the floor is drawn below it whatever the order.
                next = supports[current.id].flatMap { byID[$0] }.flatMap { $0.mount == .surface ? $0 : nil }
            }
            ordered += stack.reversed()
        }
        return ordered
    }

    /// In the blueprint look, the plan outline of the item's piece placed on the item, in room meters; `nil` for a
    /// wall-mounted item or a ceiling light, an item naming no piece with an outline, and in every other look
    /// (decision 426). Rules, label places and hits still read the item's box.
    func drawnOutline(of item: PlacedItem) -> [Vec2]? {
        guard isBlueprint, item.mount != .wall, item.kind != .ceilingLight, let pieceID = item.pieceID,
            let outline = options.pieceOutlines[pieceID]
        else { return nil }
        return PlanOutline.placed(outline.vertices, pieceSize: outline.size, on: item)
    }

    /// A ceiling light: the lighting-plan symbol, a circle as wide as the fixture with a cross through it.
    func ceilingLightSymbol(_ item: PlacedItem) -> [PlanScene.Element] {
        let center = scenePoint(item.position)
        let radius = min(item.size.width, item.size.depth) / 2 * scale
        let arm = radius * 0.7071
        // The blueprint look draws it as a fixture symbol of its own (decision 409).
        let style: PlanScene.StyleClass = isBlueprint ? .ceilingFixture : .raisedItem
        return [
            PlanScene.Element(.circle(center: center, radius: radius), style: style, subject: item.id),
            PlanScene.Element(
                .polyline([
                    PlanScene.Point(x: center.x - arm, y: center.y - arm),
                    PlanScene.Point(x: center.x + arm, y: center.y + arm),
                ]), style: style, subject: item.id),
            PlanScene.Element(
                .polyline([
                    PlanScene.Point(x: center.x - arm, y: center.y + arm),
                    PlanScene.Point(x: center.x + arm, y: center.y - arm),
                ]), style: style, subject: item.id),
        ]
    }

    /// The box an item is drawn and labeled as (`PlanScene.drawnBox`).
    func drawnBox(of item: PlacedItem) -> OrientedBox {
        PlanScene.drawnBox(of: item, pixelsPerMeter: scale)
    }

    /// A thick line along the front edge and a small triangle pointing out of it; in the blueprint look the triangle
    /// alone (decision 409).
    func frontMarker(of box: OrientedBox, subject: String) -> [PlanScene.Element] {
        let front = box.frontEdge
        let height = min(0.14, box.depth * 0.35, box.width * 0.35)
        let apex = front.midpoint
        let base = apex - box.forward * height
        let triangle = [apex, base + box.right * (height * 0.8), base - box.right * (height * 0.8)]
        let marker = PlanScene.Element(.polygon(triangle.map(scenePoint)), style: .itemFront, subject: subject)
        guard !isBlueprint else { return [marker] }
        return [
            PlanScene.Element(
                .polyline([scenePoint(front.a), scenePoint(front.b)]), style: .itemFront, subject: subject),
            marker,
        ]
    }

    // MARK: Labels outside the walls

    mutating func addOpeningLabels() {
        for opening in room.openings {
            guard let span = opening.segment(in: room), let inward = opening.inwardNormal(in: room) else { continue }
            let text = "\(SceneBuilder.words(for: opening)) \(opening.id)"
            placeOutside(
                [text], subject: opening.id, middle: span.midpoint, along: span.direction, outward: -inward,
                slides: [0, 0.25, -0.25, 0.5, -0.5, 0.8, -0.8, 1.2, -1.2])
        }
    }

    /// How far outside its wall a dimension line runs: 0.15 m in the classic look, 0.45 m in the blueprint one, whose
    /// wall labels ride the line (decision 408); beyond the closet behind the wall, when there is one (decision 1318).
    var dimensionOffset: Double { isBlueprint ? 0.45 : 0.15 }

    mutating func addDimensionLines() {
        if options.showDimensions {
            for wall in room.walls {
                let outward = -wall.inwardNormal
                let offset = outward * (closetReach(beyond: wall, for: dimensionBand) + dimensionOffset)
                let tick = outward * 0.06
                let a = wall.start + offset
                let b = wall.end + offset
                let line = PlanScene.Element(
                    .polyline([scenePoint(a), scenePoint(b)]), style: .dimension, subject: wall.id)
                layers.dimensions.append(line)
                for end in [a, b] {
                    layers.dimensions.append(
                        PlanScene.Element(
                            .polyline([scenePoint(end - tick), scenePoint(end + tick)]), style: .dimension,
                            subject: wall.id))
                }
                placer.barriers.append(Segment(a: px(a), b: px(b)))
                placer.dimensionLines.append(Segment(a: px(a), b: px(b)))
                dimensionLineByWall[wall.id] = Segment(a: px(a), b: px(b))
            }
        }
    }

    mutating func addWallLabels() {
        guard options.showWallIDs else { return }
        for wall in room.walls {
            var lines = [wall.id]
            if options.showDimensions { lines.append(Length.feetAndInches(wall.length)) }
            let limit = wall.length / 2
            let slides = [0, 0.3, -0.3, 0.6, -0.6, 0.9, -0.9, 1.3, -1.3, 1.8, -1.8].filter { abs($0) <= limit }
            placeOutside(
                lines, subject: wall.id, middle: wall.segment.midpoint, along: wall.segment.direction,
                outward: -wall.inwardNormal, slides: slides)
        }
    }

    /// Places a label on the far side of a wall from the room, pushed away from the wall and slid along it until it
    /// fits; at `lastResort`'s spot, already known to be clear, when it fits nowhere there.
    mutating func placeOutside(
        _ lines: [String],
        subject: String,
        middle: Vec2,
        along: Vec2,
        outward: Vec2,
        slides: [Double],
        offsets: [Double] = SceneBuilder.outsideOffsets,
        style: PlanScene.StyleClass = .label,
        lastResort: () -> LabelPlacer.Candidate? = { nil }
    ) {
        var fallback: LabelPlacer.Candidate?
        for size in labelSizes {
            let options = outsideCandidates(
                lines, size: size, middle: middle, along: along, outward: outward, slides: slides, offsets: offsets)
            fallback = fallback ?? options.first
            if let chosen = placer.choose(options, owner: nil) {
                addLabel(chosen, subject: subject, style: style)
                return
            }
        }
        if let last = lastResort() {
            addLabel(last, subject: subject, style: style)
            return
        }
        guard let fallback else { return }
        unplacedLabels.append(subject)
        addLabel(fallback, subject: subject, style: style)
    }

    mutating func addLabel(
        _ chosen: LabelPlacer.Candidate, subject: String, style: PlanScene.StyleClass = .label, bold: Bool = false,
        halo: PlanScene.HaloSurface? = nil
    ) {
        placer.claim(chosen.box)
        layers.text.append(PlanScene.Element(chosen.shape(bold: bold), style: style, subject: subject, halo: halo))
    }

    /// How far beyond a wall `placeOutside` tries a label, nearest first.
    static let outsideOffsets = [0.3, 0.5, 0.75, 1.0, 1.25]

    /// Spots beyond a wall, nearest first; `choose` takes the first free one with the least covered, so covering
    /// nothing beats being close.
    func outsideCandidates(
        _ lines: [String],
        size: Double,
        middle: Vec2,
        along: Vec2,
        outward: Vec2,
        slides: [Double],
        offsets: [Double] = SceneBuilder.outsideOffsets
    ) -> [LabelPlacer.Candidate] {
        let height = Double(lines.count) * PlanScene.lineHeight * size
        var candidates: [(cost: Double, position: PlanScene.Point, anchor: PlanScene.TextAnchor)] = []
        let nearest = offsets.first ?? 0.3
        for offset in offsets {
            for slide in slides {
                let base = px(middle + along * slide + outward * offset)
                let anchor: PlanScene.TextAnchor
                var position = point(base)
                if abs(outward.x) > 0.5 {
                    anchor = outward.x > 0 ? .start : .end
                } else {
                    anchor = .middle
                    position.y += (outward.z > 0 ? 1 : -1) * height / 2
                }
                candidates.append((abs(slide) + (offset - nearest) * 1.5, position, anchor))
            }
        }
        candidates.sort { $0.cost < $1.cost }
        return candidates.map { candidate in
            LabelPlacer.Candidate(
                lines: lines, position: candidate.position, anchor: candidate.anchor, fontSize: size, cost: 0,
                monospaced: isBlueprint)
        }
    }

    /// An opening's kind in the plan's words; a passage set above the floor is a pass-through (decision 631).
    static func words(for opening: Opening) -> String {
        opening.kind == .passage && !opening.isWayIn() ? "PASS-THROUGH" : words(for: opening.kind)
    }

    static func words(for kind: Opening.Kind) -> String {
        switch kind {
        case .door: "DOOR"
        case .window: "WINDOW"
        case .passage: "PASSAGE"
        case .closetDoor: "CLOSET DOOR"
        }
    }

    static func words(for kind: FixedFeature.Kind) -> String {
        switch kind {
        case .fireplace: "FIREPLACE"
        case .radiator: "RADIATOR"
        case .builtIn: "BUILT-IN"
        case .column: "COLUMN"
        case .closet: "CLOSET"
        case .vent: "VENT"
        case .outlet: "OUTLET"
        case .other: "FEATURE"
        case .baseCabinet: "BASE CABINET"
        case .wallCabinet: "WALL CABINET"
        case .tallCabinet: "TALL CABINET"
        case .island: "ISLAND"
        case .shelving: "SHELVING"
        }
    }

    // MARK: Labels on features and items

    mutating func addFeatureLabels() {
        var labeled: Set<String> = []
        for feature in features {
            if let label = cabinetRunLabel(of: feature) {
                if labeled.insert(label.run.id).inserted { addLabel(for: label) }
            } else {
                addFeatureLabel(feature, subject: feature.id)
            }
        }
    }

    mutating func addFeatureLabel(_ feature: FixedFeature, subject: String) {
        let word = SceneBuilder.words(for: feature.kind)
        let variants = [["\(word) \(feature.id)"], [word, feature.id]]
        let box = feature.footprint
        if placeInside(
            variants, subject: subject, box: box, hasFrontMarker: !feature.kind.isCabinetry, clearOf: overheadFronts)
        {
            return
        }
        placeLeader(variants[0], subject: subject, box: box)
    }

    mutating func addItemLabels() {
        guard let layout else { return }
        // Inside labels first, largest items first but rugs last, since rugs have the most room to spare; then
        // leaders for the rest in layout order.
        let ordered = layout.items.enumerated().sorted { first, second in
            let firstRug = first.element.kind == .rug
            let secondRug = second.element.kind == .rug
            if firstRug != secondRug { return !firstRug }
            let firstArea = first.element.size.width * first.element.size.depth
            let secondArea = second.element.size.width * second.element.size.depth
            return firstArea != secondArea ? firstArea > secondArea : first.offset < second.offset
        }.map(\.element)
        let names = itemNames(in: layout)
        func variants(_ item: PlacedItem) -> [[String]] {
            names[item.id].map(SceneBuilder.nameVariants) ?? SceneBuilder.lineVariants(item.id)
        }
        var pending: [PlacedItem] = []
        for item in ordered {
            let short = min(item.size.width, item.size.depth)
            // A ceiling light's symbol would be hidden by its own label, so it always gets a leader.
            if short >= minimumInsideLabelSide, item.kind != .ceilingLight,
                placeInside(variants(item), subject: item.id, box: drawnBox(of: item))
            {
                continue
            }
            pending.append(item)
        }
        // In the blueprint look a small item is labeled just outside itself when a spot is clear, and takes a
        // leader only when none is (decision 409).
        if isBlueprint {
            pending = pending.filter { item in
                !placeBeside(item, names[item.id].map(SceneBuilder.outsideVariants) ?? [[item.id]])
            }
        }
        for item in layout.items where pending.contains(where: { $0.id == item.id }) {
            let texts = names[item.id].map(SceneBuilder.outsideVariants) ?? [[item.id]]
            placeLeader(
                texts[0], shorter: Array(texts.dropFirst()), subject: item.id, box: drawnBox(of: item),
                isCircle: item.kind == .ceilingLight)
        }
    }

    /// The ID on one line, then split after hyphens onto two or three lines, never leaving a number alone.
    static func lineVariants(_ id: String) -> [[String]] {
        var parts: [String] = []
        for piece in id.split(separator: "-", omittingEmptySubsequences: false) {
            if let last = parts.last, piece.allSatisfy(\.isNumber) {
                parts[parts.count - 1] = last + "-" + piece
            } else if parts.isEmpty {
                parts.append(String(piece))
            } else {
                parts[parts.count - 1] += "-"
                parts.append(String(piece))
            }
        }
        var variants = [[id]]
        if parts.count >= 2 {
            let splits = (1..<parts.count).map { index in
                [parts[..<index].joined(), parts[index...].joined()]
            }
            if let best = splits.min(by: { $0.map(\.count).max()! < $1.map(\.count).max()! }) {
                variants.append(best)
            }
        }
        if parts.count >= 3 {
            variants.append([parts[0], parts[1..<(parts.count - 1)].joined(), parts[parts.count - 1]])
        }
        return variants
    }

    /// Tries to put the label inside `box`, clear of every other item and label and of its front marker. Returns
    /// whether it did. No line of it lies on a segment of `lines` unless it fits nowhere else.
    mutating func placeInside(
        _ variants: [[String]], subject: String, box: OrientedBox, hasFrontMarker: Bool = true,
        clearOf lines: [Segment]
    ) -> Bool {
        !lines.isEmpty
            && placeInside(variants, subject: subject, box: box, hasFrontMarker: hasFrontMarker, avoiding: lines)
            || placeInside(variants, subject: subject, box: box, hasFrontMarker: hasFrontMarker)
    }

    mutating func placeInside(
        _ variants: [[String]], subject: String, box: OrientedBox, hasFrontMarker: Bool = true,
        avoiding struck: [Segment] = []
    ) -> Bool {
        let shape = ConvexShape(vertices: box.corners.map(px))
        let marker = (hasFrontMarker ? frontMarker(of: box, subject: subject) : []).compactMap {
            element -> ConvexShape? in
            guard case .polygon(let points) = element.shape else { return nil }
            return ConvexShape(vertices: points.map { Vec2(x: $0.x, z: $0.y) })
        }
        let steps = [0.0, 0.2, -0.2, 0.4, -0.4, 0.6, -0.6]
        var offsets: [(Double, Double)] = []
        for u in steps {
            for v in steps {
                offsets.append((u, v))
            }
        }
        offsets.sort { ($0.0 * $0.0 + $0.1 * $0.1) < ($1.0 * $1.0 + $1.1 * $1.1) }
        for size in labelSizes {
            for lines in variants {
                for (u, v) in offsets {
                    let center = px(box.center + box.right * (u * box.width / 2) + box.forward * (v * box.depth / 2))
                    let candidate = LabelPlacer.Candidate(
                        lines: lines, position: point(center), anchor: .middle, fontSize: size, cost: 0,
                        monospaced: isBlueprint)
                    let padded = candidate.box.expanded(by: 1.5 * textScale)
                    let paddedShape = padded.shape
                    guard padded.corners.allSatisfy({ shape.contains(Vec2(x: $0.x, z: $0.y)) }) else { continue }
                    guard !marker.contains(where: { $0.overlaps(paddedShape) }) else { continue }
                    guard placer.isFree(candidate.box),
                        placer.penalty(for: candidate.box, ignoring: subject, hardOnly: true) == 0
                    else { continue }
                    guard struck.isEmpty || !SceneBuilder.strikes(candidate, struck) else { continue }
                    placer.claim(candidate.box)
                    layers.text.append(
                        PlanScene.Element(
                            .text(
                                lines: lines, position: candidate.position, anchor: .middle, fontSize: size, bold: false
                            ),
                            style: .label, subject: subject))
                    return true
                }
            }
        }
        return false
    }

    /// Puts the label beside `box` and joins it to the box's center with a leader line. Tries ever larger gaps, then
    /// smaller type; a label with no clean spot is placed at the best one found and listed in `unplacedLabels`.
    ///
    /// When another leader already starts from this item's center (a ceiling light over a coffee table), this one
    /// starts elsewhere in its own footprint, on the far side from the other label (on the circle, for a ceiling
    /// light), and prefers the opposite side for its label. `start`, in scene units, starts the leader there instead.
    /// The texts of `shorter` are tried in order when `lines` has no clean spot at any size.
    mutating func placeLeader(
        _ lines: [String],
        shorter: [[String]] = [],
        subject: String,
        box: OrientedBox,
        isCircle: Bool = false,
        style: PlanScene.StyleClass = .label,
        sizes: [Double]? = nil,
        bold: Bool = false,
        start: Vec2? = nil
    ) {
        let sizes = sizes ?? labelSizes
        let center = px(box.center)
        var anchor = start ?? center
        let avoid = sharedLeaderDirection(at: center)
        if let avoid, start == nil {
            let reach = isCircle ? min(box.width, box.depth) / 2 : min(box.width, box.depth) * 0.3
            anchor = center - avoid * (reach * scale)
        }
        var fallback: LabelPlacer.Candidate?
        let tries = ([lines] + shorter).flatMap { lines in sizes.map { (lines, $0) } }
        if keepsLabelsOffItems {
            for (lines, size) in tries {
                let clear = leaderCandidates(
                    lines, subject: subject, box: box, size: size, from: anchor, avoiding: avoid
                ).usable.filter { placer.penalty(for: $0.box, ignoring: subject, hardOnly: true) == 0 }
                if let chosen = placer.choose(clear, owner: subject) {
                    addLeader(chosen, subject: subject, from: anchor, center: center, style: style, bold: bold)
                    return
                }
            }
        }
        for (lines, size) in tries {
            let (candidates, unfiltered) = leaderCandidates(
                lines, subject: subject, box: box, size: size, from: anchor, avoiding: avoid)
            fallback = fallback ?? candidates.min { $0.cost < $1.cost } ?? unfiltered.first
            if let chosen = placer.choose(candidates, owner: subject) {
                addLeader(chosen, subject: subject, from: anchor, center: center, style: style, bold: bold)
                return
            }
        }
        guard let fallback else { return }
        unplacedLabels.append(subject)
        addLeader(fallback, subject: subject, from: anchor, center: center, style: style, bold: bold)
    }

    /// The direction of a leader already drawn from within 3 scene units of `center`, which a second one avoids.
    func sharedLeaderDirection(at center: Vec2) -> Vec2? {
        leaderOrigins.first { $0.center.distance(to: center) < 3 }?.direction
    }

    mutating func addLeader(
        _ chosen: LabelPlacer.Candidate,
        subject: String,
        from anchor: Vec2,
        center origin: Vec2,
        style: PlanScene.StyleClass = .label,
        bold: Bool = false
    ) {
        placer.claim(chosen.box)
        let center = anchor
        let end = SceneBuilder.nearestPoint(on: chosen.box, to: center)
        leaderOrigins.append((origin, (Vec2(x: chosen.box.center.x, z: chosen.box.center.y) - center).normalized))
        // Labels placed later keep off this leader.
        placer.leaders.append(Segment(a: center, b: end))
        layers.leaders.append(
            PlanScene.Element(.polyline([point(center), point(end)]), style: .label, subject: subject))
        layers.leaders.append(
            PlanScene.Element(.circle(center: point(center), radius: 1.8), style: .label, subject: subject))
        layers.text.append(
            PlanScene.Element(
                .text(
                    lines: chosen.lines, position: chosen.position, anchor: .middle, fontSize: chosen.fontSize,
                    bold: bold), style: style, subject: subject))
    }

    /// Spots around `box` in 16 directions at growing gaps, scored. A spot is dropped when the label would cover the
    /// box, or its leader would cross a wall or a ruler or run along a dimension line within 0.15 m. The score adds the
    /// gap, a cost for sitting outside the room (more near a dimension line), and a cost per dimension line, label,
    /// leader, item or feature the leader crosses.
    /// Also returns every spot before filtering, nearest first, so a label always has somewhere to go.
    func leaderCandidates(
        _ lines: [String],
        subject: String,
        box: OrientedBox,
        size: Double,
        from anchor: Vec2,
        avoiding sharedDirection: Vec2?,
        padding: PlanScene.Point = PlanScene.Point(x: 0, y: 0)
    ) -> (usable: [LabelPlacer.Candidate], unfiltered: [LabelPlacer.Candidate]) {
        let center = anchor
        let middle = px(box.center)
        let own = ConvexShape(vertices: box.corners.map(px))
        let estimate = textBox(lines: lines, at: point(center), anchor: .middle, fontSize: size)
            .padded(by: padding)
        let halfWidth = (estimate.maxX - estimate.minX) / 2
        let halfHeight = (estimate.maxY - estimate.minY) / 2
        // In a closet, that closet is the room: a leader may leave through its outline, at a dimension line's cost.
        let closet = closetShape(of: subject, at: center)
        let room = closet?.polygon ?? Polygon(vertices: self.room.outline.map(px))
        let closetEdges = closet?.polygon.edges ?? []
        let alongLimit = 0.15 * scale
        // A leader may cross a dimension line (at a cost), but never a wall or a ruler.
        let dimensionLines = Set(placer.dimensionLines)
        let walls = placer.barriers.filter { !dimensionLines.contains($0) && !closetEdges.contains($0) }
        var candidates: [LabelPlacer.Candidate] = []
        var unfiltered: [LabelPlacer.Candidate] = []
        for gap in [0.08, 0.2, 0.35, 0.55, 0.8, 1.1, 1.5, 2.0] {
            for step in 0..<16 {
                let angle = Double(step) * 22.5
                let direction = Vec2(x: sin(angle * .pi / 180), z: cos(angle * .pi / 180))
                // Push the box's center out far enough that the gap is between the box's edge and the item's reach.
                let extent = abs(direction.x) * halfWidth + abs(direction.z) * halfHeight
                let reach =
                    (abs(direction.dot(box.right)) * box.width + abs(direction.dot(box.forward)) * box.depth) / 2
                let position = middle + direction * (reach * scale + gap * scale + extent)
                var candidate = LabelPlacer.Candidate(
                    lines: lines, position: point(position), anchor: .middle, fontSize: size,
                    cost: gap * 100 + Double(step % 2) * 3, monospaced: isBlueprint, padding: padding)
                if let sharedDirection, direction.dot(sharedDirection) > 0 { candidate.cost += 50 }
                unfiltered.append(candidate)
                let labelBox = candidate.box
                guard !own.overlaps(labelBox.expanded(by: 1).shape) else { continue }
                let leader = Segment(a: center, b: SceneBuilder.nearestPoint(on: labelBox, to: center))
                guard !walls.contains(where: { leader.intersects($0) }) else { continue }
                let runsAlong = placer.dimensionLines.contains { line in
                    leader.length > 1 && abs(leader.direction.cross(line.direction)) < 0.35
                        && leader.distance(to: line) < alongLimit
                }
                guard !runsAlong else { continue }
                candidate.cost += 30 * Double(placer.dimensionLines.filter { leader.intersects($0) }.count)
                candidate.cost += 30 * Double(closetEdges.filter { leader.intersects($0) }.count)
                if !room.contains(Vec2(x: labelBox.center.x, z: labelBox.center.y)) {
                    candidate.cost += 60
                    if placer.dimensionLines.contains(where: { LabelPlacer.distance($0, labelBox) < 0.25 * scale }) {
                        candidate.cost += 40
                    }
                }
                // Crossing a label costs less than covering an item: a crossed label still reads.
                for placed in placer.placed where LabelPlacer.crosses(leader, placed.expanded(by: 1)) {
                    candidate.cost += 40
                }
                for other in placer.leaders where other.a.distance(to: center) > 1 && other.intersects(leader) {
                    candidate.cost += 60
                }
                let leaderBounds = PlanScene.Rect(
                    minX: min(leader.a.x, leader.b.x), minY: min(leader.a.z, leader.b.z),
                    maxX: max(leader.a.x, leader.b.x) + 0.01, maxY: max(leader.a.z, leader.b.z) + 0.01)
                for obstacle in placer.obstacles
                where obstacle.weight >= 100 && obstacle.owner != subject && obstacle.bounds.intersects(leaderBounds) {
                    if !obstacle.shape.contains(center), SceneBuilder.crosses(leader, obstacle.shape) {
                        candidate.cost += 60
                    }
                }
                candidates.append(candidate)
            }
        }
        return (candidates, unfiltered)
    }

    // MARK: Halos

    /// Gives each text of the blueprint look the surface under the center of its box, topmost first: an item other
    /// than a rug or a ceiling light, a fixed feature, a rug, the floor, a closet's floor, else the ground
    /// (decision 407). A text that already has one (a tag's `.none`) keeps it.
    mutating func setHalos() {
        let items = (layout?.items ?? []).filter { $0.kind != .rug && $0.kind != .ceilingLight }.map {
            ConvexShape(vertices: drawnBox(of: $0).corners.map(px))
        }
        // An overhead feature has no fill, so the surface is what is under it.
        let standing = features.filter { !$0.hangs }.map {
            ConvexShape(vertices: $0.footprint.corners.map(px))
        }
        let rugs = (layout?.items ?? []).filter { $0.kind == .rug }.map {
            ConvexShape(vertices: drawnBox(of: $0).corners.map(px))
        }
        let floor = Polygon(vertices: room.outline.map(px))
        for index in layers.text.indices where layers.text[index].halo == nil {
            let center: PlanScene.Point
            switch layers.text[index].shape {
            case .text(let lines, let position, let anchor, let fontSize, _):
                center = textBox(lines: lines, at: position, anchor: anchor, fontSize: fontSize).center
            case .verticalText(let lines, let position, let anchor, let fontSize, _):
                center =
                    PlanScene.verticalTextBox(
                        lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: true
                    ).center
            default: continue
            }
            let point = Vec2(x: center.x, z: center.y)
            let surface: PlanScene.HaloSurface
            if items.contains(where: { $0.contains(point) }) {
                surface = .item
            } else if standing.contains(where: { $0.contains(point) }) {
                surface = .feature
            } else if rugs.contains(where: { $0.contains(point) }) {
                surface = .rug
            } else if floor.contains(point) {
                surface = .floor
            } else if closetShapes.contains(where: { $0.polygon.contains(point) }) {
                surface = .closetFloor
            } else {
                surface = .ground
            }
            layers.text[index].halo = surface
        }
    }

    /// Whether the segment enters the shape.
    static func crosses(_ segment: Segment, _ shape: ConvexShape) -> Bool {
        shape.contains(segment.a) || shape.contains(segment.b) || shape.edges.contains { $0.intersects(segment) }
    }

    /// A polygon's corners to 0.1 scene units, in no particular order, to spot the same outline drawn twice.
    static func outlineKey(_ points: [PlanScene.Point]) -> Set<String> {
        Set(points.map { "\(Int(($0.x * 10).rounded())),\(Int(($0.y * 10).rounded()))" })
    }

    static func nearestPoint(on rect: PlanScene.Rect, to point: Vec2) -> Vec2 {
        Vec2(x: min(max(point.x, rect.minX), rect.maxX), z: min(max(point.z, rect.minY), rect.maxY))
    }
}

/// The elements of `values` in their first order, without repeats.
private func orderedUnique(_ values: [String]) -> [String] {
    var seen = Set<String>()
    return values.filter { seen.insert($0).inserted }
}

extension PlanSceneBuilder {
    /// What a tag's value measures, printed after it, when the value is not a width or a clear depth (which the
    /// rule's ID already says): "overlap" for how deep two footprints, or an item and a fixed feature, overlap
    /// (`noOverlap`, `fixedFeatureClear`); "outside" for how far a floor item runs outside the room, "off the wall" for
    /// a wall-mounted item's gap behind it, and "over <opening>" for how much of an opening it hangs across, naming the
    /// finding's opening (`containment`). `nil` otherwise. Keyed by the measurement's `key`.
    public static func valueNoun(of measurement: RuleMeasurement, in finding: RuleFinding) -> String? {
        switch measurement.key {
        case "overlap": return "overlap"
        case "outside": return "outside"
        case "wallGap": return "off the wall"
        case "openingOverlap": return finding.openingIDs.first.map { "over " + $0 }
        default: return nil
        }
    }
}
