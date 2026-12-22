import AtelierCore
import Foundation

/// An `EditRequestWire` read into Core's terms (decision 1203): every ID checked against the layout and the room, every
/// length read by `LengthWords`, every kind, purpose and style checked against Core's lists.
public enum EditRequestConversion {
    /// The question when a request names no edit and asks nothing.
    public static let whatShouldChange = "What should change in this layout?"
    /// How long a model's own question may be, in characters.
    public static let questionLimit = 300

    /// A wire answer read, and whether anything in it could be.
    public struct Reading: Sendable, Equatable {
        public var parsed: ParsedRequest
        /// Whether `parsed` is a question Core fell back to because it read nothing in the answer: `couldNotRead`,
        /// `whatShouldChange` or one naming what could not be found, which the model may have invented. False for the
        /// model's own question and for one that asks the owner to choose, such as which armchair or how far.
        public var isFallbackQuestion: Bool
    }

    /// `read(_:words:layout:room:profileTitles:pieceIDs:)`'s request alone.
    public static func convert(
        _ wire: EditRequestWire, words: String, layout: Layout, room: Room,
        profileTitles: [String: String], pieceIDs: [String]
    ) -> ParsedRequest {
        read(
            wire, words: words, layout: layout, room: room, profileTitles: profileTitles, pieceIDs: pieceIDs
        ).parsed
    }

    /// Never throws. Checks IDs against `layout` and `room`, kinds and purposes against Core's lists, and profile IDs
    /// against `profileTitles`' keys. An edit that cannot be read is dropped with an issue at `/edits/<i>/<field>`.
    ///
    /// A question is never lost: when a dropped edit asks one (which item, how far, what size, which style), the
    /// result is the first such question, even when other edits were read. Otherwise it is the edits read, with the
    /// issues of those dropped, whenever one edit was read. When none was, it is the wire's own question (trimmed, cut
    /// at `questionLimit`), else a fallback question, marked as one: naming what the first dropped edit named that could
    /// not be found, else `whatShouldChange`. `words` is the owner's request, kept in a swap's constraint and as a
    /// restyle's instruction, and it decides whether a length counts: with no number in it (`LengthWords.holdsNumber`), a
    /// length is the model's own, so a move takes the default step and a size is asked for.
    public static func read(
        _ wire: EditRequestWire, words: String, layout: Layout, room: Room,
        profileTitles: [String: String], pieceIDs: [String]
    ) -> Reading {
        let reader = Reader(
            words: words, layout: layout, room: room, profileTitles: profileTitles, pieceIDs: Set(pieceIDs))
        var edits: [RequestedEdit] = []
        var dropped: [ValidationIssue] = []
        var question: String?
        var unreadable: String?
        for (index, edit) in wire.edits.enumerated() {
            do {
                edits.append(try reader.read(edit))
            } catch {
                dropped.append(ValidationIssue(path: "/edits/\(index)/\(error.field)", problem: error.problem))
                if question == nil { question = error.question }
                if unreadable == nil { unreadable = error.notFound ?? couldNotRead }
            }
        }
        if let question { return Reading(parsed: .question(question), isFallbackQuestion: false) }
        if !edits.isEmpty { return Reading(parsed: .edits(edits, dropped: dropped), isFallbackQuestion: false) }
        let own = quoted(wire.question ?? "", limit: questionLimit)
        if !own.isEmpty { return Reading(parsed: .question(own), isFallbackQuestion: false) }
        return Reading(parsed: .question(unreadable ?? whatShouldChange), isFallbackQuestion: true)
    }

    /// The question when every edit was dropped for a reason that names nothing the owner could correct.
    public static let couldNotRead = "I could not read that request. What should change in this layout?"
    /// How much of a name the model gave a question quotes, in characters.
    static let quotedNameLimit = 60

    /// Why one edit was dropped: the field at fault, the problem, the question it puts to the owner even when other
    /// edits were read, and the question that names what could not be found, used only when no edit was read.
    struct Drop: Error {
        var field: String
        var problem: String
        var question: String?
        var notFound: String?
    }

    /// `text`, which a model wrote, on one line and cut at `limit` characters: how every question and note shows it.
    static func quoted(_ text: String, limit: Int = quotedNameLimit) -> String {
        QuotedName.clean(text, maximumLength: limit, dropping: [])
    }

    /// "I could not find 'sofa-9' in this layout. Which item did you mean?"
    static func notFound(_ text: String, in place: String, which: String) -> String {
        "I could not find '\(quoted(text))' \(place). \(which)"
    }

    struct Reader {
        let words: String
        let layout: Layout
        let room: Room
        let profileTitles: [String: String]
        let pieceIDs: Set<String>

        func read(_ wire: EditWire) throws(Drop) -> RequestedEdit {
            let edit = Self.withoutBlanks(wire)
            switch edit.type {
            case "move":
                let itemID = try item(edit.itemID, field: "itemID")
                let direction = try moveDirection(edit)
                return .move(itemID: itemID, direction: direction, distance: try distance(edit.distance, of: itemID))
            case "rotate":
                return .rotate(itemID: try item(edit.itemID, field: "itemID"), target: try turnTarget(edit))
            case "resize":
                let itemID = try item(edit.itemID, field: "itemID")
                return .resize(itemID: itemID, request: try resizeRequest(edit, of: itemID))
            case "remove": return .remove(itemID: try item(edit.itemID, field: "itemID"))
            case "lock": return .lock(itemID: try item(edit.itemID, field: "itemID"))
            case "unlock": return .unlock(itemID: try item(edit.itemID, field: "itemID"))
            case "swap":
                return .swap(itemID: try item(edit.itemID, field: "itemID"), constraint: try swapConstraint(edit))
            case "add":
                return .add(try addRequest(edit))
            case "restyle":
                return .restyle(profileID: try style(edit.profileID), instruction: words)
            case "changeZoneIntent":
                let zoneID = try zone(edit.zoneID, field: "zoneID")
                guard let text = edit.purpose, let purpose = ZonePurpose(rawValue: text) else {
                    throw Drop(field: "purpose", problem: problem(edit.purpose, "is not a zone purpose"))
                }
                return .changeZoneIntent(zoneID: zoneID, purpose: purpose)
            case "tryAlternative":
                switch edit.scope {
                case "item": return .tryAlternative(scope: .item(id: try item(edit.scopeID, field: "scopeID")))
                case "zone": return .tryAlternative(scope: .zone(id: try zone(edit.scopeID, field: "scopeID")))
                case "room": return .tryAlternative(scope: .room)
                default: throw Drop(field: "scope", problem: problem(edit.scope, "is not item, zone or room"))
                }
            default:
                throw Drop(field: "type", problem: problem(edit.type, "is not an edit this conversation reads"))
            }
        }

        // MARK: - Names

        /// An item's ID: as the layout names it, or a kind word that names exactly one item ("the sofa").
        func item(_ text: String?, field: String) throws(Drop) -> String {
            guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw Drop(field: field, problem: "is missing; the edit names an item")
            }
            let ids = layout.items.map(\.id)
            if ids.contains(text) { return text }
            let name = Self.normalized(text)
            if ids.contains(name) { return name }
            let notFound = EditRequestConversion.notFound(text, in: "in this layout", which: "Which item did you mean?")
            guard let kind = Self.kind(named: text) else {
                throw Drop(
                    field: field, problem: "is '\(quoted(text))', which names no item in the layout", notFound: notFound
                )
            }
            let matches = layout.items.filter { $0.kind == kind }.map(\.id).sorted()
            switch matches.count {
            case 0:
                throw Drop(
                    field: field, problem: "is '\(quoted(text))', and the layout holds no \(Self.words(kind))",
                    notFound: notFound)
            case 1:
                return matches[0]
            default:
                throw Drop(
                    field: field, problem: "is '\(quoted(text))', which names \(matches.count) items",
                    question: "Which \(Self.words(kind)): \(Self.orList(matches))?")
            }
        }

        func wall(_ text: String?, field: String) throws(Drop) -> String {
            guard let text, room.walls.contains(where: { $0.id == text }) else {
                throw Drop(
                    field: field, problem: problem(text, "names no wall of the room"),
                    notFound: text.map {
                        EditRequestConversion.notFound($0, in: "in this room", which: "Which wall did you mean?")
                    })
            }
            return text
        }

        func opening(_ text: String?, field: String) throws(Drop) -> String {
            guard let text, room.openings.contains(where: { $0.id == text }) else {
                throw Drop(
                    field: field, problem: problem(text, "names no opening of the room"),
                    notFound: text.map {
                        EditRequestConversion.notFound(
                            $0, in: "in this room", which: "Which door or window did you mean?")
                    })
            }
            return text
        }

        func zone(_ text: String?, field: String) throws(Drop) -> String {
            guard let text, layout.zones.contains(where: { $0.id == text }) else {
                throw Drop(
                    field: field, problem: problem(text, "names no zone of the layout"),
                    notFound: text.map {
                        EditRequestConversion.notFound($0, in: "in this layout", which: "Which zone did you mean?")
                    })
            }
            return text
        }

        /// A profile's ID, or its title read as one; missing or unknown asks which style.
        func style(_ text: String?) throws(Drop) -> String {
            if let text {
                if profileTitles[text] != nil { return text }
                let wanted = text.trimmingCharacters(in: .whitespaces).lowercased()
                if let match = profileTitles.first(where: { $0.value.lowercased() == wanted }) { return match.key }
            }
            let titles = profileTitles.values.sorted()
            let question = titles.isEmpty ? "Which style?" : "Which style? \(Self.orList(titles))?"
            throw Drop(field: "profileID", problem: problem(text, "names no style"), question: question)
        }

        // MARK: - Parts

        func moveDirection(_ edit: EditWire) throws(Drop) -> MoveDirection {
            switch edit.direction {
            case "towardWall": return .towardWall(wallID: try wall(edit.targetID, field: "targetID"))
            case "towardItem": return .towardItem(itemID: try item(edit.targetID, field: "targetID"))
            case "awayFromItem": return .awayFromItem(itemID: try item(edit.targetID, field: "targetID"))
            case "left": return .left
            case "right": return .right
            case "forward": return .forward
            case "back": return .back
            default: throw Drop(field: "direction", problem: problem(edit.direction, "is not a direction"))
            }
        }

        /// Meters, or nil for the default step: no length, a vague amount, or one the owner's words do not give. Text that is neither, or a zero length,
        /// drops the edit and asks how far.
        func distance(_ text: String?, of itemID: String) throws(Drop) -> Double? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            if LengthWords.isVague(text) { return nil }
            if let meters = LengthWords.parse(text), meters > 0 {
                return LengthWords.holdsNumber(words) ? meters : nil
            }
            throw Drop(
                field: "distance", problem: "is '\(quoted(text))', which is not a length",
                question: "How far should \(itemID) move? I could not read '\(quoted(text))' as a length.")
        }

        func turnTarget(_ edit: EditWire) throws(Drop) -> TurnTarget {
            switch edit.turn {
            case "faceItem": return .faceItem(itemID: try item(edit.targetID, field: "targetID"))
            case "faceOpening": return .faceOpening(openingID: try opening(edit.targetID, field: "targetID"))
            case "faceWall": return .faceWall(wallID: try wall(edit.targetID, field: "targetID"))
            case "quarterLeft": return .quarterLeft
            case "quarterRight": return .quarterRight
            case "half": return .half
            default: throw Drop(field: "turn", problem: problem(edit.turn, "is not a turn"))
            }
        }

        func resizeRequest(_ edit: EditWire, of itemID: String) throws(Drop) -> ResizeRequest {
            switch edit.resize {
            case "smaller": return .smaller
            case "larger": return .larger
            case "size":
                let width = try length(edit.width, field: "width", of: itemID)
                let depth = try length(edit.depth, field: "depth", of: itemID)
                let height = try length(edit.height, field: "height", of: itemID)
                guard width != nil || depth != nil || height != nil else {
                    throw Drop(field: "width", problem: "is missing; a resize to a size names at least one length")
                }
                return .size(width: width, depth: depth, height: height)
            default: throw Drop(field: "resize", problem: problem(edit.resize, "is not smaller, larger or size"))
            }
        }

        func length(_ text: String?, field: String, of itemID: String) throws(Drop) -> Double? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            if let meters = LengthWords.parse(text), meters > 0 {
                if LengthWords.holdsNumber(words) { return meters }
                throw Drop(
                    field: field, problem: "is '\(quoted(text))', which the request does not say",
                    question: "What size should \(itemID) be?")
            }
            throw Drop(
                field: field, problem: "is '\(quoted(text))', which is not a length",
                question: "What size should \(itemID) be? I could not read '\(quoted(text))' as a length.")
        }

        /// The size words Core knows, the rest of the owner's words lowercased, and the whole request.
        func swapConstraint(_ edit: EditWire) throws(Drop) -> SwapConstraint {
            var sizeWords: [SwapConstraint.SizeWord] = []
            var otherWords: [String] = []
            for word in edit.otherWords ?? [] {
                let cleaned = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !cleaned.isEmpty, !otherWords.contains(cleaned) { otherWords.append(cleaned) }
            }
            for word in edit.sizeWords ?? [] {
                let cleaned = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let sizeWord = SwapConstraint.SizeWord(rawValue: cleaned) {
                    if !sizeWords.contains(sizeWord) { sizeWords.append(sizeWord) }
                } else if !cleaned.isEmpty, !otherWords.contains(cleaned) {
                    otherWords.append(cleaned)
                }
            }
            let price = edit.priceCeiling?.trimmingCharacters(in: .whitespacesAndNewlines)
            let profileID = try edit.profileID.map { (text: String) throws(Drop) -> String in try style(text) }
            return SwapConstraint(
                sizeWords: sizeWords, priceCeiling: price?.isEmpty == false ? price : nil, profileID: profileID,
                otherWords: otherWords, words: words)
        }

        /// A kind and where it goes; never a size, which the resolver chooses.
        func addRequest(_ edit: EditWire) throws(Drop) -> AddRequest {
            guard let text = edit.kind, let kind = Self.kind(named: text) else {
                throw Drop(
                    field: "kind", problem: problem(edit.kind, "is not a kind of furniture"),
                    notFound: edit.kind.map {
                        "I could not read '\(quoted($0))' as a kind of furniture. What should I add?"
                    })
            }
            let zoneID = try edit.zoneID.map { (text: String) throws(Drop) -> String in
                try zone(text, field: "zoneID")
            }
            let besideItemID = try edit.targetID.map { (text: String) throws(Drop) -> String in
                try item(text, field: "targetID")
            }
            let pieceID = try edit.pieceID.map { (text: String) throws(Drop) -> String in
                guard pieceIDs.contains(text) else {
                    throw Drop(
                        field: "pieceID", problem: "is '\(quoted(text))', which names no piece in the catalog",
                        notFound: EditRequestConversion.notFound(
                            text, in: "among your pieces", which: "Which piece did you mean?"))
                }
                return text
            }
            return AddRequest(kind: kind, zoneID: zoneID, besideItemID: besideItemID, pieceID: pieceID)
        }

        func problem(_ text: String?, _ reason: String) -> String {
            guard let text else { return "is missing" }
            return "is '\(quoted(text))', which \(reason)"
        }

        // MARK: - Words

        /// Every optional string of the wire; a test holds this list complete.
        private static var optionalFields: [WritableKeyPath<EditWire, String?>] {
            [
                \.itemID, \.direction, \.targetID, \.distance, \.turn, \.resize, \.width, \.depth, \.height,
                \.priceCeiling, \.kind, \.zoneID, \.pieceID, \.profileID, \.purpose, \.scope, \.scopeID,
            ]
        }

        /// `edit` with each blank field left out: `LenientSchema` fills a field a CLI's model left out with an empty
        /// string.
        static func withoutBlanks(_ edit: EditWire) -> EditWire {
            var edit = edit
            for field in optionalFields
            where edit[keyPath: field]?.allSatisfy(\.isWhitespace) == true {
                edit[keyPath: field] = nil
            }
            return edit
        }

        /// "The Floor Lamp" → `floor-lamp`.
        static func normalized(_ text: String) -> String {
            var name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if name.hasPrefix("the ") { name = String(name.dropFirst(4)) }
            return name.split(whereSeparator: { $0.isWhitespace || $0 == "_" }).joined(separator: "-")
        }

        /// The kind a word names: its raw value (`floorLamp`) or its kebab form (`floor-lamp`, "the floor lamp").
        static func kind(named text: String) -> FurnitureKind? {
            let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let name = normalized(text)
            return FurnitureKind.allCases.first { $0.rawValue.lowercased() == raw || $0.kebab == name }
        }

        /// `coffeeTable` → "coffee table".
        static func words(_ kind: FurnitureKind) -> String {
            kind.lowercaseWords.joined(separator: " ")
        }

        /// "a", "a or b", "a, b or c".
        static func orList(_ names: [String]) -> String {
            guard names.count > 1 else { return names.first ?? "" }
            return names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
        }
    }
}
