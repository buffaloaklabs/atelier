import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// `JudgePrompt`: the blind judge's input names no profile in its layouts, and shows them in a seeded order.
struct JudgePromptTests {
    private let fixtures = FixtureCatalog(root: fixturesRoot)

    /// `living-rect/good` dressed with every way a planner could name its profile: item IDs, names and rationales, a
    /// zone ID, a focal point on a renamed item, the layout's name, rationale and style, and its provenance.
    private func dressed() throws -> Layout {
        var layout = try fixtures.layout(room: "living-rect", variant: "good")
        layout.name = "Boho evening"
        layout.rationale = "A Japandi calm, with nothing extra."
        layout.style = StyleDirection(
            name: "Mid-century warmth",
            palette: Palette(
                dominant: NamedColor(name: "Japandi oat", hex: "#E8DCC8"),
                secondary: NamedColor(name: "teak", hex: "#8B5A2B"), accent: NamedColor(name: "rust", hex: "#B7410E")),
            materials: ["teak"], lightingLayers: LightingLayers(ambient: "ceiling", task: "lamps", accent: "candles"))
        layout.provenance = LayoutProvenance(
            path: .direct, model: "claude-code:claude-fable-5-2", createdAt: Date(), profileID: "japandi")
        let renames = ["rug-1": "boho-rug-2", "sofa-1": "japandi-sofa", "tv-1": "mid-century-tv"]
        for index in layout.items.indices {
            let old = layout.items[index].id
            layout.items[index].id = renames[old] ?? old
            layout.items[index].name = "Classical Symmetry \(layout.items[index].kind.rawValue)"
            layout.items[index].rationale = "Eclectic bohemian layering."
            if layout.items[index].zoneID == "media" { layout.items[index].zoneID = "japandi-media" }
        }
        for index in layout.zones.indices where layout.zones[index].id == "media" {
            layout.zones[index].id = "japandi-media"
            layout.zones[index].focalPoint = .item(id: "mid-century-tv")
        }
        return layout
    }

    private func labels() throws -> [JudgePrompt.Label] {
        let playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
        // The first four profiles and none: five labels, as the judge of decision 245 saw.
        let first = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern"]
        return playbook.profiles.filter { first.contains($0.id) }.map { JudgePrompt.Label(profile: $0, noneID: "none") }
            + [JudgePrompt.Label(profile: nil, noneID: "none")]
    }

    @Test func judgeInputCarriesNoProfileName() throws {
        let room = try fixtures.room("living-rect")
        let labels = try labels()
        #expect(labels.count == 5)
        let letters = JudgePrompt.letters(5)
        let shown = letters.map { (letter: $0, layout: JudgePrompt.canonical(try! dressed(), letter: $0)) }
        let brief = DesignBrief(
            text: "A living room for movie nights.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
            keptItems: [])
        let (instructions, prompt) = JudgePrompt.prompt(room: room, brief: brief, layouts: shown, labels: labels)

        let playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
        let names =
            playbook.profiles.flatMap { [$0.id, $0.title] } + [
                "boho", "japandi", "mid-century", "classical", "bohemian",
            ]
        let heading = "## The design directions"
        let split = try #require(prompt.range(of: heading))
        let layoutPart = String(prompt[..<split.lowerBound])
        let labelPart = String(prompt[split.lowerBound...])
        for name in names {
            #expect(!layoutPart.lowercased().contains(name.lowercased()), "the layouts name \(name)")
            #expect(!instructions.lowercased().contains(name.lowercased()), "the instructions name \(name)")
        }
        for profile in playbook.profiles where labels.contains(where: { $0.id == profile.id }) {
            #expect(labelPart.contains("`\(profile.id)`") && labelPart.contains(profile.title))
        }
        #expect(labelPart.contains(JudgePrompt.noProfileText))

        // The canonical layout itself, which the plan is drawn from, names nothing either.
        let canonical = JudgePrompt.canonical(try dressed(), letter: "C")
        let encoded = String(decoding: try ContractCoding.encoder.encode(canonical), as: UTF8.self).lowercased()
        for name in names { #expect(!encoded.contains(name.lowercased()), "the canonical layout names \(name)") }
        #expect(canonical.name == "Layout C" && canonical.rationale == nil && canonical.style == nil)
        #expect(canonical.provenance.profileID == nil && canonical.provenance.model == nil)
        #expect(canonical.items.allSatisfy { $0.rationale == nil && $0.name == $0.id })
        // Every item is `<kind>-<n>` and every zone `zone-<n>`, with the zones' references renamed to match.
        #expect(canonical.items.map(\.id).contains("rug-1") && canonical.items.map(\.id).contains("armchair-2"))
        #expect(canonical.items.allSatisfy { $0.id.hasPrefix("\($0.kind.rawValue)-") })
        #expect(Set(canonical.zones.map(\.id)) == ["zone-1", "zone-2"])
        let media = try #require(canonical.zones.first { $0.purpose == .media })
        #expect(media.focalPoint == .item(id: "tv-1"))
        #expect(canonical.items.compactMap(\.zoneID).allSatisfy { $0.hasPrefix("zone-") })
        // It is still a valid layout in its room, the same pieces where they stood.
        _ = try canonical.validated(in: room)
        #expect(canonical.items.count == (try dressed()).items.count)
        // The same layout under different IDs gives the same canonical layout.
        let plain = try fixtures.layout(room: "living-rect", variant: "good")
        #expect(
            JudgePrompt.canonical(plain, letter: "C").items.map(\.id) == canonical.items.map(\.id))
    }

    @Test func judgeOrderIsSeededAndNotProfileOrder() {
        let identity = Array(0..<5)
        let orders = (0..<16).map { JudgePrompt.order(count: 5, seed: 7, caseIndex: $0) }
        // Each is a permutation of the five labels.
        #expect(orders.allSatisfy { $0.sorted() == identity })
        // In most cases the order differs from the labels' order.
        #expect(orders.filter { $0 != identity }.count >= 12)
        // Cases differ from each other.
        #expect(Set(orders).count >= 8)
        // The same seed gives the same orders; another seed others.
        #expect((0..<16).map { JudgePrompt.order(count: 5, seed: 7, caseIndex: $0) } == orders)
        #expect((0..<16).map { JudgePrompt.order(count: 5, seed: 8, caseIndex: $0) } != orders)
    }

    @Test func aJudgeAnswerMustBeAPermutation() {
        let letters = ["A", "B", "C"]
        let labels = ["japandi", "mid-century-modern", "none"]
        func answer(_ pairs: [(String, String)]) -> JudgeAnswer {
            JudgeAnswer(assignments: pairs.map { JudgeAssignment(layout: $0.0, profile: $0.1) }, rationale: "")
        }
        #expect(
            answer([("A", "none"), ("b", " japandi"), ("C", "mid-century-modern")]).problem(
                letters: letters, labels: labels) == nil)
        // A label twice, a letter twice, a letter or label unknown, or one assignment short.
        #expect(
            answer([("A", "none"), ("B", "none"), ("C", "japandi")]).problem(letters: letters, labels: labels) != nil)
        #expect(
            answer([("A", "none"), ("A", "japandi"), ("C", "mid-century-modern")]).problem(
                letters: letters, labels: labels) != nil)
        #expect(
            answer([("A", "none"), ("D", "japandi"), ("C", "mid-century-modern")]).problem(
                letters: letters, labels: labels) != nil)
        #expect(
            answer([("A", "none"), ("B", "boho"), ("C", "mid-century-modern")]).problem(
                letters: letters, labels: labels) != nil)
        #expect(answer([("A", "none"), ("B", "japandi")]).problem(letters: letters, labels: labels) != nil)
    }

    @Test func theJudgePromptIsInAmericanEnglishAndNamesItsLayouts() throws {
        #expect(JudgePrompt.instructions.contains("American English"))
        #expect(JudgePrompt.templateText.contains(JudgePrompt.instructions))
        #expect(JudgePrompt.letters(5) == ["A", "B", "C", "D", "E"])
        #expect(JudgePrompt.imageNote(letters: ["A", "B"]).contains("A, B"))
    }
}
