import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// The edit parser's small eval (decision 1216): its made-up cases and the match rule. No model is called.
struct EditRequestCaseTests {
    private static let file = repositoryRoot.appending(path: "Evals/edit-requests/cases.json")

    private static func cases() throws -> [EditRequestCase] {
        try EditRequestCase.load(
            from: file, fixtures: fixtures,
            profiles: try Playbook.load(from: repositoryRoot.appending(path: "Playbook")).profiles)
    }

    private static func edit(_ item: EditRequestCase) -> RequestedEdit? {
        guard case .edits(let edits, _) = item.expected else { return nil }
        return edits.first
    }

    /// Loading checks each room and layout, and every ID a case names; a case that names one its layout lacks throws.
    @Test func everyCaseLoadsAndNamesItsFixtureItems() throws {
        var cases = try Self.cases()
        for item in cases {
            #expect(!item.words.isEmpty && item.words.count <= EditParserPrompt.maximumTextLength)
        }
        cases[0].expected = .edits([.remove(itemID: "made-up-9")], dropped: [])
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let broken = directory.appending(path: "cases.json")
        try ContractCoding.encoder.encode(cases).write(to: broken)
        let error = #expect(throws: EvalSuiteError.self) {
            try EditRequestCase.load(
                from: broken, fixtures: fixtures,
                profiles: try Playbook.load(from: repositoryRoot.appending(path: "Playbook")).profiles)
        }
        #expect(error?.description.contains("made-up-9") == true)
    }

    /// Two requests of each type and one each of lock and unlock; a move and a remove can only be answered with a
    /// question, about an ambiguous kind and an unknown item.
    @Test func thereAreTwentyCases() throws {
        let cases = try Self.cases()
        #expect(cases.count == 20)
        #expect(Set(cases.map(\.words)).count == 20)
        var types: [String: Int] = [:]
        for item in cases {
            let type =
                switch Self.edit(item) {
                case .move: "move"
                case .rotate: "rotate"
                case .resize: "resize"
                case .remove: "remove"
                case .lock: "lock"
                case .unlock: "unlock"
                case .swap: "swap"
                case .add: "add"
                case .restyle: "restyle"
                case .changeZoneIntent: "changeZoneIntent"
                case .tryAlternative: "tryAlternative"
                case nil: "question"
                }
            types[type, default: 0] += 1
        }
        #expect(
            types == [
                "move": 1, "remove": 1, "question": 2, "rotate": 2, "resize": 2, "lock": 1, "unlock": 1, "swap": 2,
                "add": 2, "restyle": 2, "changeZoneIntent": 2, "tryAlternative": 2,
            ])
    }

    /// The bake-off's trap, where three models chose `tryAlternative`.
    @Test func theSwapTrapExpectsASwap() throws {
        let trap = try #require(try Self.cases().first { $0.words == "swap this for something smaller" })
        #expect(trap.selected == "sofa-1")
        guard case .swap(let itemID, let constraint) = Self.edit(trap) else {
            Issue.record("Expected a swap, got \(trap.expected)")
            return
        }
        #expect(itemID == "sofa-1")
        #expect(constraint.sizeWords == [.smaller])
        #expect(!trap.passes(.edits([.tryAlternative(scope: .item(id: "sofa-1"))], dropped: [])))
    }

    /// No fixture holds a locked item, and asking back about unlocking one that is not locked would be reasonable.
    @Test func anUnlockIsAskedOfALockedItem() throws {
        for item in try Self.cases() {
            let shown = try item.input(fixtures: fixtures, profiles: []).layout.items.filter(\.locked).map(\.id)
            if case .unlock(let itemID) = Self.edit(item) {
                #expect(shown == [itemID])
            } else {
                #expect(shown.isEmpty, "\(item.words)")
            }
        }
    }

    private static func item(_ expected: RequestedEdit) -> EditRequestCase {
        EditRequestCase(
            room: "living-rect", layout: "good", selected: nil, words: "Made up",
            expected: .edits([expected], dropped: []))
    }

    private static func swap(_ itemID: String, _ sizeWords: [SwapConstraint.SizeWord], profileID: String? = nil)
        -> RequestedEdit
    {
        .swap(
            itemID: itemID,
            constraint: SwapConstraint(
                sizeWords: sizeWords, priceCeiling: nil, profileID: profileID, otherWords: [], words: "Made up"))
    }

    @Test(arguments: [
        (RequestedEdit.move(itemID: "a", direction: .left, distance: 0.1524), 0.16, true),
        (.move(itemID: "a", direction: .left, distance: 0.15), 0.16, true),
        (.move(itemID: "a", direction: .left, distance: 0.1524), 0.17, false),
        (.move(itemID: "a", direction: .left, distance: nil), 0.16, false),
        (.move(itemID: "b", direction: .left, distance: 0.16), 0.16, false),
        (.move(itemID: "a", direction: .right, distance: 0.16), 0.16, false),
    ])
    func aMoveMatchesItsItemDirectionAndLength(expected: RequestedEdit, distance: Double, passes: Bool) {
        let read = RequestedEdit.move(itemID: "a", direction: .left, distance: distance)
        #expect(Self.item(expected).passes(.edits([read], dropped: [])) == passes)
    }

    @Test func theMatchRuleReadsTypesNamesAndKinds() {
        func passes(_ expected: RequestedEdit, _ read: RequestedEdit...) -> Bool {
            Self.item(expected).passes(.edits(read, dropped: []))
        }
        let wide = RequestedEdit.resize(itemID: "a", request: .size(width: 1.2192, depth: nil, height: nil))
        #expect(passes(wide, .resize(itemID: "a", request: .size(width: 1.22, depth: nil, height: nil))))
        #expect(!passes(wide, .resize(itemID: "a", request: .size(width: nil, depth: 1.22, height: nil))))
        #expect(!passes(wide, .resize(itemID: "a", request: .larger)))
        #expect(!passes(.rotate(itemID: "a", target: .quarterLeft), .rotate(itemID: "a", target: .quarterRight)))
        #expect(!passes(.lock(itemID: "a"), .unlock(itemID: "a")))
        // A swap's words are not compared; its item and its style are.
        #expect(passes(Self.swap("a", [.smaller]), Self.swap("a", [])))
        #expect(!passes(Self.swap("a", [.smaller]), Self.swap("b", [.smaller])))
        #expect(!passes(Self.swap("a", []), Self.swap("a", [], profileID: "japandi")))
        #expect(!passes(.lock(itemID: "a"), .lock(itemID: "a"), .remove(itemID: "b")))
    }

    @Test func anyQuestionPassesWhereOneIsExpectedAndNoneElsewhere() {
        var item = Self.item(.lock(itemID: "a"))
        #expect(!item.passes(.question("Which one?")))
        let dropped = ValidationIssue(path: "/edits/1/itemID", problem: "is made up")
        #expect(!item.passes(.edits([.lock(itemID: "a")], dropped: [dropped])))
        item.expected = .question("Which made-up lamp?")
        #expect(item.passes(.question("Something else?")))
        #expect(!item.passes(.edits([.lock(itemID: "a")], dropped: [])))
    }

    /// A swap's ceiling is compared as Core reads it, so an answer Core could not price does not pass.
    @Test func aSwapsCeilingIsCompared() {
        func swap(_ price: String?) -> RequestedEdit {
            .swap(
                itemID: "a",
                constraint: SwapConstraint(
                    sizeWords: [], priceCeiling: price, profileID: nil, otherWords: [], words: "made-up"))
        }
        func passes(_ wanted: String?, _ read: String?) -> Bool {
            Self.item(swap(wanted)).passes(.edits([swap(read)], dropped: []))
        }
        #expect(passes("$400", "under $400"))
        #expect(passes("$400", "400 dollars or less"))
        #expect(passes(nil, nil) && passes(nil, " "))
        #expect(!passes("$400", "$500"))
        #expect(!passes("$400", nil))
        #expect(!passes("$400", "cheap"))
        #expect(!passes(nil, "$400"))
    }
}
