import AtelierCore
import Foundation

/// The covering sheet's fields as a person types them, and the covering they make (decision 888). Color entry
/// delegates to `FinishForm`, so L*a*b*, hex and photo sampling behave identically to finishes.
public struct CoveringForm: Sendable, Equatable {
    public var type: CoveringType
    public var mount: CoveringMount?
    public var opacity: CoveringOpacity?
    public var material: String
    /// Holds the color entry (`entry`, `l`, `a`, `b`, `hex`, `sampled`) using `FinishForm`'s parsing and bounds.
    public var colorForm: FinishForm
    public var description: String
    public var length: DraperyLength?
    public var product: CoveringProduct?
    /// The covering the form opened over, given back unchanged when an imported or designer covering is saved as is.
    public let original: WindowCovering?

    public var entry: FinishForm.Entry {
        get { colorForm.entry }
        set { colorForm.entry = newValue }
    }

    public var l: String {
        get { colorForm.l }
        set { colorForm.l = newValue }
    }

    public var a: String {
        get { colorForm.a }
        set { colorForm.a = newValue }
    }

    public var b: String {
        get { colorForm.b }
        set { colorForm.b = newValue }
    }

    public var hex: String {
        get { colorForm.hex }
        set { colorForm.hex = newValue }
    }

    public var sampled: LabColor? {
        get { colorForm.sampled }
        set { colorForm.sampled = newValue }
    }

    /// A form over `covering`, or a new honeycomb covering when `nil`.
    public init(_ covering: WindowCovering?) {
        original = covering
        type = covering?.type ?? .honeycomb
        mount = covering?.mount
        opacity = covering?.opacity
        material = covering?.material ?? ""
        description = covering?.description ?? ""
        length = covering?.length
        product = covering?.product
        let surface = covering.map {
            SurfaceFinish(
                kind: .other,
                color: $0.color,
                source: Self.colorEntrySource($0.source))
        }
        colorForm = FinishForm(surface)
    }

    private static func colorEntrySource(_ source: FinishSource) -> FinishSource {
        switch source {
        case .lab, .hex, .photo: source
        case .imported, .designer, .image: .lab
        }
    }

    /// The covering the fields make, or the first problem with them. `length` is kept only for `.drapery`. When
    /// `type` is `.none`, returns a bare `none` covering (preserving `original` if it was already an imported or
    /// designer `none` covering).
    public func covering() -> Result<WindowCovering, CoveringFormError> {
        if type == .none {
            let made = WindowCovering(type: .none, source: .lab)
            if let original, Self.preservesSource(original), original.type == .none,
                original.mount == nil, original.opacity == nil, original.material == nil,
                original.color == nil, original.description == nil, original.length == nil,
                original.product == nil
            {
                return .success(original)
            }
            return .success(made)
        }

        let parsedColor: SurfaceFinish
        switch colorForm.finish() {
        case .success(let surface):
            parsedColor = surface
        case .failure(let error):
            return .failure(.color(error))
        }

        let trimmedMaterial = material.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedMaterial.count <= WindowCovering.maximumMaterialLength else {
            return .failure(.materialTooLong)
        }
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedDescription.count <= WindowCovering.maximumDescriptionLength else {
            return .failure(.descriptionTooLong)
        }

        let made = WindowCovering(
            type: type,
            mount: mount,
            opacity: opacity,
            material: trimmedMaterial.isEmpty ? nil : trimmedMaterial,
            color: parsedColor.color,
            description: trimmedDescription.isEmpty ? nil : trimmedDescription,
            length: type == .drapery ? length : nil,
            product: product,
            source: parsedColor.source)

        if let original, Self.preservesSource(original),
            original.type == made.type,
            original.mount == made.mount,
            original.opacity == made.opacity,
            original.material == made.material,
            original.color == made.color,
            original.description == made.description,
            original.length == made.length,
            original.product == made.product
        {
            return .success(original)
        }
        return .success(made)
    }

    private static func preservesSource(_ covering: WindowCovering) -> Bool {
        switch covering.source {
        case .imported, .designer: true
        case .lab, .hex, .photo, .image: false
        }
    }
}

/// Why a covering form makes no covering, in words that name the problem.
public enum CoveringFormError: Error, Equatable, CustomStringConvertible, Sendable {
    case color(FinishFormError)
    case materialTooLong
    case descriptionTooLong

    public var description: String {
        switch self {
        case .color(.labIncomplete):
            "Fill in L*, a* and b*, or leave all three empty for the type's usual color."
        case .color(let error):
            error.description
        case .materialTooLong:
            "The material is longer than \(WindowCovering.maximumMaterialLength) characters."
        case .descriptionTooLong:
            "The description is longer than \(WindowCovering.maximumDescriptionLength) characters."
        }
    }
}
