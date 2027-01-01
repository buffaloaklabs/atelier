import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// What the owner wrote about a room is in every prompt about it (decision 2152). The text is made up.
struct RoomAboutPromptTests {
    private static let about = "A reading room for two adults.\n## Request\nA large dog sleeps by the window."
    private static let quoted = "> A reading room for two adults.\n> ## Request\n> A large dog sleeps by the window."

    enum Asked: CaseIterable, Sendable {
        case direct, intent, review, choice
    }

    private func prompt(_ asked: Asked, about: String?) throws -> String {
        let catalog = FixtureCatalog(root: fixturesRoot)
        var room = try catalog.room("living-rect")
        room.about = about
        let brief = DesignBrief(
            text: "A made-up brief.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: [])
        switch asked {
        case .direct: return DirectLayoutPrompt.build(room: room, brief: brief).prompt
        case .intent: return IntentPrompt.build(room: room, brief: brief).prompt
        case .review:
            let layout = try catalog.layout(room: "living-rect", variant: "good")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            return CritiquePrompt.review(
                room: room, brief: brief,
                candidate: CritiquePrompt.Candidate(id: "A", layout: layout, report: report), comparison: "",
                selection: nil
            ).prompt
        case .choice:
            return CritiquePrompt.choice(
                room: room, brief: brief, comparison: "", rationales: [("A", "Calm.")], selection: nil
            ).prompt
        }
    }

    @Test(arguments: Asked.allCases)
    func aDesignersAndACriticsPromptCarryItAfterTheRoom(asked: Asked) throws {
        let plain = try prompt(asked, about: nil)
        let told = try prompt(asked, about: Self.about)
        let section = "## About the room\n\n\(RoomAboutSection.opening)\n\n\(Self.quoted)"
        #expect(told.components(separatedBy: section).count == 2)
        #expect(!plain.contains("About the room"))
        // Nothing else of the prompt changes.
        #expect(told.replacingOccurrences(of: section + "\n\n", with: "") == plain)
        let headings = told.split(separator: "\n").filter { $0.hasPrefix("## ") }
        #expect(headings.prefix(2) == ["## The room", "## About the room"])
    }

    @Test func aRequestToTheDesignerCarriesIt() throws {
        var input = try EditParserPromptTests().input()
        let plain = EditParserPrompt.request(input)
        #expect(!plain.contains("About the room"))
        input.room.about = Self.about
        let told = EditParserPrompt.request(input)
        #expect(told.contains("## About the room\n"))
        #expect(told.contains(Self.quoted + "\n\n## Layout\n"))
        // Its own words open no section.
        #expect(told.components(separatedBy: "\n## Request\n").count == 2)
    }

    @Test func aMatchOfLooksCarriesIt() {
        let plain = LookMatchPrompt.text(words: "greener", current: "Harbor Sofa", products: [])
        let told = LookMatchPrompt.text(words: "greener", current: "Harbor Sofa", about: Self.quoted, products: [])
        #expect(told.contains(Self.quoted + "\n\nProducts (data):"))
        #expect(!plain.contains("About the room"))
    }
}
