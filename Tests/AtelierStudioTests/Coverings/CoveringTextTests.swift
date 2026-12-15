import AtelierCore
import Testing

@testable import AtelierStudio

/// The words for window coverings in the inspector and covering sheet (decision 888).
struct CoveringTextTests {
    @Test func chipFormatsFieldsAndExamples() {
        #expect(CoveringText.chip(nil) == "Not set")
        #expect(CoveringText.chip(WindowCovering(type: .none, source: .lab)) == "None")

        let honeycomb = WindowCovering(
            type: .honeycomb,
            mount: .inside,
            opacity: .lightFiltering,
            material: "linen",
            source: .lab)
        #expect(CoveringText.chip(honeycomb) == "Honeycomb, light filtering, inside mount · linen")

        let drapery = WindowCovering(
            type: .drapery,
            mount: .outside,
            opacity: .roomDarkening,
            material: "cotton",
            length: .floor,
            product: CoveringProduct(catalogID: "made-up", entryID: "dr-1", name: "Example Drapery"),
            source: .lab)
        #expect(
            CoveringText.chip(drapery)
                == "Drapery, room darkening, outside mount, floor length · cotton · Example Drapery")

        let bare = WindowCovering(type: .roller, source: .lab)
        #expect(CoveringText.chip(bare) == "Roller")
    }

    @Test func proposedTextNotesRoomAndMatches() {
        let honeycomb = WindowCovering(
            type: .honeycomb,
            mount: .inside,
            opacity: .lightFiltering,
            material: "linen",
            source: .lab)
        let roller = WindowCovering(type: .roller, source: .lab)

        #expect(CoveringText.proposed(nil, room: honeycomb) == "As the room")
        #expect(
            CoveringText.proposed(honeycomb, room: honeycomb)
                == "Honeycomb, light filtering, inside mount · linen · same as the room")
        #expect(CoveringText.proposed(roller, room: honeycomb) == "Roller")
    }

    @Test func openingTitlesUseFeetAndInchesAndAllowedMountsFollowOpeningKind() {
        let window = Opening(
            id: "window-1", kind: .window, wallID: "wall-1", offset: 1.5, width: 1.2, sillHeight: 0.76, height: 1.37)
        let door = Opening(
            id: "door-1", kind: .door, wallID: "wall-4", offset: 0.3, width: 0.91, sillHeight: 0, height: 2.03,
            glazed: true)

        #expect(CoveringText.openingTitle(window) == "window-1 · 3′ 11″ × 4′ 6″")
        #expect(CoveringText.openingSubtitle(window) == "3′ 11″ × 4′ 6″ · sill 2′ 6″")
        #expect(CoveringText.openingSubtitle(door) == "3′ 0″ × 6′ 8″")
        #expect(CoveringText.allowedMounts(for: window) == [.inside, .outside])
        #expect(CoveringText.allowedMounts(for: door) == [.inside, .outside, .onDoor])
    }
}

struct LayeredCoveringTextTests {
    private let roman = WindowCovering(type: .roman, mount: .inside, material: "linen", source: .lab)
    private let drapery = WindowCovering(
        type: .drapery, material: "linen", description: "warm white linen drapery, floor length", length: .floor,
        source: .lab)

    @Test func chipDescribesBothLayers() {
        #expect(
            CoveringText.chip(roman, over: drapery)
                == "Roman, inside mount · linen; under warm white linen drapery, floor length")
        var plain = drapery
        plain.description = nil
        #expect(
            CoveringText.chip(roman, over: plain) == "Roman, inside mount · linen; under linen drapery, floor length")
        #expect(CoveringText.chip(roman, over: nil) == CoveringText.chip(roman))
        #expect(CoveringText.chip(nil, over: drapery) == "Not set")
    }

    @Test func aProposalIsTheRoomsOnlyWhenBothLayersMatch() {
        #expect(
            CoveringText.proposed(roman, over: drapery, room: roman, roomOver: drapery).hasSuffix("· same as the room"))
        #expect(
            !CoveringText.proposed(roman, over: drapery, room: roman, roomOver: nil).hasSuffix("· same as the room"))
        #expect(CoveringText.proposed(nil, over: nil, room: roman, roomOver: drapery) == "As the room")
    }
}
