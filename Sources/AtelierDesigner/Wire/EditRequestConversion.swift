import AtelierCore
import Foundation

/// What a follow-up is read with beside its own words (decision 1203): "armchair-2" answers a question about an earlier
/// request, and "do the same" repeats an earlier move.
public struct EditRequestHistory: Sendable, Equatable {
    /// The owner's words of the requests the questions just before this one were asked about, oldest first.
    public var askedWords: [String]
    /// The distance, in meters, the last proposal's moves asked; `nil` when it moved nothing, or by several distances.
    public var lastMoveDistance: Double?
    /// The one change of size the last proposal's resizes asked; `nil` when it resized nothing, or in several ways.
    public var lastResize: ResizeRequest?

    public init(askedWords: [String] = [], lastMoveDistance: Double? = nil, lastResize: ResizeRequest? = nil) {
        self.askedWords = askedWords
        self.lastMoveDistance = lastMoveDistance
        self.lastResize = lastResize
    }
}

/// An `EditRequestWire` read into Core's terms (decision 1203): every ID checked against the layout and the room, every
/// length read by `LengthWords`, every kind, purpose and style checked against Core's lists. An edit of what is
/// built into the room is read too, by the name given, so `EditResolver` can say it is built in (decision 1368).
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

    /// `read(_:words:history:layout:room:profileTitles:pieceIDs:)`'s request alone.
    public static func convert(
        _ wire: EditRequestWire, words: String, history: EditRequestHistory = EditRequestHistory(), layout: Layout,
        room: Room, profileTitles: [String: String], pieceIDs: [String]
    ) -> ParsedRequest {
        read(
            wire, words: words, history: history, layout: layout, room: room, profileTitles: profileTitles,
            pieceIDs: pieceIDs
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
    /// restyle's instruction, and with `history`'s it decides whether a length counts: with no number in them
    /// (`LengthWords.holdsNumber`), a length is the model's own, so a move takes the default step and a size is asked
    /// for.
    public static func read(
        _ wire: EditRequestWire, words: String, history: EditRequestHistory = EditRequestHistory(), layout: Layout,
        room: Room, profileTitles: [String: String], pieceIDs: [String]
    ) -> Reading {
        let reader = Reader(
            edits: wire.edits, words: words, history: history, layout: layout, room: room, profileTitles: profileTitles,
            pieceIDs: Set(pieceIDs))
        var edits: [RequestedEdit] = []
        var dropped: [ValidationIssue] = []
        var question: String?
        var unreadable: String?
        for (index, edit) in wire.edits.enumerated() {
            do {
                let read = try reader.read(edit)
                edits.append(read)
                if reader.leavesOutALength(read) {
                    dropped.append(
                        ValidationIssue(
                            path: "/edits/\(index)/size", problem: "is a length, which only a move or a resize reads"))
                }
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
    /// The most a stated length changes one side of an item without its size asked for, in meters: 1 foot, and
    /// `mostSizeChangeShare` of the side.
    static let mostSizeChange = 0.3048
    static let mostSizeChangeShare = 1.0 / 3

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
        /// The request's edits as the model wrote them.
        let edits: [EditWire]
        let words: String
        let history: EditRequestHistory
        let layout: Layout
        let room: Room
        let profileTitles: [String: String]
        let pieceIDs: Set<String>

        func read(_ wire: EditWire) throws(Drop) -> RequestedEdit {
            let edit = Self.withoutBlanks(wire)
            if let builtIn = builtInEdit(edit) { return builtIn }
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

        /// `edit` when what it changes is no item of the layout but built into the room, under the name the model gave,
        /// for the resolver to refuse in words or to ask about (decision 1368); `nil` for any other. Its lengths and other
        /// words are not read and what is missing takes a default, since none of it is used.
        private func builtInEdit(_ edit: EditWire) -> RequestedEdit? {
            let named = edit.type == "tryAlternative" && edit.scope == "item" ? edit.scopeID : edit.itemID
            guard let named, !layout.items.contains(where: { $0.id == named || $0.id == Self.normalized(named) }),
                !room.builtIns(named: named).isEmpty
            else { return nil }
            switch edit.type {
            case "move":
                return .move(itemID: named, direction: (try? moveDirection(edit)) ?? .forward, distance: nil)
            case "rotate": return .rotate(itemID: named, target: (try? turnTarget(edit)) ?? .half)
            case "resize": return .resize(itemID: named, request: edit.resize == "larger" ? .larger : .smaller)
            case "remove": return .remove(itemID: named)
            case "lock": return .lock(itemID: named)
            case "unlock": return .unlock(itemID: named)
            case "swap":
                return .swap(
                    itemID: named,
                    constraint: SwapConstraint(
                        sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: [], words: words))
            case "tryAlternative" where edit.scope == "item": return .tryAlternative(scope: .item(id: named))
            default: return nil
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

        /// The owner's words a length is read with: the request's own and, when it only answers a question ("armchair-2",
        /// "2 feet"), those of the requests asked about. One that names an edit is a new request.
        var ownersWords: [String] { (LengthWords.namesAnEdit(words) ? [] : history.askedWords) + [words] }

        /// `request` without the lengths that are not a move's: an item's own size and, beside a resize, the resize's.
        private func movesWords(_ request: String) -> String {
            let words = LengthWords.withoutItemSizes(request)
            return edits.contains { $0.type == "resize" } ? LengthWords.withoutSizeClauses(words) : words
        }

        /// Meters, or nil for the default step, which always means the owner gave this move no length.
        ///
        /// A vague amount with no length beside it is nil, whatever the model wrote. "Do the same" with no length of its
        /// own is the last move's distance, whatever the model wrote, and asks how far when there is none to repeat. So
        /// does a move the model gave no length when the owner's words state one, and one whose length may come from a
        /// request asked about. Text that is neither a length nor vague, or a zero length, drops the edit and asks how
        /// far too. A length that describes an item ("the 6-foot sofa") is not read as one.
        func distance(_ text: String?, of itemID: String) throws(Drop) -> Double? {
            let text = text.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
            let isVague = text.map(LengthWords.isVague) ?? false
            let own = movesWords(words)
            let owners = ownersWords.map(movesWords)
            if LengthWords.saysVagueAmount(own), isVague || !LengthWords.statesLength(own) { return nil }
            let statesLength = owners.contains(where: LengthWords.statesLength)
            let howFar = "How far should \(itemID) move?"
            if !statesLength, owners.contains(where: LengthWords.asksForTheSame) {
                if let last = history.lastMoveDistance { return last }
                throw Drop(field: "distance", problem: "repeats a move with no one distance", question: howFar)
            }
            if let text, !isVague {
                guard let meters = LengthWords.parseStep(text), meters > 0 else {
                    throw Drop(
                        field: "distance", problem: "is '\(quoted(text))', which is not a length",
                        question: "\(howFar) I could not read '\(quoted(text))' as a length.")
                }
                if owners.contains(where: LengthWords.holdsNumber) { return meters }
                guard !history.askedWords.contains(where: LengthWords.statesLength) else {
                    throw Drop(
                        field: "distance", problem: "is '\(quoted(text))', which an earlier request says",
                        question: howFar)
                }
                return nil
            }
            guard !statesLength else {
                throw Drop(field: "distance", problem: "is missing, though the request states one", question: howFar)
            }
            return nil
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

        /// A length the owner's words add to a size ("6 inches narrower") is read by Core, whatever the model wrote, and
        /// changes the side it names, up to `mostSizeChange` and `mostSizeChangeShare` of that side; a longer one asks for
        /// the size. So does any stated length a "smaller" or "larger" would pass over, and one that may be for another
        /// of several resizes. With no length and no size of its own, "do the same" repeats the last proposal's resize.
        func resizeRequest(_ edit: EditWire, of itemID: String) throws(Drop) -> ResizeRequest {
            let said = (LengthWords.statesLength(words) ? [words] : ownersWords).joined(separator: "\n")
            let steps = edit.resize == "smaller" || edit.resize == "larger"
            let resizes = edits.filter { $0.type == "resize" }
            let isUnclear = Drop(
                field: "resize", problem: "is a length that Core cannot tell the use of",
                question: "What size should \(itemID) be? I could not tell how that length changes it.")
            if LengthWords.addsToASize(said) {
                guard resizes.count == 1 || LengthWords.sizeClauseCount(said) == 1,
                    let change = LengthWords.sizeChange(in: said)
                else { throw isUnclear }
                return try smallChange(change, of: itemID)
            }
            if !LengthWords.statesLength(said), LengthWords.sizeClauseCount(words) == 0,
                LengthWords.asksForTheSame(said)
            {
                switch history.lastResize {
                case .by(let width, let depth, let height)?:
                    return try smallChange(SizeChange(width: width, depth: depth, height: height), of: itemID)
                case let last?: return last
                case nil:
                    throw Drop(
                        field: "resize", problem: "repeats a resize with no one size",
                        question: "What size should \(itemID) be?")
                }
            }
            // With no move, swap or add to take it, any length stated is this resize's.
            let isOnlyReader = !edits.contains { ["move", "swap", "add"].contains($0.type) }
            let stated = LengthWords.withoutItemSizes(said, ofNamedItems: true)
            if steps, !resizes.contains(where: { $0.resize == "size" }),
                LengthWords.statesASize(said) || (isOnlyReader && LengthWords.statesLength(stated))
            {
                throw isUnclear
            }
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
                try checkSize(ItemSize(width: width ?? .nan, depth: depth ?? .nan, height: height ?? .nan), of: itemID)
                return .size(width: width, depth: depth, height: height)
            default: throw Drop(field: "resize", problem: problem(edit.resize, "is not smaller, larger or size"))
            }
        }

        /// A size of less than half a side is asked about unless the words say it is the size ("2 feet wide", "to 2 feet")
        /// or only answer the question with a length: a model may copy a change Core could not see as the size.
        private func checkSize(_ size: ItemSize, of itemID: String) throws(Drop) {
            let isAnswer =
                !history.askedWords.isEmpty && LengthWords.statesLength(words) && !LengthWords.namesAnEdit(words)
            guard !isAnswer, !LengthWords.statesASizeItself(words), let now = layout.item(itemID)?.size else { return }
            for (side, now, word) in [
                (size.width, now.width, "wide"), (size.depth, now.depth, "deep"), (size.height, now.height, "tall"),
            ] where side < now / 2 {
                throw Drop(
                    field: "resize", problem: "is a size of less than half the side",
                    question:
                        "What size should \(itemID) be? It is \(Length.feetAndInches(now)) \(word) now, and I could "
                        + "not tell whether \(Length.feetAndInches(side)) is its size or a change. "
                        + "Say how \(word) it should be.")
            }
        }

        /// `change` as a request, or the question when a side changes by more than Core does by a length alone.
        private func smallChange(_ change: SizeChange, of itemID: String) throws(Drop) -> ResizeRequest {
            if change.height != nil, let item = layout.item(itemID), item.mount == .wall || item.kind == .ceilingLight {
                // "2 inches lower" says where it hangs as often as its height.
                throw Drop(
                    field: "resize", problem: "may be how high it hangs",
                    question: "What size should \(itemID) be? I could not tell how that length changes it.")
            }
            if let size = layout.item(itemID)?.size {
                let sides = [
                    (change.width, size.width, "wide"), (change.depth, size.depth, "deep"),
                    (change.height, size.height, "tall"),
                ]
                for (added, now, word) in sides {
                    guard let added else { continue }
                    let most = min(
                        EditRequestConversion.mostSizeChange, now * EditRequestConversion.mostSizeChangeShare)
                    guard abs(added) > most + 1e-6 else { continue }
                    throw Drop(
                        field: "resize", problem: "is a change of more than Core makes by a length alone",
                        question: "What size should \(itemID) be? It is \(Length.feetAndInches(now)) \(word) now, and "
                            + "\(Length.feetAndInches(abs(added))) is more than I change by a length alone.")
                }
            }
            return .by(width: change.width, depth: change.depth, height: change.height)
        }

        /// Whether a swap or an add leaves out a length the owner stated, since neither reads one. A length may be
        /// another edit's: a move's or a resize's beside it.
        func leavesOutALength(_ edit: RequestedEdit) -> Bool {
            switch edit {
            // A built-in's swap is refused whole.
            case .swap(let itemID, _) where layout.item(itemID) == nil: return false
            case .swap, .add: break
            default: return false
            }
            let own = LengthWords.withoutItemSizes(words, ofNamedItems: true)
            guard LengthWords.statesLength(own) else { return false }
            let hasOther = edits.contains { $0.type == "move" || $0.type == "resize" }
            return !hasOther || LengthWords.swapOrAddStatesLength(own)
        }

        func length(_ text: String?, field: String, of itemID: String) throws(Drop) -> Double? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            // "7-foot", from "a 7-foot sofa".
            if let meters = LengthWords.parse(text.replacingOccurrences(of: "-", with: " ")), meters > 0 {
                // An answer that states a length replaces the one asked about.
                let read = LengthWords.statesLength(words) ? [words] : ownersWords
                if read.contains(where: { LengthWords.addsToASize($0, length: text) }) {
                    throw Drop(
                        field: field, problem: "is '\(quoted(text))', which the request adds to the size",
                        question: "What size should \(itemID) be? I could not tell how that length changes it.")
                }
                if ownersWords.contains(where: LengthWords.holdsNumber) { return meters }
                throw Drop(
                    field: field, problem: "is '\(quoted(text))', which the request does not say",
                    question: "What size should \(itemID) be?")
            }
            if LengthWords.parseStep(text) != nil {
                throw Drop(
                    field: field, problem: "is '\(quoted(text))', which adds to the size",
                    question: "What size should \(itemID) be? I could not tell how that length changes it.")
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
