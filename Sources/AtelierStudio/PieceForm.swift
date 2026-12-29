import AtelierCore
import Foundation

/// What a model proposed for the piece form, already checked by the extractor: Foundation types only, so the studio
/// needs no designer target. Lengths in meters, each with the text it was read from (decision 308).
public struct PieceFormProposal: Codable, Sendable, Equatable {
    /// A length the extractor read from the description, and the text it read it from.
    public struct Dimension: Codable, Sendable, Equatable {
        public var meters: Double
        public var quote: String

        public init(meters: Double, quote: String) {
            self.meters = meters
            self.quote = quote
        }
    }

    public var name: String?
    public var maker: String?
    public var kind: FurnitureKind?
    public var width: Dimension?
    public var depth: Dimension?
    public var height: Dimension?
    /// A price the extractor read, and the text it read it from (decision 435).
    public struct Price: Codable, Sendable, Equatable {
        public var money: Money
        public var quote: String

        public init(money: Money, quote: String) {
            self.money = money
            self.quote = quote
        }
    }

    public var productURL: String?
    public var notes: String?
    public var price: Price?
    /// What the extractor dropped and why, for the sheet ("The height it gave is not in the description.").
    public var dropped: [String]

    public init(
        name: String? = nil, maker: String? = nil, kind: FurnitureKind? = nil, width: Dimension? = nil,
        depth: Dimension? = nil, height: Dimension? = nil, productURL: String? = nil, notes: String? = nil,
        price: Price? = nil, dropped: [String] = []
    ) {
        self.name = name
        self.maker = maker
        self.kind = kind
        self.width = width
        self.depth = depth
        self.height = height
        self.productURL = productURL
        self.notes = notes
        self.price = price
        self.dropped = dropped
    }
}

/// Reads a pasted product description into a proposal: one counted model call. The app passes the real one
/// (`AtelierStudioModels`); tests pass a stand-in.
public protocol PieceExtracting: Sendable {
    /// The models the owner may pick, by registry name.
    var modelNames: [String] { get }
    func propose(from description: String, modelName: String) async throws(PieceExtractionError) -> PieceFormProposal
}

/// Why a description gave no proposal.
public enum PieceExtractionError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Longer than the limit; checked before any call.
    case tooLong(characters: Int, limit: Int)
    /// Nothing but whitespace; no call was made.
    case empty
    /// The ledger or the launch's cap refused the call; none was made.
    case refused(String)
    /// The call was made and failed; it was counted.
    case failed(String)
    /// The call was made and the model answered without the fields asked for, in prose or broken JSON; it was counted,
    /// and the answer is in the log, never shown (decision 802).
    case unexpectedAnswer
    case unknownModel(String)

    public var description: String {
        switch self {
        case .tooLong(let characters, let limit):
            "The description is \(characters) characters long; paste at most \(limit)."
        case .empty: "Paste a product description first."
        case .refused(let reason): reason
        case .failed(let reason): "The model could not read the description: \(reason)"
        case .unexpectedAnswer: "The model could not read the description: it didn't return the expected fields."
        case .unknownModel(let name): "No model is named '\(name)'."
        }
    }
}

/// The piece sheet's form: a piece's fields as text, in inches or centimeters, with the fields a model proposed marked
/// until the owner confirms them (decision 308).
public struct PieceForm: Sendable, Equatable {
    public enum Field: String, Sendable, CaseIterable {
        case name, maker, kind, width, depth, height, price, productURL, notes
    }

    public enum Unit: String, Sendable, CaseIterable {
        case inches, centimeters
    }

    /// The longest description a model is asked to read: 20,000 characters.
    public static let maximumDescriptionLength = 20_000
    /// The longest length the form takes: 6 m.
    public static let maximumMeters = 6.0

    public var name = ""
    public var maker = ""
    public var productURL = ""
    public var notes = ""
    /// The price as written (`$1,899`), read with `ProductPrice.read` in US dollars when no currency is named.
    public var price = ""
    public var kind: FurnitureKind = .other
    public var width = ""
    public var depth = ""
    public var height = ""
    public private(set) var unit: Unit = .inches
    public var status: Piece.Status = .considering
    /// Fields a model proposed and the owner has not confirmed or typed over.
    public private(set) var proposed: Set<Field> = []
    /// Whether the height is one nobody measured, such as MagicPlan's (decision 576): shown beside the field, cleared
    /// by typing a height or by `confirmHeight()`, and never blocking a save.
    public internal(set) var heightUnconfirmed = false

    public init(unit: Unit = .inches) {
        self.unit = unit
    }

    /// The form for an existing piece, lengths shown in `unit`.
    public init(piece: Piece, unit: Unit) {
        self.unit = unit
        name = piece.name
        maker = piece.maker ?? ""
        productURL = piece.productURL ?? ""
        notes = piece.notes ?? ""
        kind = piece.kind
        width = PieceForm.format(piece.size.width, in: unit)
        depth = PieceForm.format(piece.size.depth, in: unit)
        height = PieceForm.format(piece.size.height, in: unit)
        price = piece.price?.words ?? ""
        status = piece.status
        heightUnconfirmed = piece.heightUnconfirmed == true
    }

    /// Marks the height measured, as it stands.
    public mutating func confirmHeight() {
        heightUnconfirmed = false
    }

    /// Fills each field the proposal holds and marks it proposed; fields it lacks keep what was there.
    public mutating func apply(_ proposal: PieceFormProposal) {
        func propose(_ field: Field, _ text: String?) {
            guard let text else { return }
            setText(field, text)
            proposed.insert(field)
        }
        propose(.name, proposal.name)
        propose(.maker, proposal.maker)
        if let kind = proposal.kind {
            self.kind = kind
            proposed.insert(.kind)
        }
        propose(.width, proposal.width.map { PieceForm.format($0.meters, in: unit) })
        propose(.depth, proposal.depth.map { PieceForm.format($0.meters, in: unit) })
        propose(.height, proposal.height.map { PieceForm.format($0.meters, in: unit) })
        propose(.price, proposal.price?.money.words)
        propose(.productURL, proposal.productURL)
        propose(.notes, proposal.notes)
    }

    public mutating func confirm(_ field: Field) {
        proposed.remove(field)
    }

    /// Confirms every proposed field at once, as each field's own Confirm does (decision 705). An unmeasured height is
    /// a different question, a measurement still to take, and stays for its own Confirm.
    public mutating func confirmAll() {
        proposed.removeAll()
    }

    /// Sets a field's text as the owner typed it, which confirms it. For `.kind` the text is a `FurnitureKind` raw
    /// value; any other text leaves the kind as it was.
    public mutating func set(_ field: Field, to text: String) {
        if field == .kind {
            guard let kind = FurnitureKind(rawValue: text) else { return }
            self.kind = kind
        } else {
            setText(field, text)
        }
        proposed.remove(field)
        if field == .height { heightUnconfirmed = false }
    }

    /// Sets the kind as the owner chose it, which confirms it.
    public mutating func setKind(_ kind: FurnitureKind) {
        set(.kind, to: kind.rawValue)
    }

    /// Changes the unit and rewrites each length field that parses in the new unit.
    public mutating func setUnit(_ unit: Unit) {
        let lengths = [Field.width, .depth, .height].map { ($0, meters($0)) }
        self.unit = unit
        for (field, meters) in lengths {
            if let meters { setText(field, PieceForm.format(meters, in: unit)) }
        }
    }

    /// A length field in meters: `Length.parse` when the text names a unit (`84"`, `7' 0"`, `213 cm`), else a bare
    /// number in the form's unit; `nil` when it is neither, not finite, not above zero, or above 6 m.
    public func meters(_ field: Field) -> Double? {
        let text = self.text(field).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let value: Double?
        if let number = Double(text) {
            value = number * (unit == .inches ? Length.metersPerInch : 0.01)
        } else {
            value = Length.parse(text)
        }
        guard let value, value.isFinite, value > 0, value <= PieceForm.maximumMeters else { return nil }
        return value
    }

    /// Notes that do not block saving: a dimension outside `kind.typicalSize`'s range ("Wider than the usual sofa,
    /// 5′ 11″ to 7′ 10½″; check the unit.").
    public var warnings: [Field: String] {
        let typical = kind.typicalSize
        let kindWords = ItemFactory.sentenceWords(kind)
        var warnings: [Field: String] = [:]
        for (field, range, more, less) in [
            (Field.width, typical.width, "Wider", "Narrower"), (.depth, typical.depth, "Deeper", "Shallower"),
            (.height, typical.height, "Taller", "Shorter"),
        ] {
            guard let meters = meters(field), !range.contains(meters) else { continue }
            let span = "\(Length.feetAndInches(range.lowerBound)) to \(Length.feetAndInches(range.upperBound))"
            warnings[field] =
                "\(meters > range.upperBound ? more : less) than the usual \(kindWords), \(span); check "
                + "the unit."
        }
        return warnings
    }

    /// The draft, or every problem by field: an empty name, a length that does not parse, a price that does not read
    /// ("Not a price."), a product URL that is not `http` or `https` with a host, and each field still proposed ("Confirm the proposed value.").
    public func validated() -> Result<PieceDraft, PieceFormProblems> {
        var problems: [Field: String] = [:]
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty { problems[.name] = "Enter a name." }
        for field in [Field.width, .depth, .height] where meters(field) == nil {
            problems[field] =
                unit == .inches
                ? "Enter a length up to 19′ 8″, such as 84 or 7′ 0″."
                : "Enter a length up to 600 cm, such as 213 or 7′ 0″."
        }
        let priceText = price.trimmingCharacters(in: .whitespacesAndNewlines)
        let money = priceText.isEmpty ? nil : ProductPrice.read(priceText, defaultCurrency: "USD")
        if !priceText.isEmpty, money == nil { problems[.price] = "Not a price." }
        let url = productURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty, !Piece.isWebAddress(url) {
            problems[.productURL] = "Enter a web address starting http:// or https://."
        }
        for field in proposed where problems[field] == nil {
            problems[field] = PieceFormProblems.confirmProposed
        }
        guard problems.isEmpty, let width = meters(.width), let depth = meters(.depth), let height = meters(.height)
        else { return .failure(PieceFormProblems(byField: problems)) }
        func optional(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return .success(
            PieceDraft(
                name: trimmedName, maker: optional(maker), productURL: optional(url), kind: kind,
                size: ItemSize(width: width, depth: depth, height: height), notes: optional(notes), status: status,
                price: money))
    }

    /// The text of `field`; the kind's raw value for `.kind`.
    public func text(_ field: Field) -> String {
        switch field {
        case .name: name
        case .maker: maker
        case .kind: kind.rawValue
        case .width: width
        case .depth: depth
        case .height: height
        case .price: price
        case .productURL: productURL
        case .notes: notes
        }
    }

    private mutating func setText(_ field: Field, _ text: String) {
        switch field {
        case .name: name = text
        case .maker: maker = text
        case .kind: if let kind = FurnitureKind(rawValue: text) { self.kind = kind }
        case .width: width = text
        case .depth: depth = text
        case .height: height = text
        case .price: price = text
        case .productURL: productURL = text
        case .notes: notes = text
        }
    }

    /// `meters` as the form shows it: inches or centimeters to one decimal, a trailing `.0` dropped (`84`, `84.5`,
    /// `213.4`).
    public static func format(_ meters: Double, in unit: Unit) -> String {
        let value = meters / (unit == .inches ? Length.metersPerInch : 0.01)
        let tenths = (value * 10).rounded() / 10
        if tenths == tenths.rounded() { return String(Int(tenths)) }
        return String(format: "%.1f", tenths)
    }
}

/// Why a form cannot be saved yet, field by field.
public struct PieceFormProblems: Error, Sendable, Equatable {
    /// The message for a field a model proposed and the owner has not confirmed.
    public static let confirmProposed = "Confirm the proposed value."

    public var byField: [PieceForm.Field: String]

    public init(byField: [PieceForm.Field: String]) {
        self.byField = byField
    }

    /// The fields with a problem, in the form's order.
    public var fields: [PieceForm.Field] {
        PieceForm.Field.allCases.filter { byField[$0] != nil }
    }
}
