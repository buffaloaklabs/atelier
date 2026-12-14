import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// How a window covering sits against a design profile's palette and materials (decision 887).
struct CoveringStyleNoteTests {
    static func japandiProfile() throws -> DesignProfile {
        let url = repoRoot.appending(path: "Playbook/profiles/japandi.md")
        return try DesignProfile.parse(String(contentsOf: url, encoding: .utf8), path: url.path)
    }

    @Test func closePaletteColorProducesNearSentence() throws {
        let japandi = try Self.japandiProfile()
        let warmWhite = try #require(LabColor(srgbHex: "#F0EAE0"))
        let covering = WindowCovering(type: .honeycomb, color: warmWhite, source: .lab)

        let note = CoveringStyleNote.evaluate(covering: covering, profile: japandi)
        let match = try #require(note.nearestPaletteColor)
        #expect(match.color.name == "Warm white")
        #expect(match.deltaE < CoveringStyleNote.closeColorDifference)
        #expect(match.isClose)
        #expect(!note.matchesMaterial)
        #expect(note.sentence == "Near Japandi's warm white")
    }

    @Test func matchingMaterialWithoutColorNamesProfileMaterial() throws {
        let japandi = try Self.japandiProfile()
        let covering = WindowCovering(type: .drapery, material: "Belgian linen", color: nil, source: .lab)

        let note = CoveringStyleNote.evaluate(covering: covering, profile: japandi)
        #expect(note.nearestPaletteColor == nil)
        #expect(note.matchesMaterial)
        #expect(note.matchedMaterial == "linen")
        #expect(note.sentence == "Linen is one of Japandi's materials")
    }

    @Test func closeColorAndMatchingMaterialCombinesBoth() throws {
        let japandi = try Self.japandiProfile()
        let warmWhite = try #require(LabColor(srgbHex: "#F2EDE4"))
        let covering = WindowCovering(type: .roman, material: "linen", color: warmWhite, source: .lab)

        let note = CoveringStyleNote.evaluate(covering: covering, profile: japandi)
        #expect(note.nearestPaletteColor?.isClose == true)
        #expect(note.matchesMaterial)
        #expect(note.sentence == "Near Japandi's warm white; linen is one of Japandi's materials")
    }

    @Test func distantColorIsNotMarkedClose() throws {
        let japandi = try Self.japandiProfile()
        let brightBlue = try #require(LabColor(srgbHex: "#1E5AA8"))
        let covering = WindowCovering(type: .roller, color: brightBlue, source: .lab)

        let note = CoveringStyleNote.evaluate(covering: covering, profile: japandi)
        let match = try #require(note.nearestPaletteColor)
        #expect(match.deltaE >= CoveringStyleNote.closeColorDifference)
        #expect(!match.isClose)
        #expect(note.sentence.contains("Not near Japandi's palette"))
    }

    @Test func nonMatchingMaterialAndNoneCovering() throws {
        let japandi = try Self.japandiProfile()
        let vinyl = WindowCovering(type: .roller, material: "vinyl", color: nil, source: .lab)
        let vinylNote = CoveringStyleNote.evaluate(covering: vinyl, profile: japandi)
        #expect(!vinylNote.matchesMaterial)
        #expect(vinylNote.sentence == "Vinyl is not one of Japandi's materials")

        let bare = WindowCovering(type: .none, source: .lab)
        let bareNote = CoveringStyleNote.evaluate(covering: bare, profile: japandi)
        #expect(bareNote.nearestPaletteColor == nil)
        #expect(!bareNote.matchesMaterial)
        #expect(bareNote.sentence.isEmpty)
    }
}
