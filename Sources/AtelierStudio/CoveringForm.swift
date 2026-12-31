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
    /// The product's cloth and how it is made (decision 2132). They come with a product and leave with it.
    public var texture: CoveringTexture?
    public var construction: CoveringConstruction?
    /// The color entered when `texture` was taken: once another is, that color is drawn and not the cloth.
    var texturedColor: LabColor?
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

    /// A form for a new drapery, what "Drapery over it" opens with (decision 903).
    public static func newDrapery() -> CoveringForm {
        var form = CoveringForm(nil)
        form.type = .drapery
        return form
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
        texture = covering?.texture
        construction = covering?.construction
        texturedColor = enteredColor
    }

    /// The color the fields give, or `nil` for none or one that cannot be read.
    var enteredColor: LabColor? { try? colorForm.finish().get().color }

    /// Whether the form still holds a color the designer suggested, in the L*a*b* fields it opened in: one nobody
    /// measured, as `FinishForm.isDesigners` says of a finish (decision 1504). A covering suggested with no color has
    /// none.
    public var isDesigners: Bool {
        guard let original, original.source == .designer, let suggested = original.color, entry == .lab,
            case .success(let entered) = colorForm.finish()
        else { return false }
        return entered.color == suggested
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
            texture: parsedColor.color == texturedColor ? texture : nil,
            construction: construction,
            source: parsedColor.source)

        if let original, Self.preservesSource(original),
            original.type == made.type,
            original.mount == made.mount,
            original.opacity == made.opacity,
            original.material == made.material,
            original.color == made.color,
            original.description == made.description,
            original.length == made.length,
            original.product == made.product,
            original.texture == made.texture,
            original.construction == made.construction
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

/// An opening's covering as the sheet edits it: the layer nearest the glass and, optionally, a drapery over it
/// (decision 903). Each layer is a `CoveringForm`, so each has its own color entry, product and source rules.
public struct LayeredCoveringForm: Sendable, Equatable {
    public var base: CoveringForm
    /// The drapery's fields while "Drapery over it" is on; `nil` when it is off.
    public var over: CoveringForm?

    /// A form over `entry`'s layers, or over a new honeycomb covering with no drapery when `nil`.
    public init(covering: WindowCovering?, over: WindowCovering? = nil) {
        base = CoveringForm(covering)
        self.over = over.map { CoveringForm($0) }
    }

    /// Whether the drapery layer is on. Turning it on opens a new drapery's fields (kept when turned off and on again
    /// only in this form's lifetime, never saved); turning it off removes it.
    public var hasOver: Bool {
        get { over != nil }
        set {
            if newValue {
                if over == nil { over = CoveringForm.newDrapery() }
            } else {
                over = nil
            }
        }
    }

    /// Whether a drapery can go over the base: not when the base is `none`.
    public var canLayer: Bool { base.type != .none }

    /// The base covering and the drapery over it, or the first problem. The drapery is dropped when the base is `none`
    /// or "Drapery over it" is off, and is always of type drapery.
    public func layers() -> Result<(covering: WindowCovering, over: WindowCovering?), CoveringFormError> {
        let inner: WindowCovering
        switch base.covering() {
        case .success(let made): inner = made
        case .failure(let error): return .failure(error)
        }
        guard canLayer, var overForm = over else { return .success((inner, nil)) }
        overForm.type = .drapery
        switch overForm.covering() {
        case .success(let made): return .success((inner, made))
        case .failure(let error): return .failure(error)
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
