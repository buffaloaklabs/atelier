import AtelierCore
import Foundation

/// What a listing's model needs to match the page's selection, and the sentences that say so (decisions 545 and 547).
public enum FinishPlan {
    /// Whether to mirror a model showing `modelHand` to the selection's `selectionHand`, and a sentence when either is
    /// not known for a kind that comes in a left or right hand: mirror only when both are known and differ.
    public static func mirror(selectionHand: Handedness?, modelHand: Handedness?, kind: FurnitureKind?) -> (
        mirror: Bool, sentence: String?
    ) {
        switch (selectionHand, modelHand) {
        case (let chosen?, let shown?): return (chosen != shown, nil)
        case (nil, nil):
            guard let kind, SelectionText.handed.contains(kind) else { return (false, nil) }
            return (false, "The page did not say which hand.")
        case (nil, _?): return (false, "The page did not say which hand.")
        case (_?, nil):
            return (false, "Drawing Room does not know which hand the model shows; use Mirror if it is wrong.")
        }
    }

    /// Where the fabric is read from: the page's swatch of it, else a photo of the product in it.
    public enum FabricSource: Sendable, Equatable {
        case swatch(URL)
        case photo(URL)

        public var url: URL {
            switch self {
            case .swatch(let url), .photo(let url): url
            }
        }
    }

    /// The finishes a selection asks for and where each comes from, before any is downloaded or baked.
    public struct Choice: Sendable, Equatable {
        public var fabric: FabricSource?
        public var fabricValue: String?
        public var legs: BuiltInFinish?
        public var legsValue: String?
        /// The swatch's width as the page states it.
        public var swatchMeters: Double?
        /// What will not be finished, and why.
        public var sentences: [String]

        public init(
            fabric: FabricSource? = nil, fabricValue: String? = nil, legs: BuiltInFinish? = nil,
            legsValue: String? = nil, swatchMeters: Double? = nil, sentences: [String] = []
        ) {
            self.fabric = fabric
            self.fabricValue = fabricValue
            self.legs = legs
            self.legsValue = legsValue
            self.swatchMeters = swatchMeters
            self.sentences = sentences
        }

        /// The parts the choice can finish.
        public var parts: Set<AppliedFinish.Part> {
            var parts: Set<AppliedFinish.Part> = []
            if fabric != nil { parts.insert(.upholstery) }
            if legs != nil { parts.insert(.legs) }
            return parts
        }
    }

    /// The sentence for legs asked for that the model does not have.
    public static let noLegsSentence = "Drawing Room found no legs on this model, so the leg finish was not applied."

    /// The sentence for a model the maker's own viewer made in the page's selection (decision 858).
    public static let makersOwnModelSentence = "The model is the maker's own, in the fabric and legs the page shows."

    /// The finishes `selection` asks for (decision 547): its fabric from the page's first swatch of it, else from the
    /// first photo whose words name it; its legs from the built-in finish its value names. A fabric option with
    /// neither, a leg finish Drawing Room does not know, and a selection naming no fabric are said, not guessed.
    ///
    /// A fabric is offered only for a kind that may be upholstered (decision 555); on another kind, a "Color" option
    /// naming a built-in finish is its legs' finish.
    ///
    /// A model the maker's own viewer made in the page's selection (`makersOwnModel`, a Cylindo viewer's; decision
    /// 858) is already in its fabric and legs, so nothing is finished, and a selection naming either says so.
    public static func finishes(
        selection: ProductSelection?, listing: ProductListing?, kind: FurnitureKind? = nil,
        makersOwnModel: Bool = false
    ) -> Choice {
        var choice = Choice(sentences: [])
        guard var selection else { return choice }
        if makersOwnModel {
            if selection.fabric != nil || selection.legs != nil { choice.sentences.append(makersOwnModelSentence) }
            return choice
        }
        if let kind, !mayBeUpholstered(kind) {
            if let index = selection.options.firstIndex(where: { $0.role == .fabric }) {
                let option = selection.options[index]
                let named = option.name?.lowercased()
                let isColor = named.map { $0.contains("color") || $0.contains("colour") } ?? true
                let finish = SelectionReader.namesMaterial(option.value) ? nil : BuiltInFinish.match(option.value)
                selection.options[index].role = isColor && selection.legs == nil && finish != nil ? .legs : .other
            }
            if let legs = selection.legs {
                choice.legsValue = legs.value
                choice.legs = BuiltInFinish.match(legs.value)
                if choice.legs == nil {
                    choice.sentences.append(
                        "The page's leg finish, \(legs.value), is not one Drawing Room knows; the legs keep the model's color."
                    )
                }
            }
            return choice
        }
        if let fabric = selection.fabric {
            choice.fabricValue = fabric.value
            if let swatch = listing?.swatches?.first {
                choice.fabric = .swatch(swatch)
                choice.swatchMeters = listing?.swatchMeters
            } else if let listing,
                let photo = listing.photos.first(where: { photo in
                    guard let text = listing.photoTexts?[photo.absoluteString] else { return false }
                    return SelectionPhotoMatch.match(text: text, selection: selection, productName: listing.name)
                        .fabric == true
                })
            {
                choice.fabric = .photo(photo)
            } else {
                choice.sentences.append(
                    "The page shows no swatch or photo of the fabric, \(fabric.value), so the model keeps its own.")
            }
        } else {
            choice.sentences.append("The page did not say which fabric.")
        }
        if let legs = selection.legs {
            choice.legsValue = legs.value
            if let finish = BuiltInFinish.match(legs.value) {
                choice.legs = finish
            } else {
                choice.sentences.append(
                    "The page's leg finish, \(legs.value), is not one Drawing Room knows; the legs keep the model's color."
                )
            }
        }
        return choice
    }

    /// Whether a kind may be upholstered, so a fabric can be offered for it: seating, ottomans, beds and anything
    /// unnamed.
    public static func mayBeUpholstered(_ kind: FurnitureKind) -> Bool {
        switch kind {
        case .sofa, .loveseat, .sectional, .armchair, .ottoman, .bench, .bed, .deskChair, .diningChair, .other: true
        default: false
        }
    }

    /// The line beside a part's toggle.
    public static func line(_ part: AppliedFinish.Part, choice: Choice) -> String? {
        switch part {
        case .upholstery:
            guard let fabric = choice.fabric, let value = choice.fabricValue else { return nil }
            switch fabric {
            case .swatch:
                let width = inches(choice.swatchMeters ?? FinishPlan.defaultSwatchMeters)
                return choice.swatchMeters == nil
                    ? "Fabric: \(value), from the page's swatch, at an assumed \(width) across."
                    : "Fabric: \(value), from the page's swatch, at \(width) across."
            case .photo:
                return "Fabric: \(value), a woven stand-in in the color of a photo of it (approximate)."
            }
        case .legs:
            guard let legs = choice.legs else { return nil }
            return "Legs: built-in \(legs.name) (approximate)."
        }
    }

    /// The width a swatch spans when its page does not say: 10 cm, as `FabricSwatch.defaultSwatchMeters`.
    public static let defaultSwatchMeters = 0.10

    /// A length under a foot in inches alone ("4″"), else in feet and inches.
    static func inches(_ meters: Double) -> String {
        let text = Length.feetAndInches(meters)
        return text.hasPrefix("0′ ") ? String(text.dropFirst(3)) : text
    }

    /// The finishes saved with a piece: each part `finished` recolored, its option's value, its color and its source.
    public static func applied(_ choice: Choice, finished: FinishedModel) -> [AppliedFinish] {
        var applied: [AppliedFinish] = []
        if finished.recolored.contains(.upholstery), let fabric = choice.fabric, let value = choice.fabricValue,
            let color = finished.fabricColor
        {
            let source: AppliedFinish.Source =
                switch fabric {
                case .swatch(let url): .swatch(url: url.absoluteString)
                case .photo(let url): .fabricPhoto(url: url.absoluteString)
                }
            applied.append(AppliedFinish(part: .upholstery, optionValue: value, color: color, source: source))
        }
        if finished.recolored.contains(.legs), let legs = choice.legs, let value = choice.legsValue {
            applied.append(
                AppliedFinish(part: .legs, optionValue: value, color: legs.color, source: .builtIn(name: legs.name)))
        }
        return applied
    }
}

/// A listing's model finished for its selection: the finished copy, the sentences shown under it, the finishes the
/// selection asked for and those baked.
public struct ListingFinish: Sendable, Equatable {
    public var model: FinishedModel?
    public var notes: [String]
    public var choice: FinishPlan.Choice
    /// The parts that can be turned on and off: those chosen, less one asked for and not found on the model.
    public var available: Set<AppliedFinish.Part>
    /// The finishes baked, for the piece.
    public var applied: [AppliedFinish]
}

extension ListingJob {
    /// `entry`'s models finished for the page's selection into `workFolder` (decisions 545 and 547): mirrored when
    /// `mirror` says, or, when it is `nil`, when the selection's hand and the model's differ; its fabric baked from the
    /// page's swatch or a photo of it, and its legs toned to a built-in finish, each among `parts`, unless the model is
    /// a Cylindo viewer's, made in the selection already (decision 858). `model` is `nil`
    /// with no finisher, or when the entry has no model, so the caller uses the catalog's models as they are; a failure
    /// keeps them too, with its sentence.
    public static func finish(
        _ entry: CatalogEntry, selection: ProductSelection?, listing: ProductListing? = nil, kind: FurnitureKind?,
        mirror: Bool?, parts: Set<AppliedFinish.Part> = Set(AppliedFinish.Part.allCases), services: ListingServices,
        workFolder: URL, placement: FinishRequest.Placement? = nil
    ) async -> ListingFinish {
        let plan = FinishPlan.mirror(selectionHand: selection?.handedness, modelHand: entry.modelHand, kind: kind)
        let choice = FinishPlan.finishes(
            selection: selection, listing: listing, kind: kind,
            makersOwnModel: CylindoViewerModel.madeTheModel(of: entry))
        var result = ListingFinish(model: nil, notes: [], choice: choice, available: choice.parts, applied: [])
        if mirror == nil, let sentence = plan.sentence { result.notes.append(sentence) }
        result.notes += choice.sentences
        guard let finisher = services.finisher, let working = services.catalog.modelURL(for: entry) else {
            return result
        }
        var request = FinishRequest(mirror: mirror ?? plan.mirror, frontTurnDegrees: entry.frontTurnDegrees)
        request.placement = placement
        if parts.contains(.upholstery), let fabric = choice.fabric {
            switch await downloadFinishSource(fabric.url, services: services, workFolder: workFolder) {
            case .success(let file):
                switch fabric {
                case .swatch: request.upholstery = .swatch(file: file, meters: choice.swatchMeters)
                case .photo: request.upholstery = .photo(file: file)
                }
            case .failure(let failure):
                result.notes.append(failure.sentence)
                result.available.remove(.upholstery)
            }
        }
        if parts.contains(.legs) { request.legs = choice.legs?.color }
        do {
            let finished = try await finisher.finish(
                working: working, full: services.catalog.fullModelURL(for: entry), request: request,
                workFolder: workFolder)
            result.notes += finished.notes
            // A part asked for and not baked (no legs found, no fabric read) cannot be turned on.
            result.available.subtract(request.parts.subtracting(finished.recolored))
            result.applied = FinishPlan.applied(choice, finished: finished)
            result.model = finished
        } catch {
            result.notes.append("The model was not finished: \(error.description)")
        }
        return result
    }

    /// The swatch or photo at `url`, downloaded as `downloadFinishSource` does; `nil` when it cannot be, for Retry with
    /// Tripo…'s image (decision 568).
    public static func finishSource(_ url: URL, services: ListingServices, workFolder: URL) async -> URL? {
        try? await downloadFinishSource(url, services: services, workFolder: workFolder).get()
    }

    /// The swatch or photo at `url`, downloaded once into `<workFolder>/finish-sources/` through the transport, at most
    /// `maximumPhotoBytes`; a sentence when it cannot be.
    static func downloadFinishSource(_ url: URL, services: ListingServices, workFolder: URL) async -> Result<
        URL, FinishSourceFailure
    > {
        let folder = workFolder.appending(path: "finish-sources", directoryHint: .isDirectory)
        let name = url.lastPathComponent.isEmpty ? "source" : url.lastPathComponent
        // Named by a hash of the address, so a source is downloaded once and two with one file name stay apart.
        let hash = url.absoluteString.utf8.reduce(UInt64(5381)) { ($0 &<< 5) &+ $0 &+ UInt64($1) }
        let file = folder.appending(path: "\(String(hash, radix: 36))-\(name)")
        if FileManager.default.fileExists(atPath: file.path) { return .success(file) }
        let failure = FinishSourceFailure(
            "The page's image of the fabric could not be downloaded, so the model keeps its own.")
        guard url.scheme == "https" || url.scheme == "http" else { return .failure(failure) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await services.transport.download(url, to: file, maximumBytes: maximumPhotoBytes) { _ in }
            return .success(file)
        } catch {
            return .failure(failure)
        }
    }

    struct FinishSourceFailure: Error {
        var sentence: String
        init(_ sentence: String) { self.sentence = sentence }
    }
}
