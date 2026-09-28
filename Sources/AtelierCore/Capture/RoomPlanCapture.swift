import Foundation

/// A Codable mirror of the JSON that `JSONEncoder` produces from RoomPlan's `CapturedRoom`.
///
/// The shape was pinned on 2026-09-28 by decoding hand-written JSON with the real `CapturedRoom` decoder in the iOS 27
/// simulator and encoding the result again; no device capture has been decoded yet. What that established:
///
/// - The top level has `version`, `walls`, `doors`, `windows`, `openings`, `floors` and `objects`, which the decoder
///   requires, and `sections`, `story` and `referenceOriginTransform` (sixteen numbers), which the encoder writes. The
///   room's `identifier` is not written.
/// - Each surface has `category`, `confidence`, `completedEdges`, `dimensions` (three numbers), `transform` (sixteen
///   numbers, column-major: the first four are `columns.0`), `identifier` (a UUID string), `curve`, `parentIdentifier`,
///   `polygonCorners` (three numbers each) and `story`. The decoder requires `curve` and `parentIdentifier` to be
///   present, even as `null`.
/// - Enums encode as one-key objects: `{"wall": {}}`, `{"door": {"isOpen": false}}`, `{"high": {}}`, `{"top": {}}`.
///
/// Because a real export has not been checked yet, every field other than `dimensions` and `transform` decodes
/// leniently: it may be missing or of an unexpected type, and unknown keys are ignored. Encoding writes the full shape
/// above, so a synthetic capture also decodes as a real `CapturedRoom`.
public struct RoomPlanCapture: Codable, Sendable, Equatable {
    public var version: Int?
    public var story: Int?
    public var walls: [Surface]
    public var doors: [Surface]
    public var windows: [Surface]
    public var openings: [Surface]
    public var floors: [Surface]
    public var objects: [Object]
    public var sections: [Section]
    public var referenceOriginTransform: [Double]?

    public init(
        version: Int? = 2,
        story: Int? = 0,
        walls: [Surface],
        doors: [Surface],
        windows: [Surface],
        openings: [Surface],
        floors: [Surface],
        objects: [Object] = [],
        sections: [Section] = [],
        referenceOriginTransform: [Double]? = nil
    ) {
        self.version = version
        self.story = story
        self.walls = walls
        self.doors = doors
        self.windows = windows
        self.openings = openings
        self.floors = floors
        self.objects = objects
        self.sections = sections
        self.referenceOriginTransform = referenceOriginTransform
    }

    private enum CodingKeys: String, CodingKey {
        case version, story, walls, doors, windows, openings, floors, objects, sections, referenceOriginTransform
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = container.lenient(Int.self, .version)
        story = container.lenient(Int.self, .story)
        // A surface list that is present must decode: a wall without dimensions or a transform is an error.
        walls = try container.decodeIfPresent([Surface].self, forKey: .walls) ?? []
        doors = try container.decodeIfPresent([Surface].self, forKey: .doors) ?? []
        windows = try container.decodeIfPresent([Surface].self, forKey: .windows) ?? []
        openings = try container.decodeIfPresent([Surface].self, forKey: .openings) ?? []
        floors = try container.decodeIfPresent([Surface].self, forKey: .floors) ?? []
        objects = container.lenient([Object].self, .objects) ?? []
        sections = container.lenient([Section].self, .sections) ?? []
        referenceOriginTransform = container.lenient([Double].self, .referenceOriginTransform)
    }

    /// One wall, door, window, opening or floor.
    public struct Surface: Codable, Sendable, Equatable {
        public var identifier: String?
        /// The wall a door, window or opening sits in.
        public var parentIdentifier: String?
        public var category: Category?
        /// `high`, `medium` or `low`.
        public var confidence: String?
        /// Width (along local x), height (along local y) and depth, in meters.
        public var dimensions: [Double]
        /// Sixteen values, column-major; the translation is the surface's center.
        public var transform: [Double]
        public var curve: Curve?
        /// `top`, `right`, `bottom`, `left`.
        public var completedEdges: [String]?
        public var polygonCorners: [[Double]]?
        public var story: Int?

        public init(
            identifier: String?,
            parentIdentifier: String? = nil,
            category: Category?,
            confidence: String? = "high",
            dimensions: [Double],
            transform: [Double],
            curve: Curve? = nil,
            completedEdges: [String]? = [],
            polygonCorners: [[Double]]? = [],
            story: Int? = 0
        ) {
            self.identifier = identifier
            self.parentIdentifier = parentIdentifier
            self.category = category
            self.confidence = confidence
            self.dimensions = dimensions
            self.transform = transform
            self.curve = curve
            self.completedEdges = completedEdges
            self.polygonCorners = polygonCorners
            self.story = story
        }

        private enum CodingKeys: String, CodingKey {
            case identifier, parentIdentifier, category, confidence, dimensions, transform, curve, completedEdges
            case polygonCorners, story
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            dimensions = try container.decode([Double].self, forKey: .dimensions)
            transform = try container.decode([Double].self, forKey: .transform)
            identifier = container.lenient(String.self, .identifier)
            parentIdentifier = container.lenient(String.self, .parentIdentifier)
            category = container.lenient(Category.self, .category)
            confidence = container.lenient(OneKeyName.self, .confidence)?.name
            curve = container.lenient(Curve.self, .curve)
            completedEdges = container.lenient([OneKeyName].self, .completedEdges)?.map(\.name)
            polygonCorners = container.lenient([[Double]].self, .polygonCorners)
            story = container.lenient(Int.self, .story)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            // `CapturedRoom`'s decoder needs `curve` and `parentIdentifier` present, even as null.
            try container.encode(identifier, forKey: .identifier)
            try container.encode(parentIdentifier, forKey: .parentIdentifier)
            try container.encodeIfPresent(category, forKey: .category)
            try container.encodeIfPresent(confidence.map(OneKeyName.init), forKey: .confidence)
            try container.encode(dimensions, forKey: .dimensions)
            try container.encode(transform, forKey: .transform)
            try container.encode(curve, forKey: .curve)
            try container.encodeIfPresent(completedEdges?.map(OneKeyName.init), forKey: .completedEdges)
            try container.encodeIfPresent(polygonCorners, forKey: .polygonCorners)
            try container.encodeIfPresent(story, forKey: .story)
        }
    }

    /// A surface category: `wall`, `door` (with `isOpen`), `window`, `opening` or `floor`.
    public struct Category: Codable, Sendable, Equatable {
        public var name: String
        public var isOpen: Bool?

        public init(name: String, isOpen: Bool? = nil) {
            self.name = name
            self.isOpen = isOpen
        }

        public static let wall = Category(name: "wall")
        public static let window = Category(name: "window")
        public static let opening = Category(name: "opening")
        public static let floor = Category(name: "floor")
        public static func door(isOpen: Bool) -> Category { Category(name: "door", isOpen: isOpen) }

        public init(from decoder: any Decoder) throws {
            if let plain = try? decoder.singleValueContainer().decode(String.self) {
                name = plain
                isOpen = nil
                return
            }
            let container = try decoder.container(keyedBy: AnyKey.self)
            guard let key = container.allKeys.first else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "A category needs one key."))
            }
            name = key.stringValue
            let details = try? container.nestedContainer(keyedBy: AnyKey.self, forKey: key)
            isOpen = try? details?.decodeIfPresent(Bool.self, forKey: AnyKey("isOpen"))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: AnyKey.self)
            var details = container.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey(name))
            try details.encodeIfPresent(isOpen, forKey: AnyKey("isOpen"))
        }
    }

    /// The arc of a curved wall. Extraction treats a curved wall as its straight chord.
    public struct Curve: Codable, Sendable, Equatable {
        public var center: [Double]?
        public var radius: Double?

        public init(center: [Double]?, radius: Double?) {
            self.center = center
            self.radius = radius
        }
    }

    /// A detected object, such as a table or a sofa. Recorded, not used by extraction.
    public struct Object: Codable, Sendable, Equatable {
        public var identifier: String?
        public var category: Category?
        public var dimensions: [Double]?
        public var transform: [Double]?

        public init(identifier: String?, category: Category?, dimensions: [Double]?, transform: [Double]?) {
            self.identifier = identifier
            self.category = category
            self.dimensions = dimensions
            self.transform = transform
        }

        private enum CodingKeys: String, CodingKey {
            case identifier, category, dimensions, transform
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            identifier = container.lenient(String.self, .identifier)
            category = container.lenient(Category.self, .category)
            dimensions = container.lenient([Double].self, .dimensions)
            transform = container.lenient([Double].self, .transform)
        }
    }

    /// A labeled part of the capture, such as `livingRoom` or `bedroom`.
    public struct Section: Codable, Sendable, Equatable {
        public var label: String?
        public var center: [Double]?
        public var story: Int?

        public init(label: String?, center: [Double]?, story: Int?) {
            self.label = label
            self.center = center
            self.story = story
        }

        private enum CodingKeys: String, CodingKey {
            case label, center, story
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            label = container.lenient(String.self, .label)
            center = container.lenient([Double].self, .center)
            story = container.lenient(Int.self, .story)
        }
    }
}

// MARK: - Lenient decoding

/// Any string key.
private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }

    init(_ string: String) {
        stringValue = string
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

/// A RoomPlan enum without associated values, `{"high": {}}`, or the same name as a plain string.
private struct OneKeyName: Codable {
    var name: String

    init(_ name: String) {
        self.name = name
    }

    init(from decoder: any Decoder) throws {
        if let plain = try? decoder.singleValueContainer().decode(String.self) {
            name = plain
            return
        }
        let container = try decoder.container(keyedBy: AnyKey.self)
        guard let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Needs one key."))
        }
        name = key.stringValue
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        _ = container.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey(name))
    }
}

extension KeyedDecodingContainer {
    /// The value for `key`, or `nil` when it is missing, null or of another type.
    fileprivate func lenient<Value: Decodable>(_ type: Value.Type, _ key: Key) -> Value? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}
