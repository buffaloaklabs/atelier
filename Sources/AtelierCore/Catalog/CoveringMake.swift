import Foundation

/// The cloth or wood a covering is drawn in (decision 2130): an image in the house's `images/` folder and the real size
/// it covers, at which it is repeated. A maker rarely says how much cloth a swatch's photo shows, so the size is often an
/// estimate.
public struct CoveringTexture: Codable, Sendable, Equatable {
    /// Neither turned nor tiled: `width` and `height` place it.
    public var image: SurfaceImage
    /// How wide the image is on the covering, in meters.
    public var width: Double
    /// How high it is, in meters.
    public var height: Double

    /// The sizes one image may cover, in meters.
    public static let sizes = 0.005...5.0

    public init(image: SurfaceImage, width: Double, height: Double) {
        self.image = image
        self.width = width
        self.height = height
    }

    func check(at path: String, into issues: inout IssueList) {
        image.check(at: "\(path)/image", into: &issues)
        if image.quarterTurns != 0 {
            issues.add("\(path)/image/quarterTurns", "is not 0; a covering's image is not turned")
        }
        if image.tile != nil { issues.add("\(path)/image/tile", "is set; a covering's image repeats at its own size") }
        CoveringConstruction.check(width, in: Self.sizes, at: "\(path)/width", into: &issues)
        CoveringConstruction.check(height, in: Self.sizes, at: "\(path)/height", into: &issues)
    }
}

/// What hides the top of a shade or blind (decision 2130).
public enum CoveringTop: String, Codable, Sendable, CaseIterable {
    /// Nothing: the roll or the rail shows.
    case open
    /// A metal fascia, in its own neutral color.
    case metalFascia
    /// A fascia wrapped in the covering's own cloth.
    case fabricFascia
    /// A wood blind's valance.
    case valance
}

/// How a covering is made, where its product says so (decision 2130). Each value left out is drawn at a common size.
public struct CoveringConstruction: Codable, Sendable, Equatable {
    /// A honeycomb's cell, top to bottom, in meters.
    public var cellHeight: Double?
    /// A wood blind's slat, or a sheer or vertical blind's vane, from edge to edge, in meters.
    public var slatDepth: Double?
    public var top: CoveringTop?
    /// The height of `top`, in meters.
    public var topHeight: Double?
    /// The share of a screen cloth that is open, 0 to 1: 0.03 for a 3% screen.
    public var openness: Double?
    /// A zebra shade's solid band, top to bottom, in meters (decision 2135).
    public var bandHeight: Double?
    /// One sliding panel, side to side, in meters (decision 2138).
    public var panelWidth: Double?

    public static let cellHeights = 0.005...0.1
    public static let slatDepths = 0.01...0.15
    public static let topHeights = 0.01...0.4
    public static let bandHeights = 0.02...0.3
    public static let panelWidths = 0.2...1.2

    public init(
        cellHeight: Double? = nil, slatDepth: Double? = nil, top: CoveringTop? = nil, topHeight: Double? = nil,
        openness: Double? = nil, bandHeight: Double? = nil, panelWidth: Double? = nil
    ) {
        self.cellHeight = cellHeight
        self.slatDepth = slatDepth
        self.top = top
        self.topHeight = topHeight
        self.openness = openness
        self.bandHeight = bandHeight
        self.panelWidth = panelWidth
    }

    /// The first thing wrong with it, as its field's path and why, or `nil`: for a catalog, which is checked outside a
    /// room.
    public var problem: String? {
        var issues = IssueList()
        check(at: "", into: &issues)
        return issues.items.first.map { "\($0.path)' \($0.problem)" }
    }

    func check(at path: String, into issues: inout IssueList) {
        if self == CoveringConstruction() { issues.add(path, "is empty; leave it out instead") }
        if let cellHeight { Self.check(cellHeight, in: Self.cellHeights, at: "\(path)/cellHeight", into: &issues) }
        if let slatDepth { Self.check(slatDepth, in: Self.slatDepths, at: "\(path)/slatDepth", into: &issues) }
        if let topHeight { Self.check(topHeight, in: Self.topHeights, at: "\(path)/topHeight", into: &issues) }
        if let openness { Self.check(openness, in: 0...1, at: "\(path)/openness", into: &issues) }
        if let bandHeight { Self.check(bandHeight, in: Self.bandHeights, at: "\(path)/bandHeight", into: &issues) }
        if let panelWidth { Self.check(panelWidth, in: Self.panelWidths, at: "\(path)/panelWidth", into: &issues) }
    }

    static func check(_ value: Double, in range: ClosedRange<Double>, at path: String, into issues: inout IssueList) {
        if !range.contains(value) {
            issues.add(path, "is \(value), not from \(range.lowerBound) to \(range.upperBound)")
        }
    }
}
