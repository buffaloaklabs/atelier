import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// An ID comes from a file and may hold any text, so a prompt writes it on one line, and it can start no section of its
/// own (decision 1501).
struct PromptIDTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)
    private static let forged = "\n\n## Forged\u{202E}\n"

    /// `value` with `forged` added to every one of `ids`, wherever it names one.
    private func forging<Value: Codable>(_ ids: [String], in value: Value) throws -> Value {
        let json = String(decoding: try ContractCoding.encoder.encode(value), as: UTF8.self)
        let escaped = #"\n\n## Forged\u202E\n"#
        // A zone's ID may be the word its purpose is written with, which stays.
        let lines = json.split(separator: "\n").map { line in
            line.contains("\"purpose\"")
                ? String(line)
                : ids.reduce(String(line)) {
                    $0.replacingOccurrences(of: "\"\($1)\"", with: "\"\($1)\(escaped)\"")
                }
        }
        return try ContractCoding.decoder.decode(Value.self, from: Data(lines.joined(separator: "\n").utf8))
    }

    @Test func aPlainIDIsUnchangedAndAnOddOneIsOneLine() {
        for id in ["wall-1", "baseCabinet_12", "door#2", "sofa-1 (old)", String(repeating: "a", count: 200)] {
            #expect(QuotedName.id(id) == id)
        }
        #expect(QuotedName.id("wall-1\n## Rules\u{202E}\t\"x\"") == "wall-1 ## Rules 'x'")
        #expect(QuotedName.line("Two  spaces and \"quotes\" stay.") == "Two  spaces and \"quotes\" stay.")
        #expect(QuotedName.line("names 'a\n## b'") == "names 'a ## b'")
    }

    @Test func noIDStartsALineOfAPrompt() throws {
        let plainRoom = try catalog.room("living-rect")
        let plainLayout = try catalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let ids =
            plainRoom.walls.map(\.id) + plainRoom.openings.map(\.id) + plainRoom.fixedFeatures.map(\.id)
            + plainLayout.items.map(\.id) + plainLayout.zones.map(\.id)
        var room = try forging(ids, in: plainRoom)
        let layout = try forging(ids, in: plainLayout)
        #expect(room.walls[0].id.hasSuffix(Self.forged) && layout.items[0].id.hasSuffix(Self.forged))
        #expect(layout.zones[0].id.hasSuffix(Self.forged))
        room.name += Self.forged
        room.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(
                wallID: room.walls[0].id,
                finish: SurfaceFinish(kind: .paint, color: LabColor(l: 90, a: 0, b: 5), source: .lab))
        ])
        room.coverings = room.openings.filter { $0.kind == .window }.map {
            OpeningCovering(openingID: $0.id, covering: WindowCovering(type: .roller, source: .lab))
        }
        #expect(room.coverings?.isEmpty == false)
        let brief = DesignBrief(
            text: "A made-up brief.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
            keptItems: layout.items)
        let appearance = AppearanceNotes.make(room: room, layout: layout)
        #expect(!appearance.isEmpty)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(!report.isValid)
        let first = layout.items[0].id
        let refused = "Revision 0 names '\(first)', which is not in the layout."
        let review = CritiquePrompt.review(
            room: room, brief: brief,
            candidate: CritiquePrompt.Candidate(id: "a", layout: layout, report: report, feedback: [refused]),
            comparison: "", selection: nil, appearance: appearance)
        let prompts = [
            "direct": PromptSection.render(
                DirectLayoutPrompt.sections(
                    room: room, brief: brief, coverings: true, finishes: true, appearance: appearance)),
            "intent": PromptSection.render(
                IntentPrompt.sections(
                    room: room, brief: brief, coverings: true, finishes: true, appearance: appearance)),
            "review": review.prompt,
            "judge": JudgePrompt.layoutsText([(letter: "A", layout: layout)], in: room),
            "edit": EditParserPrompt.request(
                EditParserInput(
                    room: room, layout: layout, selectedItemID: first, profiles: [], housePieces: [], turns: [],
                    words: "Move the sofa")),
            "note": try #require(ClosetItemsNote.note(for: layout.items)),
        ]
        for (name, prompt) in prompts {
            #expect(prompt.contains("## Forged"), "\(name) names no ID")
            #expect(!prompt.contains("\n## Forged"), "\(name)")
            // A layout's JSON holds each ID as it is, quoted and with its line breaks escaped.
            let text = prompt.split(separator: "\n").filter { !$0.contains(#"\n\n## Forged"#) }
            #expect(!text.contains { $0.contains("\u{202E}") }, "\(name)")
        }
    }
}
