import AtelierCore
import AtelierDesigner
import Foundation

/// One made-up request of the edit parser's small eval (decision 1216): the layout it is about, the owner's words and
/// what they should be read as. All of them are in `Evals/edit-requests/cases.json`.
public struct EditRequestCase: Codable, Sendable, Equatable {
    /// How far a length may be from the one expected, in meters.
    public static let lengthTolerance = 0.01

    /// A fixture room, and the variant of its layout.
    public var room: String
    public var layout: String
    /// The selected item's ID, which "this" names.
    public var selected: String?
    public var words: String
    /// The request as it should be read. A question stands for any question.
    public var expected: ParsedRequest

    public init(room: String, layout: String, selected: String?, words: String, expected: ParsedRequest) {
        self.room = room
        self.layout = layout
        self.selected = selected
        self.words = words
        self.expected = expected
    }

    /// The cases in `file`, in its order. Throws `EvalSuiteError` when the file does not read, a room or layout is not a
    /// fixture, or a case names an item, wall, opening, zone or style that its layout, its room or `profiles` lacks.
    public static func load(
        from file: URL, fixtures: FixtureCatalog, profiles: [DesignProfile]
    ) throws -> [EditRequestCase] {
        let cases: [EditRequestCase]
        do {
            cases = try ContractCoding.decoder.decode([EditRequestCase].self, from: Data(contentsOf: file))
        } catch {
            throw EvalSuiteError.unreadable(file: file.lastPathComponent, reason: String(describing: error))
        }
        for (index, item) in cases.enumerated() {
            let id = "\(index + 1), \"\(item.words)\","
            let input: EditParserInput
            do {
                input = try item.input(fixtures: fixtures, profiles: profiles)
            } catch {
                throw EvalSuiteError.invalidCase(id: id, problems: [String(describing: error)])
            }
            let unknown = item.unknownNames(in: input)
            guard unknown.isEmpty else {
                throw EvalSuiteError.invalidCase(
                    id: id, problems: unknown.map { "it names '\($0)', which is not there" })
            }
        }
        return cases
    }

    /// What the parser is shown of the case: no house piece and no earlier turn. An item the case expects to be
    /// unlocked is shown locked, which no fixture's is, since a model may well ask back about one that is not.
    public func input(fixtures: FixtureCatalog, profiles: [DesignProfile]) throws -> EditParserInput {
        var shown = try fixtures.layout(room: room, variant: layout)
        if case .edits(let edits, _) = expected {
            for case .unlock(let itemID) in edits {
                for index in shown.items.indices where shown.items[index].id == itemID {
                    shown.items[index].locked = true
                }
            }
        }
        return EditParserInput(
            room: try fixtures.room(room), layout: shown, selectedItemID: selected, profiles: profiles, housePieces: [],
            turns: [], words: words)
    }

    /// Whether `answer` reads the request as expected: the same edits in the same order, by type, by the IDs, kinds and
    /// purposes they name and by the kind of direction, turn or resize, with each length within `lengthTolerance` and a
    /// swap's price ceiling the same amount as Core reads it (`DollarWords`), so a ceiling Core cannot read does not pass. A
    /// swap's size and other words are not compared. An answer with an edit Core dropped does not pass. Where a
    /// question is expected, any question passes.
    public func passes(_ answer: ParsedRequest) -> Bool {
        switch (expected, answer) {
        case (.question, .question): true
        case (.edits(let wanted, _), .edits(let read, let dropped)):
            dropped.isEmpty && wanted.count == read.count && zip(wanted, read).allSatisfy(Self.matches)
        default: false
        }
    }

    private static func matches(_ wanted: RequestedEdit, _ read: RequestedEdit) -> Bool {
        switch (wanted, read) {
        case (.move(let item, let direction, let distance), .move(let readItem, let readDirection, let readDistance)):
            item == readItem && direction == readDirection && isClose(distance, readDistance)
        case (
            .resize(let item, .size(let width, let depth, let height)),
            .resize(let readItem, .size(let readWidth, let readDepth, let readHeight))
        ):
            item == readItem && isClose(width, readWidth) && isClose(depth, readDepth) && isClose(height, readHeight)
        case (.swap(let item, let constraint), .swap(let readItem, let readConstraint)):
            item == readItem && constraint.profileID == readConstraint.profileID
                && isSamePrice(constraint.priceCeiling, readConstraint.priceCeiling)
        case (.restyle(let profileID, _), .restyle(let readProfileID, _)):
            profileID == readProfileID
        default:
            wanted == read
        }
    }

    /// Both absent or blank, or both one amount of dollars, the same.
    private static func isSamePrice(_ wanted: String?, _ read: String?) -> Bool {
        let wanted = wanted ?? ""
        let read = read ?? ""
        let isWanted = !wanted.allSatisfy(\.isWhitespace)
        guard isWanted == !read.allSatisfy(\.isWhitespace) else { return false }
        guard isWanted else { return true }
        guard let amount = DollarWords.amount(in: wanted) else { return false }
        return DollarWords.amount(in: read) == amount
    }

    /// Both absent, or within the tolerance; the last term absorbs rounding at its edge.
    private static func isClose(_ wanted: Double?, _ read: Double?) -> Bool {
        guard let wanted, let read else { return wanted == nil && read == nil }
        return abs(wanted - read) <= lengthTolerance + 1e-9
    }

    /// Every ID the case names that its layout, its room or the styles lack.
    private func unknownNames(in input: EditParserInput) -> [String] {
        let items = Set(input.layout.items.map(\.id))
        let walls = Set(input.room.walls.map(\.id))
        let openings = Set(input.room.openings.map(\.id))
        let zones = Set(input.layout.zones.map(\.id))
        let styles = Set(input.profiles.map(\.id))
        var unknown: [String] = []
        func check(_ id: String?, _ known: Set<String>) {
            if let id, !known.contains(id) { unknown.append(id) }
        }
        check(selected, items)
        guard case .edits(let edits, _) = expected else { return unknown }
        for edit in edits {
            switch edit {
            case .move(let item, let direction, _):
                check(item, items)
                switch direction {
                case .towardWall(let wall): check(wall, walls)
                case .towardItem(let target), .awayFromItem(let target): check(target, items)
                case .left, .right, .forward, .back: break
                }
            case .rotate(let item, let target):
                check(item, items)
                switch target {
                case .faceItem(let target): check(target, items)
                case .faceOpening(let opening): check(opening, openings)
                case .faceWall(let wall): check(wall, walls)
                case .quarterLeft, .quarterRight, .half: break
                }
            case .resize(let item, _), .remove(let item), .lock(let item), .unlock(let item):
                check(item, items)
            case .swap(let item, let constraint):
                check(item, items)
                check(constraint.profileID, styles)
            case .add(let request):
                check(request.zoneID, zones)
                check(request.besideItemID, items)
                // The eval shows no house piece.
                check(request.pieceID, [])
            case .restyle(let profileID, _):
                check(profileID, styles)
            case .changeZoneIntent(let zone, _):
                check(zone, zones)
            case .tryAlternative(.item(let item)):
                check(item, items)
            case .tryAlternative(.zone(let zone)):
                check(zone, zones)
            case .tryAlternative(.room):
                break
            }
        }
        return unknown
    }
}
