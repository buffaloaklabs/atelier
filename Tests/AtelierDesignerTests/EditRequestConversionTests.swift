import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// `EditRequestConversion` over `living-rect/good`, whose two armchairs are `armchair-1` and `reading-chair-1`, and a
/// copy with `armchair-2` added through `place` (decision 1203). Every request here is made up.
struct EditRequestConversionTests {
    private let room: Room
    private let layout: Layout
    private let withSecondArmchair: Layout
    private let profileTitles = ["made-up-calm": "Made-up calm", "made-up-bold": "Made-up bold"]
    private let pieceIDs = ["made-up-sofa"]

    init() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        room = try catalog.room("living-rect")
        layout = try catalog.layout(room: "living-rect", variant: "good")
        var armchair = try #require(layout.items.first { $0.id == "armchair-1" })
        armchair.id = "armchair-2"
        armchair.position = Vec2(x: armchair.position.x + 0.1, z: armchair.position.z)
        let result = EditApplier.apply([.place(item: armchair)], to: layout, in: try PreparedRoom(room))
        withSecondArmchair = try #require(result.layout)
    }

    private func convert(
        _ edits: [EditWire], question: String? = nil, words: String = "made-up words", in layout: Layout? = nil,
        history: EditRequestHistory = EditRequestHistory()
    ) -> ParsedRequest {
        EditRequestConversion.convert(
            EditRequestWire(edits: edits, question: question), words: words, history: history,
            layout: layout ?? self.layout, room: room, profileTitles: profileTitles, pieceIDs: pieceIDs)
    }

    @Test func everyOperationConverts() throws {
        let wires: [EditWire] = [
            EditWire(type: "move", itemID: "sofa-1", direction: "towardWall", targetID: "wall-2", distance: "a foot"),
            EditWire(type: "move", itemID: "sofa-1", direction: "left", distance: "a bit"),
            EditWire(
                type: "move", itemID: "armchair-1", direction: "awayFromItem", targetID: "sofa-1", distance: "slightly"),
            EditWire(type: "rotate", itemID: "armchair-1", targetID: "door-1", turn: "faceOpening"),
            EditWire(type: "rotate", itemID: "armchair-1", turn: "quarterLeft"),
            EditWire(type: "resize", itemID: "rug-1", resize: "larger"),
            EditWire(type: "resize", itemID: "rug-1", resize: "size", width: "eight feet"),
            EditWire(type: "remove", itemID: "plant-1"),
            EditWire(type: "lock", itemID: "sofa-1"),
            EditWire(type: "unlock", itemID: "sofa-1"),
            EditWire(
                type: "swap", itemID: "coffee-table-1", sizeWords: ["smaller", "round"], priceCeiling: "under $300",
                otherWords: ["Oak"]),
            EditWire(type: "add", kind: "floorLamp", zoneID: "reading", pieceID: "made-up-sofa"),
            EditWire(type: "restyle", profileID: "made-up-calm"),
            EditWire(type: "changeZoneIntent", zoneID: "reading", purpose: "work"),
            EditWire(type: "tryAlternative", scope: "zone", scopeID: "media"),
            EditWire(type: "tryAlternative", scope: "room"),
        ]
        let parsed = convert(wires, words: "Made-up request, a foot, a bit")
        let expected: [RequestedEdit] = [
            .move(itemID: "sofa-1", direction: .towardWall(wallID: "wall-2"), distance: 0.3048),
            .move(itemID: "sofa-1", direction: .left, distance: nil),
            .move(itemID: "armchair-1", direction: .awayFromItem(itemID: "sofa-1"), distance: nil),
            .rotate(itemID: "armchair-1", target: .faceOpening(openingID: "door-1")),
            .rotate(itemID: "armchair-1", target: .quarterLeft),
            .resize(itemID: "rug-1", request: .larger),
            .resize(itemID: "rug-1", request: .size(width: 8 * 0.3048, depth: nil, height: nil)),
            .remove(itemID: "plant-1"),
            .lock(itemID: "sofa-1"),
            .unlock(itemID: "sofa-1"),
            .swap(
                itemID: "coffee-table-1",
                constraint: SwapConstraint(
                    sizeWords: [.smaller], priceCeiling: "under $300", profileID: nil, otherWords: ["oak", "round"],
                    words: "Made-up request, a foot, a bit")),
            .add(AddRequest(kind: .floorLamp, zoneID: "reading", besideItemID: nil, pieceID: "made-up-sofa")),
            .restyle(profileID: "made-up-calm", instruction: "Made-up request, a foot, a bit"),
            .changeZoneIntent(zoneID: "reading", purpose: .work),
            .tryAlternative(scope: .zone(id: "media")),
            .tryAlternative(scope: .room),
        ]
        #expect(parsed == .edits(expected, dropped: []))
        #expect(expected.filter(\.isResolvedBySearch).count == 6)

        let data = try ContractCoding.encoder.encode(parsed)
        #expect(try ContractCoding.decoder.decode(ParsedRequest.self, from: data) == parsed)
        let question = ParsedRequest.question("Which way?")
        #expect(
            try ContractCoding.decoder.decode(ParsedRequest.self, from: ContractCoding.encoder.encode(question))
                == question)
    }

    @Test func unknownIDsAreDroppedWithAnIssue() throws {
        let first = convert([
            EditWire(type: "remove", itemID: "piano-7"),
            EditWire(type: "lock", itemID: "sofa-1"),
        ])
        guard case .edits(let read, let dropped) = first else {
            Issue.record("expected edits, got \(first)")
            return
        }
        #expect(read == [.lock(itemID: "sofa-1")])
        #expect(dropped.map(\.path) == ["/edits/0/itemID"])

        let second = convert([
            EditWire(type: "lock", itemID: "sofa-1"),
            EditWire(type: "move", itemID: "sofa-1", direction: "towardWall", targetID: "wall-9"),
        ])
        #expect(second.issues.map(\.path) == ["/edits/1/targetID"])
        guard case .edits(let kept, _) = second else {
            Issue.record("expected edits, got \(second)")
            return
        }
        #expect(kept == [.lock(itemID: "sofa-1")])
    }

    @Test func anUnknownIDAloneNamesWhatWasNotFound() {
        #expect(
            convert([EditWire(type: "remove", itemID: "piano-7")])
                == .question("I could not find 'piano-7' in this layout. Which item did you mean?"))
        #expect(
            convert([EditWire(type: "move", itemID: "sofa-1", direction: "towardWall", targetID: "wall-9")])
                == .question("I could not find 'wall-9' in this room. Which wall did you mean?"))
        #expect(convert([EditWire(type: "dance")]) == .question(EditRequestConversion.couldNotRead))
    }

    @Test func aQuestionIsNeverLostAmongReadEdits() {
        let parsed = convert(
            [
                EditWire(type: "lock", itemID: "sofa-1"),
                EditWire(type: "rotate", itemID: "armchair", turn: "quarterRight"),
            ], in: withSecondArmchair)
        #expect(parsed == .question("Which armchair: armchair-1, armchair-2 or reading-chair-1?"))
    }

    @Test func aZeroLengthAsksHowFar() {
        let parsed = convert([EditWire(type: "move", itemID: "sofa-1", direction: "left", distance: "0 feet")])
        #expect(parsed == .question("How far should sofa-1 move? I could not read '0 feet' as a length."))
    }

    @Test func aLockedItemStillConverts() throws {
        var locked = layout
        let index = try #require(locked.items.firstIndex { $0.id == "sofa-1" })
        locked.items[index].locked = true
        let parsed = convert(
            [
                EditWire(type: "move", itemID: "sofa-1", direction: "forward", distance: "six inches"),
                EditWire(type: "rotate", itemID: "sofa-1", turn: "half"),
            ], words: "Made-up words, six inches", in: locked)
        #expect(
            parsed
                == .edits(
                    [
                        .move(itemID: "sofa-1", direction: .forward, distance: 6 * Length.metersPerInch),
                        .rotate(itemID: "sofa-1", target: .half),
                    ], dropped: []))
    }

    @Test func anUnreadableLengthAsksHowFar() {
        let parsed = convert([EditWire(type: "move", itemID: "sofa-1", direction: "back", distance: "quite far")])
        #expect(parsed == .question("How far should sofa-1 move? I could not read 'quite far' as a length."))
    }

    @Test func anEmptyAnswerAsksWhatShouldChange() {
        #expect(convert([]) == .question("What should change in this layout?"))
        #expect(convert([], question: "   ") == .question("What should change in this layout?"))
    }

    /// Only a question Core falls back to, having read nothing, is marked (decision 1212): never the model's own, nor
    /// one that asks the owner to choose among what the layout holds.
    @Test func onlyCoresFallbackQuestionsAreMarked() {
        func isFallback(_ edits: [EditWire], question: String? = nil, in layout: Layout? = nil) -> Bool {
            EditRequestConversion.read(
                EditRequestWire(edits: edits, question: question), words: "made-up words",
                layout: layout ?? self.layout, room: room, profileTitles: profileTitles, pieceIDs: pieceIDs
            ).isFallbackQuestion
        }
        let unknownType = EditWire(type: "dance")
        let inventedID = EditWire(type: "remove", itemID: "made-up-9")
        #expect(isFallback([]))
        #expect(isFallback([unknownType]))
        #expect(isFallback([inventedID]))
        #expect(isFallback([EditWire(type: "add", kind: "made-up-kind")]))
        #expect(!isFallback([], question: "Which made-up lamp?"))
        #expect(!isFallback([inventedID], question: "Which made-up lamp?"))
        #expect(!isFallback([EditWire(type: "remove", itemID: "armchair")], in: withSecondArmchair))
        #expect(!isFallback([EditWire(type: "move", itemID: "sofa-1", direction: "left", distance: "made-up")]))
        #expect(!isFallback([EditWire(type: "restyle", profileID: "made-up-9")]))
        #expect(!isFallback([inventedID, EditWire(type: "lock", itemID: "sofa-1")]))
    }

    @Test func aQuestionIsPassedThroughTrimmed() {
        #expect(convert([], question: "  Which wall?\n") == .question("Which wall?"))
        let long = String(repeating: "a", count: 400)
        #expect(convert([], question: long) == .question(String(repeating: "a", count: 300)))
    }

    @Test func aKindNameForOneItemNamesIt() {
        let parsed = convert([
            EditWire(type: "remove", itemID: "sofa"),
            EditWire(type: "lock", itemID: "coffee-table"),
            EditWire(type: "move", itemID: "the floor lamp", direction: "towardItem", targetID: "bookshelf"),
        ])
        #expect(
            parsed
                == .edits(
                    [
                        .remove(itemID: "sofa-1"),
                        .lock(itemID: "coffee-table-1"),
                        .move(itemID: "floor-lamp-1", direction: .towardItem(itemID: "bookshelf-1"), distance: nil),
                    ], dropped: []))
    }

    @Test func aKindNameForSeveralItemsAsksWhich() {
        let parsed = convert([EditWire(type: "remove", itemID: "armchair")], in: withSecondArmchair)
        #expect(parsed == .question("Which armchair: armchair-1, armchair-2 or reading-chair-1?"))
        let two = convert([EditWire(type: "rotate", itemID: "armchair", turn: "quarterRight")])
        #expect(two == .question("Which armchair: armchair-1 or reading-chair-1?"))
    }

    @Test func anUnknownProfileAsksWhichStyle() {
        let expected = ParsedRequest.question("Which style? Made-up bold or Made-up calm?")
        #expect(convert([EditWire(type: "restyle", profileID: "made-up-loud")]) == expected)
        #expect(convert([EditWire(type: "restyle")]) == expected)
        #expect(
            convert([EditWire(type: "restyle", profileID: "Made-up bold")])
                == .edits([.restyle(profileID: "made-up-bold", instruction: "made-up words")], dropped: []))
    }

    @Test func anUnknownSwapStyleAsksWhichStyle() {
        let parsed = convert([
            EditWire(type: "lock", itemID: "sofa-1"),
            EditWire(type: "swap", itemID: "coffee-table-1", profileID: "made-up-loud"),
        ])
        #expect(parsed == .question("Which style? Made-up bold or Made-up calm?"))
    }

    /// Every optional string of the wire, with an edit that reads it: `LenientSchema` fills one
    /// a CLI's model left out with an empty string.
    private static let optionalFields:
        [(name: String, edit: EditWire, field: WritableKeyPath<EditWire, String?> & Sendable)] = [
            ("itemID", EditWire(type: "lock"), \.itemID),
            ("direction", EditWire(type: "move", itemID: "sofa-1"), \.direction),
            ("targetID", EditWire(type: "add", kind: "plant"), \.targetID),
            ("distance", EditWire(type: "move", itemID: "sofa-1", direction: "left"), \.distance),
            ("turn", EditWire(type: "rotate", itemID: "sofa-1"), \.turn),
            ("resize", EditWire(type: "resize", itemID: "sofa-1"), \.resize),
            ("width", EditWire(type: "resize", itemID: "sofa-1", resize: "size", depth: "a foot"), \.width),
            ("depth", EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "a foot"), \.depth),
            ("height", EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "a foot"), \.height),
            ("priceCeiling", EditWire(type: "swap", itemID: "sofa-1"), \.priceCeiling),
            ("kind", EditWire(type: "add"), \.kind),
            ("zoneID", EditWire(type: "add", kind: "plant"), \.zoneID),
            ("pieceID", EditWire(type: "add", kind: "plant"), \.pieceID),
            ("profileID", EditWire(type: "swap", itemID: "sofa-1"), \.profileID),
            ("purpose", EditWire(type: "changeZoneIntent", zoneID: "reading"), \.purpose),
            ("scope", EditWire(type: "tryAlternative"), \.scope),
            ("scopeID", EditWire(type: "tryAlternative", scope: "zone"), \.scopeID),
        ]

    @Test(arguments: optionalFields.indices)
    func aBlankFieldReadsAsOneLeftOut(index: Int) {
        let (name, edit, field) = Self.optionalFields[index]
        for blank in ["", " \n"] {
            var wire = edit
            wire[keyPath: field] = blank
            #expect(convert([wire], words: "a foot") == convert([edit], words: "a foot"), "\(name)")
            // The issue too, seen beside an edit that is read.
            let lock = EditWire(type: "lock", itemID: "sofa-1")
            #expect(
                convert([wire, lock], words: "a foot") == convert([edit, lock], words: "a foot"), "\(name)")
        }
    }

    /// A field added to the wire joins the table above.
    @Test func theBlankFieldTableHoldsEveryOptionalString() {
        let optional = Mirror(reflecting: EditWire(type: "lock")).children
            .filter { type(of: $0.value) == String?.self }.compactMap(\.label)
        #expect(Set(optional) == Set(Self.optionalFields.map(\.name)))
    }

    /// The answer of a model that fills every field it does not use with an empty string.
    @Test func anAnswerWithEveryUnusedFieldBlankIsRead() {
        func filled(_ edit: EditWire) -> EditWire {
            var edit = edit
            for (_, _, field) in Self.optionalFields where edit[keyPath: field] == nil { edit[keyPath: field] = "" }
            edit.sizeWords = edit.sizeWords ?? [""]
            edit.otherWords = edit.otherWords ?? [""]
            return edit
        }
        let edits = [
            EditWire(type: "swap", itemID: "sofa-1", sizeWords: ["smaller"]), EditWire(type: "add", kind: "plant"),
        ]
        let read = convert(edits.map(filled))
        #expect(read == convert(edits))
        guard case .edits(let two, let dropped) = read else {
            Issue.record("Expected edits, got \(read)")
            return
        }
        #expect(two.count == 2 && dropped.isEmpty)
    }

    @Test func swapKeepsTheOwnersWords() {
        let words = "Swap the made-up coffee table for something narrower in walnut"
        let parsed = convert(
            [
                EditWire(
                    type: "swap", itemID: "coffee-table-1", sizeWords: ["narrower"], otherWords: ["Walnut"],
                    profileID: "made-up-calm")
            ], words: words)
        #expect(
            parsed
                == .edits(
                    [
                        .swap(
                            itemID: "coffee-table-1",
                            constraint: SwapConstraint(
                                sizeWords: [.narrower], priceCeiling: nil, profileID: "made-up-calm",
                                otherWords: ["walnut"], words: words))
                    ], dropped: []))
    }

    @Test func addFillsNoSize() {
        let parsed = convert([
            EditWire(
                type: "add", targetID: "sofa-1", width: "three feet", depth: "a foot", height: "two feet",
                kind: "side-table")
        ])
        #expect(
            parsed
                == .edits(
                    [.add(AddRequest(kind: .sideTable, zoneID: nil, besideItemID: "sofa-1", pieceID: nil))],
                    dropped: []))
    }

    /// A length the owner never gave is the model's own: a move takes the default step, a size is asked for.
    @Test func aLengthTheOwnerNeverGaveIsDropped() {
        let move = EditWire(type: "move", itemID: "sofa-1", direction: "left", distance: "2 feet")
        #expect(
            convert([move], words: "Move the made-up sofa left")
                == .edits([.move(itemID: "sofa-1", direction: .left, distance: nil)], dropped: []))
        #expect(
            convert([move], words: "Move the made-up sofa left two feet")
                == .edits([.move(itemID: "sofa-1", direction: .left, distance: 2 * 0.3048)], dropped: []))
        let size = EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "8 feet")
        #expect(
            convert([size], words: "Make the made-up sofa wider") == .question("What size should sofa-1 be?"))
        #expect(
            convert([size], words: "Make the made-up sofa 8 feet wide")
                == .edits(
                    [.resize(itemID: "sofa-1", request: .size(width: 8 * 0.3048, depth: nil, height: nil))],
                    dropped: []))
    }

    private func moved(_ distance: Double?) -> ParsedRequest {
        .edits([.move(itemID: "sofa-1", direction: .left, distance: distance)], dropped: [])
    }

    private func left(_ distance: String?) -> EditWire {
        EditWire(type: "move", itemID: "sofa-1", direction: "left", distance: distance)
    }

    @Test(arguments: [
        ("another foot", "another foot", 12.0), ("another foot", "a foot", 12), ("another foot", "1 foot", 12),
        ("another 3 inches", "another 3 inches", 3), ("3 more inches", "3 more inches", 3),
        ("a couple of inches", "a couple of inches", 2), ("a couple more inches", "a couple more inches", 2),
    ])
    func aFollowUpsLengthIsRead(words: String, distance: String, inches: Double) throws {
        guard case .edits(let edits, _) = convert([left(distance)], words: words),
            case .move(_, _, let read?) = try #require(edits.first)
        else {
            Issue.record("\(words): \(convert([left(distance)], words: words))")
            return
        }
        #expect(abs(read - inches * Length.metersPerInch) < 1e-9)
    }

    /// Whatever number a model makes of a vague amount, the move takes the default step.
    @Test(arguments: ["a few more inches", "a bit more", "Move it a few inches left"])
    func aVagueAmountIsNoLength(words: String) {
        for distance in [nil, words, "3 inches", "a few inches"] where distance != "Move it a few inches left" {
            #expect(convert([left(distance)], words: words) == moved(nil), "\(distance ?? "none")")
        }
    }

    /// Another number in the request does not make the model's length the owner's.
    @Test(arguments: ["Move the two armchairs a few inches left", "Move the 2 chairs a bit"])
    func aVagueAmountBesideANumberIsNoLength(words: String) {
        #expect(convert([left("3 inches")], words: words) == moved(nil))
    }

    /// A length in the owner's words that no move took is asked about, so no note says none was given.
    @Test func aLengthTheModelLeftOutAsksHowFar() {
        #expect(convert([left(nil)], words: "Move the sofa 2 feet left") == .question("How far should sofa-1 move?"))
        #expect(convert([left(nil)], words: "Move the sofa 2ft left") == .question("How far should sofa-1 move?"))
        // The sofa's own size is not how far it goes.
        for distance in [nil, "6 feet"] {
            #expect(convert([left(distance)], words: "Move the 6-foot sofa left") == moved(nil))
        }
        #expect(convert([left("a bit")], words: "Move the 6-foot sofa left a bit") == moved(nil))
        #expect(
            convert([left("a bit")], words: "Move the sofa 2 feet left") == .question("How far should sofa-1 move?"))
    }

    @Test func theSameRepeatsTheLastMovesDistance() {
        let last = EditRequestHistory(lastMoveDistance: 0.6096)
        for distance in [nil, "the same", "2 feet", "a foot", "a bit"] {
            #expect(convert([left(distance)], words: "Do the same", history: last) == moved(0.6096))
        }
        #expect(convert([left("a foot")], words: "Do the same to the 6-foot sofa", history: last) == moved(0.6096))
        // Core's distance, or the owner's own length, never the model's.
        #expect(convert([left("a foot")], words: "Do the same but a foot", history: last) == moved(0.3048))
        #expect(convert([left("a bit")], words: "again, a bit", history: last) == moved(nil))
        #expect(convert([left("2 feet")], words: "Move it left", history: last) == moved(nil))
    }

    @Test func theSameWithNoDistanceToRepeatAsksHowFar() {
        for distance in [nil, "the same", "2 feet"] {
            #expect(convert([left(distance)], words: "Do the same") == .question("How far should sofa-1 move?"))
        }
    }

    /// An answer to a question is read with the request that was asked about.
    @Test func anAnswerKeepsTheRequestsLength() {
        let asked = EditRequestHistory(askedWords: ["Move the made-up chair 2 feet left"])
        #expect(convert([left("2 feet")], words: "sofa-1", history: asked) == moved(0.6096))
        #expect(convert([left(nil)], words: "sofa-1", history: asked) == .question("How far should sofa-1 move?"))
        let same = EditRequestHistory(askedWords: ["Do the same with the chair"], lastMoveDistance: 0.3048)
        #expect(convert([left("2 feet")], words: "sofa-1", history: same) == moved(0.3048))
        #expect(convert([left("a bit")], words: "just a bit", history: asked) == moved(nil))
        #expect(convert([left("2ft")], words: "2ft", history: same) == moved(0.6096))
    }

    /// A new request leaves a question unanswered and takes nothing from what was asked.
    @Test func aNewRequestIsNoAnswer() {
        let same = EditRequestHistory(askedWords: ["Do the same with the chair"], lastMoveDistance: 0.6096)
        #expect(convert([left(nil)], words: "Move the lamp left", history: same) == moved(nil))
        let asked = EditRequestHistory(askedWords: ["Move the made-up chair 2 feet left"])
        #expect(convert([left(nil)], words: "Move the lamp left", history: asked) == moved(nil))
        // It may still be the answer in full, so a length from the request asked about is not dropped in silence.
        #expect(
            convert([left("2 feet")], words: "Move the left one", history: asked)
                == .question("How far should sofa-1 move?"))
    }

    @Test func aSizeAnswersAQuestionAboutAChange() {
        let asked = EditRequestHistory(askedWords: ["Make the made-up dresser a foot wider"])
        let set = EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "8 feet")
        #expect(
            convert([set], words: "8 feet", history: asked)
                == .edits(
                    [.resize(itemID: "sofa-1", request: .size(width: 8 * 0.3048, depth: nil, height: nil))],
                    dropped: []))
    }

    private func resized(_ request: ResizeRequest) -> ParsedRequest {
        .edits([.resize(itemID: "sofa-1", request: request)], dropped: [])
    }

    /// Whatever the model answers, the stated length changes the named side.
    @Test func aStatedLengthChangesOneSide() throws {
        let wires = [
            EditWire(type: "resize", itemID: "sofa-1", resize: "smaller"),
            EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "6 inches"),
            EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "6 inches narrower"),
            EditWire(type: "resize", itemID: "sofa-1", resize: "size"),
        ]
        for wire in wires {
            let read = convert([wire], words: "Make the made-up sofa 6 inches narrower")
            guard case .edits(let edits, _) = read,
                case .resize(_, .by(let width?, nil, nil))? = edits.first
            else {
                Issue.record("\(wire.resize ?? "") \(wire.width ?? ""): \(read)")
                continue
            }
            #expect(abs(width + 0.1524) < 1e-9)
        }
        let asked = EditRequestHistory(askedWords: ["Make the made-up dresser a foot wider"])
        #expect(
            convert([wires[1]], words: "sofa-1", history: asked)
                == resized(.by(width: 0.3048, depth: nil, height: nil)))
    }

    /// `sofa-1` is 2.2 m wide and 0.85 m high.
    @Test func aBigOrUnclearChangeAsksForTheSize() {
        let larger = EditWire(type: "resize", itemID: "sofa-1", resize: "larger")
        #expect(
            convert([larger], words: "Make the made-up sofa 2 feet wider")
                == .question(
                    "What size should sofa-1 be? It is 7′ 2½″ wide now, and 2′ 0″ is more than I change by a length alone."
                ))
        for words in ["another foot", "Make the made-up sofa 6 inches longer", "6 inches bigger", "larger, 8 feet"] {
            #expect(
                convert([larger], words: words)
                    == .question("What size should sofa-1 be? I could not tell how that length changes it."),
                "\(words)")
        }
        // One of two resizes: which the length is for is not known.
        let two = [larger, EditWire(type: "resize", itemID: "rug-1", resize: "smaller")]
        #expect(
            convert(two, words: "Make the sofa 6 inches wider and the rug smaller")
                == .question("What size should sofa-1 be? I could not tell how that length changes it."))
    }

    /// A length Core cannot place, copied by the model as the size, never becomes one: a sofa 6 inches wide.
    @Test(arguments: [
        "Make the sofa 6 inches slimmer", "Make the sofa narrower, about 6 inches",
        "Make the sofa's width 6 inches less", "Trim the sofa's width 6 inches", "Make the sofa 6 to 8 inches narrower",
        "Make the sofa 6 inches wider on each side", "Make the sofa wider and deeper by 6 inches",
    ])
    func aChangeIsNeverTakenAsTheSize(words: String) {
        for wire in [
            EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "6 inches"),
            EditWire(type: "resize", itemID: "sofa-1", resize: "smaller"),
        ] {
            guard case .question(let question) = convert([wire], words: words) else {
                Issue.record("\(words): \(convert([wire], words: words))")
                continue
            }
            #expect(question.hasPrefix("What size should sofa-1 be?"))
        }
    }

    /// An answer that states no length says nothing of what the length asked about is.
    @Test(arguments: [
        ("Make the armchair narrower, about 6 inches", "sofa-1"), ("Add 6 inches to the armchair", "sofa-1"),
        ("Make the sofa narrower, 6 inches", "narrower"),
    ])
    func aChangeIsNotTheSizeThroughAnAnswer(asked: String, answer: String) {
        let wire = EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "6 inches")
        let read = convert([wire], words: answer, history: EditRequestHistory(askedWords: [asked]))
        guard case .question = read else {
            Issue.record("\(asked): \(read)")
            return
        }
    }

    /// With no move, swap or add to take it, a stated length is always asked about.
    @Test(arguments: [
        "Add 6 inches to the sofa", "Add another 6 inches to the sofa", "Bring the sofa in 6 inches",
        "Make it a 7-foot sofa",
    ])
    func aSteppedResizeNeverPassesOverALength(words: String) {
        for step in ["smaller", "larger"] {
            #expect(
                convert([EditWire(type: "resize", itemID: "sofa-1", resize: step)], words: words)
                    == .question("What size should sofa-1 be? I could not tell how that length changes it."))
        }
    }

    @Test func aHyphenatedSizeIsRead() {
        let wire = EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "7-foot")
        #expect(
            convert([wire], words: "Make it a 7-foot sofa")
                == resized(.size(width: 2.1336, depth: nil, height: nil)))
    }

    @Test func aScaledRugTakesNoOtherItemsChange() {
        let two = ["sofa-1", "rug-1"].map { EditWire(type: "resize", itemID: $0, resize: "smaller") }
        for words in [
            "6 inches narrower and scale the rug down", "6 inches narrower and size up the rug",
            "6 inches narrower and make the rug the same width", "6 inches narrower and make the rug the same size",
        ] {
            guard case .question = convert(two, words: "Make the sofa " + words) else {
                Issue.record("\(words)")
                continue
            }
        }
    }

    /// A size said as one is taken, however small.
    @Test func aStatedSizeIsTakenHoweverSmall() {
        let wire = EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "2 feet")
        let size = resized(.size(width: 0.6096, depth: nil, height: nil))
        for words in ["Make the sofa 2 feet wide", "Make the sofa narrower, 2 feet wide", "Cut the width to 2 feet"] {
            #expect(convert([wire], words: words) == size, "\(words)")
        }
        let asked = EditRequestHistory(askedWords: ["Make the sofa 6 inches slimmer"])
        #expect(convert([wire], words: "2 feet", history: asked) == size)
    }

    @Test func anotherItemsSizeVerbIsNotThisChange() {
        let two = [
            EditWire(type: "resize", itemID: "sofa-1", resize: "smaller"),
            EditWire(type: "resize", itemID: "rug-1", resize: "smaller"),
        ]
        #expect(
            convert(two, words: "Make the sofa 6 inches narrower and shrink the rug")
                == .question("What size should sofa-1 be? I could not tell how that length changes it."))
    }

    /// "Do the same" after a resize repeats it, whatever the model wrote; with none to repeat, the size is asked.
    @Test func doTheSameRepeatsTheLastResize() {
        let smaller = EditWire(type: "resize", itemID: "sofa-1", resize: "smaller")
        let words = "Do the same to the sofa"
        for last in [
            ResizeRequest.by(width: -0.1524, depth: nil, height: nil), .size(width: 2, depth: nil, height: nil),
            .larger,
        ] {
            #expect(
                convert([smaller], words: words, history: EditRequestHistory(lastResize: last)) == resized(last))
        }
        #expect(convert([smaller], words: words) == .question("What size should sofa-1 be?"))
        let size = EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: "7 feet")
        let wide = ResizeRequest.size(width: 2.1336, depth: nil, height: nil)
        #expect(convert([size], words: words, history: EditRequestHistory(lastResize: wide)) == resized(wide))
        #expect(convert([smaller], words: "Make the sofa smaller again") == resized(.smaller))
    }

    /// The resize's length is not the move's, which takes the default step.
    @Test func aResizesLengthIsNotTheMoves() {
        let edits = [
            EditWire(type: "resize", itemID: "sofa-1", resize: "larger"),
            EditWire(type: "move", itemID: "sofa-1", direction: "left"),
        ]
        let words = "Make the sofa 6 inches wider and move it left"
        for distance in [nil, "6 inches"] {
            var wires = edits
            wires[1].distance = distance
            guard case .edits(let read, _) = convert(wires, words: words) else {
                Issue.record("\(convert(wires, words: words))")
                continue
            }
            #expect(read.last == .move(itemID: "sofa-1", direction: .left, distance: nil))
        }
        wiresKeepTheirOwn(edits)
    }

    private func wiresKeepTheirOwn(_ edits: [EditWire]) {
        var wires = edits
        wires[1].distance = "2 feet"
        guard case .edits(let read, _) = convert(wires, words: "Make the sofa 6 inches wider and move it 2 feet left")
        else {
            Issue.record("Expected both edits")
            return
        }
        #expect(read.last == .move(itemID: "sofa-1", direction: .left, distance: 0.6096))
    }

    /// Art hung lower is moved, not made shorter.
    @Test func lowerOnAWallIsNotTheHeight() throws {
        var hung = layout
        let index = try #require(hung.items.firstIndex { $0.id == "sofa-1" })
        hung.items[index].mount = .wall
        let wire = EditWire(type: "resize", itemID: "sofa-1", resize: "smaller")
        var ceiling = layout
        ceiling.items[index].kind = .ceilingLight
        ceiling.items[index].mount = .surface
        #expect(
            convert([wire], words: "Lower the ceiling light by 2 inches", in: ceiling)
                == .question("What size should sofa-1 be? I could not tell how that length changes it."))
        #expect(
            convert([wire], words: "Put the made-up art 2 inches lower", in: hung)
                == .question("What size should sofa-1 be? I could not tell how that length changes it."))
    }

    /// One clause may size several items; and a size beside a smaller one is not mistaken for its length.
    @Test func severalResizesShareOneChange() {
        let two = ["sofa-1", "rug-1"].map { EditWire(type: "resize", itemID: $0, resize: "larger") }
        let wider = ResizeRequest.by(width: 0.0508, depth: nil, height: nil)
        #expect(
            convert(two, words: "Make the sofa and the rug 2 inches wider")
                == .edits(["sofa-1", "rug-1"].map { .resize(itemID: $0, request: wider) }, dropped: []))
        let mixed = [
            EditWire(type: "resize", itemID: "rug-1", resize: "size", width: "8 feet"),
            EditWire(type: "resize", itemID: "sofa-1", resize: "smaller"),
        ]
        #expect(
            convert(mixed, words: "Make the rug 8 feet wide and the sofa smaller")
                == .edits(
                    [
                        .resize(itemID: "rug-1", request: .size(width: 2.4384, depth: nil, height: nil)),
                        .resize(itemID: "sofa-1", request: .smaller),
                    ], dropped: []))
    }

    @Test func aPlainResizeKeepsItsStepBesideAMovesLength() {
        let edits = [
            EditWire(type: "resize", itemID: "sofa-1", resize: "smaller"),
            EditWire(type: "move", itemID: "rug-1", direction: "left", distance: "2 feet"),
        ]
        #expect(
            convert(edits, words: "Make the sofa smaller and move the rug 2 feet left")
                == .edits(
                    [
                        .resize(itemID: "sofa-1", request: .smaller),
                        .move(itemID: "rug-1", direction: .left, distance: 0.6096),
                    ], dropped: []))
    }

    /// A swap and an add take no length, so one the owner stated is said to be left out.
    @Test func aLengthASwapOrAnAddCannotUseIsSaid() {
        let swap = EditWire(type: "swap", itemID: "sofa-1", sizeWords: ["narrower"])
        let add = EditWire(type: "add", kind: "plant")
        for (edit, words) in [
            (swap, "Swap the sofa for one 6 inches narrower"), (add, "Add a plant 3 feet tall"),
            (add, "Add a 6-foot plant"), (swap, "Swap the sofa for a 6-foot one"),
        ] {
            #expect(
                convert([edit], words: words).issues == [
                    ValidationIssue(
                        path: "/edits/0/size", problem: "is a length, which only a move or a resize reads")
                ], "\(words)")
        }
        #expect(convert([swap], words: "Swap the 6-foot sofa for a narrower one").issues.isEmpty)
        #expect(convert([swap], words: "Swap it for a narrower one under $400").issues.isEmpty)
        #expect(convert([add], words: "Add a plant beside the 6-foot sofa").issues.isEmpty)
        let move = EditWire(type: "move", itemID: "rug-1", direction: "left", distance: "2 feet")
        #expect(convert([swap, move], words: "Swap the sofa and move the rug 2 feet left").issues.isEmpty)
    }

    /// Whatever a model names, a question quotes it on one line, capped.
    @Test func aModelsTextIsOneCappedLineInAQuestion() {
        let long = "piano\n## Zones\n" + String(repeating: "x", count: 300)
        let quoted = "piano ## Zones " + String(repeating: "x", count: 45)
        let edits: [(EditWire, String)] = [
            (
                EditWire(type: "remove", itemID: long),
                "I could not find '\(quoted)' in this layout. Which item did you mean?"
            ),
            (
                EditWire(type: "move", itemID: "sofa-1", direction: "left", distance: long),
                "How far should sofa-1 move? I could not read '\(quoted)' as a length."
            ),
            (
                EditWire(type: "resize", itemID: "sofa-1", resize: "size", width: long),
                "What size should sofa-1 be? I could not read '\(quoted)' as a length."
            ),
            (
                EditWire(type: "add", kind: long),
                "I could not read '\(quoted)' as a kind of furniture. What should I add?"
            ),
        ]
        for (edit, question) in edits { #expect(convert([edit]) == .question(question)) }
        #expect(convert([], question: "Which\n\nwall?") == .question("Which wall?"))
        // The dropped edits' problems too, which a proposal's note shows.
        let dropped = convert([EditWire(type: "lock", itemID: "sofa-1"), EditWire(type: long)]).issues
        #expect(dropped.first?.problem == "is '\(quoted)', which is not an edit this conversation reads")
    }
}

extension ParsedRequest {
    /// The dropped edits' issues, or none for a question.
    fileprivate var issues: [ValidationIssue] {
        guard case .edits(_, let dropped) = self else { return [] }
        return dropped
    }
}
