import Foundation

/// A color in CIE L*a*b* under the D65 white (decision 541): `l` from 0 (black) to 100 (white), `a` from green to red,
/// `b` from blue to yellow. Finishes are moved and compared in it, since equal steps in it look about equal.
public struct LabColor: Codable, Sendable, Equatable {
    public var l: Double
    public var a: Double
    public var b: Double

    public init(l: Double, a: Double, b: Double) {
        self.l = l
        self.a = a
        self.b = b
    }

    private static let white = (x: 0.95047, y: 1.0, z: 1.08883)

    /// The color of an sRGB value, each channel from 0 to 1; a channel outside that range is clamped to it. Lightness
    /// is clamped to 0 to 100: the luminance row sums to 1.0000001, so pure white would otherwise come out a hair above
    /// 100, which validation refuses (decision 730).
    public init(red: Double, green: Double, blue: Double) {
        func linear(_ value: Double) -> Double {
            let value = min(1, max(0, value))
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        func f(_ t: Double) -> Double { t > 216.0 / 24389.0 ? cbrt(t) : (24389.0 / 27.0 * t + 16) / 116 }
        let r = linear(red)
        let g = linear(green)
        let bl = linear(blue)
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * bl) / Self.white.x
        let y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * bl) / Self.white.y
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * bl) / Self.white.z
        self.init(l: min(100, max(0, 116 * f(y) - 16)), a: 500 * (f(x) - f(y)), b: 200 * (f(y) - f(z)))
    }

    /// The color of six hexadecimal digits, `RRGGBB`, with or without a leading `#`; `nil` for anything else, a sign
    /// included, which `Int(_:radix:)` would read.
    public init?(srgbHex: String) {
        let digits = srgbHex.hasPrefix("#") ? srgbHex.dropFirst() : Substring(srgbHex)
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }), let value = Int(digits, radix: 16)
        else { return nil }
        self.init(
            red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255)
    }

    /// The linear sRGB value, each channel from 0 to 1, clamped where the color lies outside sRGB: what
    /// `UsdPreviewSurface` takes, where `srgb` is gamma-encoded for the screen.
    public var linearSRGB: (red: Double, green: Double, blue: Double) {
        func finv(_ t: Double) -> Double { t * t * t > 216.0 / 24389.0 ? t * t * t : (116 * t - 16) * 27.0 / 24389.0 }
        func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }
        let fy = (l + 16) / 116
        let x = finv(fy + a / 500) * Self.white.x
        let y = finv(fy) * Self.white.y
        let z = finv(fy - b / 200) * Self.white.z
        return (
            clamp(3.2404542 * x - 1.5371385 * y - 0.4985314 * z),
            clamp(-0.9692660 * x + 1.8760108 * y + 0.0415560 * z),
            clamp(0.0556434 * x - 0.2040259 * y + 1.0572252 * z)
        )
    }

    /// The relative luminance Y, 0 for black to 1 for the D65 white, from lightness alone by the inverse of the
    /// conversion `init(red:green:blue:)` uses. A paint's light reflectance value is about `100 × Y` (decision 838).
    public var relativeLuminance: Double {
        let fy = (min(100, max(0, l)) + 16) / 116
        return fy * fy * fy > 216.0 / 24389.0 ? fy * fy * fy : (116 * fy - 16) * 27.0 / 24389.0
    }

    /// The D50 white, 2° observer, as ICC profiles and color meters give it.
    private static let whiteD50 = (x: 0.96422, y: 1.0, z: 0.82521)

    /// The Bradford cone response matrix and its inverse (decision 859).
    private static let bradford = [
        [0.8951, 0.2664, -0.1614],
        [-0.7502, 1.7135, 0.0367],
        [0.0389, -0.0685, 1.0296],
    ]
    private static let bradfordInverse = [
        [0.9869929, -0.1470543, 0.1599627],
        [0.4323053, 0.5183603, 0.0492912],
        [-0.0085287, 0.0400428, 0.9684867],
    ]

    /// This color read as CIELAB under D50 with the 2° observer, as a Nix sensor reports it by default, carried to
    /// D65 (the frame `LabColor` holds) by Bradford chromatic adaptation (decision 859): to XYZ under the D50 white,
    /// through Bradford's cone space scaled by the two whites' responses, and back to L*a*b* under the D65 white. The
    /// D50 white comes out the D65 white. Lightness is clamped to 0 to 100, as `init(red:green:blue:)` clamps it.
    public var adaptedFromD50: LabColor {
        func finv(_ t: Double) -> Double { t * t * t > 216.0 / 24389.0 ? t * t * t : (116 * t - 16) * 27.0 / 24389.0 }
        func f(_ t: Double) -> Double { t > 216.0 / 24389.0 ? cbrt(t) : (24389.0 / 27.0 * t + 16) / 116 }
        func times(_ m: [[Double]], _ v: [Double]) -> [Double] {
            m.map { $0[0] * v[0] + $0[1] * v[1] + $0[2] * v[2] }
        }
        let fy = (l + 16) / 116
        let source = [Self.whiteD50.x, Self.whiteD50.y, Self.whiteD50.z]
        let target = [Self.white.x, Self.white.y, Self.white.z]
        let xyz = [finv(fy + a / 500) * source[0], finv(fy) * source[1], finv(fy - b / 200) * source[2]]
        let sourceCone = times(Self.bradford, source)
        let targetCone = times(Self.bradford, target)
        let cone = times(Self.bradford, xyz)
        let scaled = (0..<3).map { cone[$0] * targetCone[$0] / sourceCone[$0] }
        let adapted = times(Self.bradfordInverse, scaled)
        let fx = f(adapted[0] / target[0])
        let fyD65 = f(adapted[1] / target[1])
        let fz = f(adapted[2] / target[2])
        return LabColor(l: min(100, max(0, 116 * fyD65 - 16)), a: 500 * (fx - fyD65), b: 200 * (fyD65 - fz))
    }

    /// The sRGB value, each channel from 0 to 1, clamped where the color lies outside sRGB: `linearSRGB` through the
    /// sRGB transfer function.
    public var srgb: (red: Double, green: Double, blue: Double) {
        let linear = linearSRGB
        return (Self.gamma(linear.red), Self.gamma(linear.green), Self.gamma(linear.blue))
    }

    /// The sRGB transfer function of a linear channel from 0 to 1.
    static func gamma(_ value: Double) -> Double {
        value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    /// Problems with the color, each with its JSON Pointer path under `path`: a lightness outside 0 to 100, or an
    /// `a` or `b` that is not finite.
    func check(at path: String, into issues: inout IssueList) {
        if !(0...100).contains(l) { issues.add("\(path)/l", "is \(l), not from 0 to 100") }
        if !a.isFinite { issues.add("\(path)/a", "is not a finite number") }
        if !b.isFinite { issues.add("\(path)/b", "is not a finite number") }
    }
}

/// A finish applied to a piece's model on the Mac (decision 541): which part, the page's option it stands for, the
/// color it was moved toward, and where that color came from.
public struct AppliedFinish: Codable, Sendable, Equatable {
    public enum Part: String, Codable, Sendable, CaseIterable {
        case upholstery
        case legs
    }

    /// Where a finish's color came from.
    public enum Source: Sendable, Equatable {
        /// The page's swatch of the fabric, at `url`.
        case swatch(url: String)
        /// A photo of the product in the fabric, at `url`.
        case fabricPhoto(url: String)
        /// One of Drawing Room's built-in finishes, approximate.
        case builtIn(name: String)
    }

    public var part: Part
    /// The option's value as the page wrote it ("Walnut").
    public var optionValue: String
    public var color: LabColor
    public var source: Source

    public init(part: Part, optionValue: String, color: LabColor, source: Source) {
        self.part = part
        self.optionValue = optionValue
        self.color = color
        self.source = source
    }

    /// Problems with the finish, each with its JSON Pointer path under `path`.
    func check(at path: String, into issues: inout IssueList) {
        if optionValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.add("\(path)/optionValue", "is empty")
        }
        color.check(at: "\(path)/color", into: &issues)
    }
}

extension AppliedFinish.Source: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, url, name
    }

    enum Tag: String, Codable, CaseIterable {
        case swatch, fabricPhoto, builtIn
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .swatch: self = .swatch(url: try container.decode(String.self, forKey: .url))
        case .fabricPhoto: self = .fabricPhoto(url: try container.decode(String.self, forKey: .url))
        case .builtIn: self = .builtIn(name: try container.decode(String.self, forKey: .name))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .swatch(let url):
            try container.encode(Tag.swatch, forKey: .type)
            try container.encode(url, forKey: .url)
        case .fabricPhoto(let url):
            try container.encode(Tag.fabricPhoto, forKey: .type)
            try container.encode(url, forKey: .url)
        case .builtIn(let name):
            try container.encode(Tag.builtIn, forKey: .type)
            try container.encode(name, forKey: .name)
        }
    }
}

/// A piece's model retextured by a paid service, kept in place of the Mac's own finish (decision 568): the service, its
/// task, what it cost and when, the words it was given and the page's image of the fabric, when one was sent.
public struct RetextureRecord: Codable, Sendable, Equatable {
    public var service: String
    public var requestID: String
    public var cost: Money
    public var at: Date
    public var prompt: String
    public var imageURL: String?
    /// How the image went with the words: a swatch as the style beside them, or a photo of the product in their
    /// place, so a later retry sends it the same way (decision 603). Absent with no image, and in a record written
    /// before it, read as `style`.
    public var imageRole: ImageRole?

    /// How a retexture's image is sent.
    public enum ImageRole: String, Codable, Sendable, CaseIterable {
        case style
        case view
    }

    public init(
        service: String, requestID: String, cost: Money, at: Date, prompt: String, imageURL: String? = nil,
        imageRole: ImageRole? = nil
    ) {
        self.service = service
        self.requestID = requestID
        self.cost = cost
        self.at = at
        self.prompt = prompt
        self.imageURL = imageURL
        self.imageRole = imageURL == nil ? nil : imageRole
    }
}
