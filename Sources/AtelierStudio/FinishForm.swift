import AtelierCore
import Foundation

/// The finish sheet's fields as a person types them, and the finish they make (decision 766). The color comes from
/// one of three entries: L*a*b* typed as read from a color meter, six hex digits, or a sample of a photo. Numbers are
/// read with `.` as the decimal point, whatever the Mac's region, and stored as typed: the only bounds are
/// `LabColor`'s, so a reading is never rounded or moved into a range.
public struct FinishForm: Sendable, Equatable {
    /// Where the color is entered.
    public enum Entry: String, CaseIterable, Sendable {
        case lab, hex, photo
    }

    public var kind: SurfaceKind
    public var entry: Entry
    public var l: String
    public var a: String
    public var b: String
    public var hex: String
    public var name: String
    public var lrv: String
    /// The color sampled from a photo; the photo itself is not kept.
    public var sampled: LabColor?
    /// The image the finish shows, stored in the house's `images/` when it was entered (decision 826).
    public var image: SurfaceImage?
    /// The finish the form was opened over: an imported one is given back when it is saved unchanged, and a designer's
    /// color stays the designer's while it is the one entered (decision 1271).
    public private(set) var original: SurfaceFinish?

    /// A form over `finish`, or an empty one of paint.
    public init(_ finish: SurfaceFinish?) {
        original = finish
        kind = finish?.kind ?? .paint
        entry = .lab
        l = ""
        a = ""
        b = ""
        hex = ""
        sampled = nil
        image = finish?.image
        name = finish?.name ?? ""
        lrv = finish?.lrv.map(Self.text) ?? ""
        guard let finish, let color = finish.color else { return }
        switch finish.source {
        case .hex:
            entry = .hex
            hex = Self.hex(of: color)
        case .photo:
            entry = .photo
            sampled = color
        case .lab, .imported, .image, .designer:
            l = Self.text(color.l)
            a = Self.text(color.a)
            b = Self.text(color.b)
        }
    }

    /// The finish the fields make, or the first problem with them.
    public func finish() -> Result<SurfaceFinish, FinishFormError> {
        let color: LabColor?
        switch enteredColor() {
        case .success(let entered): color = entered
        case .failure(let problem): return .failure(problem)
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedName.count <= SurfaceFinish.maximumTextLength else { return .failure(.nameTooLong) }
        let trimmedLRV = lrv.trimmingCharacters(in: .whitespaces)
        var reflectance: Double?
        if !trimmedLRV.isEmpty {
            guard let value = Self.number(trimmedLRV) else { return .failure(.notANumber(field: "LRV")) }
            guard (0...100).contains(value) else { return .failure(.lrvOutOfRange) }
            reflectance = value
        }
        let source: FinishSource =
            if isDesigners {
                .designer
            } else {
                switch entry {
                // An image with no color is a finish entered as an image (decision 826).
                case .lab: color == nil && image != nil ? .image : .lab
                case .hex: .hex
                case .photo: .photo
                }
            }
        let made = SurfaceFinish(
            kind: kind, color: color, lrv: reflectance, name: trimmedName.isEmpty ? nil : trimmedName, source: source,
            image: image)
        if let original, case .imported = original.source, original.kind == made.kind, original.color == made.color,
            original.lrv == made.lrv, original.name == made.name, original.image == made.image
        {
            return .success(original)
        }
        return .success(made)
    }

    /// Whether the form still holds the color the designer suggested, in the L*a*b* fields it opened in. The color was
    /// never measured, so a new name, kind or LRV does not make it a person's reading, and neither does an image laid
    /// over it; a color typed as hex or sampled from a photo is the person's even when it comes out the same (decisions
    /// 1271 and 1545). A suggestion with no color is the designer's while its image is unchanged too.
    public var isDesigners: Bool {
        guard let original, original.source == .designer, entry == .lab, case .success(let color) = enteredColor()
        else { return false }
        return color == original.color && (color != nil || original.image == image)
    }

    /// Takes the designer's mark off the finish the form was opened over, so its color reads as L*a*b* typed: for a
    /// built-in, which a room records as it is and never as a suggestion (decision 1377).
    mutating func dropDesignersMark() {
        if original?.source == .designer { original?.source = .lab }
    }

    /// The color entered, `nil` when the L*a*b* fields are all empty, or the first problem with the entry.
    private func enteredColor() -> Result<LabColor?, FinishFormError> {
        switch entry {
        case .lab:
            let fields = [("L*", l), ("a*", a), ("b*", b)].map { ($0.0, $0.1.trimmingCharacters(in: .whitespaces)) }
            if fields.allSatisfy({ $0.1.isEmpty }) { return .success(nil) }
            if fields.contains(where: { $0.1.isEmpty }) { return .failure(.labIncomplete) }
            var values: [Double] = []
            for (field, text) in fields {
                guard let value = Self.number(text) else { return .failure(.notANumber(field: field)) }
                values.append(value)
            }
            guard (0...100).contains(values[0]) else { return .failure(.lightnessOutOfRange) }
            return .success(LabColor(l: values[0], a: values[1], b: values[2]))
        case .hex:
            let trimmed = hex.trimmingCharacters(in: .whitespaces)
            let digits = trimmed.hasPrefix("#") ? trimmed.dropFirst() : Substring(trimmed)
            guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let parsed = LabColor(srgbHex: String(digits))
            else { return .failure(.hexNotSixDigits) }
            return .success(parsed)
        case .photo:
            guard let sampled else { return .failure(.noPhotoSample) }
            return .success(sampled)
        }
    }

    /// `#RRGGBB` in capitals: the color's sRGB value, rounded to the nearest of 256 steps.
    public static func hex(of color: LabColor) -> String {
        let srgb = color.srgb
        let channels = [srgb.red, srgb.green, srgb.blue].map { Int(($0 * 255).rounded()) }
        return "#" + channels.map { String(format: "%02X", $0) }.joined()
    }

    /// A finite number written with `.` as the decimal point, else `nil`.
    private static func number(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// A number as a person would type it: `20`, not `20.0`.
    static func text(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }
}

/// Why a finish form makes no finish, in words that name the form expected.
public enum FinishFormError: Error, Equatable, CustomStringConvertible, Sendable {
    case labIncomplete
    case notANumber(field: String)
    case lightnessOutOfRange
    case hexNotSixDigits
    case noPhotoSample
    case lrvOutOfRange
    case nameTooLong

    public var description: String {
        switch self {
        case .labIncomplete: "Fill in L*, a* and b*, or leave all three empty for the kind's usual color."
        case .notANumber(let field): "\(field) must be a number, like 52.3, with a period as the decimal point."
        case .lightnessOutOfRange: "L* runs from 0 to 100."
        case .hexNotSixDigits: "Six hex digits, like #F2EFE6."
        case .noPhotoSample: "Drop a photo to sample its color."
        case .lrvOutOfRange: "LRV runs from 0 to 100."
        case .nameTooLong: "The name is longer than \(SurfaceFinish.maximumTextLength) characters."
        }
    }
}
