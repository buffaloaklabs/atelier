import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What an interview's questions compare, and its words (decisions 2153, 2155 and 2156).
struct InterviewTests {
    private static let now = Date(timeIntervalSince1970: 1_797_400_000)

    // MARK: Layouts

    @Test(arguments: [
        ("living-rect", "talk-or-screen"), ("living-rect", "one-group-or-two"), ("bedroom-rect", "bed-place"),
        ("bedroom-rect", "desk-or-chair"), ("office-small", "desk-facing"), ("dining-rect", "dining-storage"),
    ])
    func aRecipesIntentsHoldInItsRoom(_ room: String, _ id: String) throws {
        let room = try fixtureCatalog.room(room).validated()
        let recipe = try #require(InterviewContrasts.recipes(for: room).first { $0.contrast.id == id })
        #expect(recipe.intents.count == 2 && recipe.contrast.sides.count == 2)
        for intent in recipe.intents { _ = try intent.validated(in: room, keptItems: []) }
    }

    @Test func aRoomOfNoKnownTypeHasNone() throws {
        var room = try fixtureCatalog.room("living-rect").validated()
        room.roomType = .unspecified
        #expect(InterviewContrasts.recipes(for: room).isEmpty)
    }

    @Test func aPairIsShownOnlyWhenBothSidesComeOutAsTheySay() async throws {
        let room = try PreparedRoom(try fixtureCatalog.room("bedroom-rect").validated())
        let found = await InterviewContrasts.arrangements(room: room, kept: [], now: Self.now)
        #expect(!found.isEmpty)
        for pair in found {
            #expect(pair.layouts.count == 2)
            #expect(InterviewContrasts.differ(pair.layouts))
            for layout in pair.layouts {
                #expect(RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)
            }
        }
        // A bed that stays already decides where the bed goes, so nothing is searched for.
        let bed = try #require(found[0].layouts[0].items.first { $0.kind == .bed })
        let none = await InterviewContrasts.arrangements(
            room: room, kept: [bed], now: Self.now,
            solve: { _ in
                Issue.record("A kept bed leaves nothing to solve.")
                return await LayoutSolver.solve(
                    SolverInput(
                        room: room, intent: InterviewContrasts.recipes(for: room.room)[0].intents[0], keptItems: [],
                        seed: 1, createdAt: Self.now, options: InterviewContrasts.options))
            })
        #expect(none.isEmpty)
    }

    @Test(arguments: ["living-rect", "living-narrow"])
    func theSeatsFaceWhatTheCaptionSays(_ name: String) async throws {
        let room = try PreparedRoom(fixtureCatalog.room(name).validated())
        let found = await InterviewContrasts.arrangements(room: room, kept: [], now: Self.now)
        let pair = try #require(found.first { $0.contrast.id == "talk-or-screen" })
        #expect(InterviewContrasts.faces("sofa-1", "armchair-1", in: pair.layouts[0]))
        #expect(InterviewContrasts.faces("armchair-1", "sofa-1", in: pair.layouts[0]))
        #expect(InterviewContrasts.faces("sofa-1", "tv-1", in: pair.layouts[1]))
        #expect(InterviewContrasts.faces("tv-1", "sofa-1", in: pair.layouts[1]))
    }

    @Test func twoLayoutsAlikeAreNotAChoice() throws {
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        #expect(!InterviewContrasts.differ([layout, layout]))
        var moved = layout
        moved.items[0].position.x += 1
        #expect(InterviewContrasts.differ([layout, moved]))
    }

    // MARK: Photos

    private static func photos(
        _ specs: [(id: String, source: String, typical: [String])], kind: FurnitureKind = .sofa
    ) -> InterviewPhotos {
        let products = specs.map { spec in
            var product = SuggestionMatcherTests.product(spec.id, kind: kind)
            product.sources = [ProductSourceRef(source: spec.source, itemID: spec.id)]
            product.photoURL = "https://img.example.com/\(spec.id).jpg"
            return product
        }
        let judgments = specs.map { spec in
            var (id, line) = SuggestionMatcherTests.judged(spec.id, .off)
            for style in spec.typical { line.judgment.verdicts[style] = .typical }
            return (id, line)
        }
        return InterviewPhotos(
            products: products, judgments: Dictionary(uniqueKeysWithValues: judgments),
            profileIDs: ["japandi", "mid-century-modern", "classical-symmetry"],
            registry: SuggestionThumbnailsTests.registry, now: now,
            hosts: { _ in .declared(["img.example.com"]) })
    }

    @Test func eachSideShowsItsStyleAloneFromSeveralStores() {
        let photos = Self.photos(
            (1...5).map { ("a\($0)", "example-shown", ["japandi"]) } + [("b1", "example-crawled", ["japandi"])]
                + [("both", "example-crawled", ["japandi", "mid-century-modern"])]
                + (1...3).map { ("m\($0)", "example-shown", ["mid-century-modern"]) })
        #expect(photos.kinds["japandi"] == [.sofa] && photos.kinds["mid-century-modern"] == [.sofa])
        let looks = InterviewLooks(profileIDs: ["japandi", "mid-century-modern"], kind: .sofa)
        let sides = photos.sides(of: looks).map { $0.map(\.id) }
        // The stores take turns, and a sofa of both styles stands for neither.
        #expect(sides == [["b1", "a1", "a2"], ["m1", "m2", "m3"]])
        // What was shown already comes last.
        #expect(photos.sides(of: looks, shown: ["b1", "a1"])[0].map(\.id) == ["a2", "a3", "a4"])
    }

    @Test func aHiddenSourceOrTooFewPhotosOfferNothing() {
        let hidden = Self.photos((1...4).map { ("h\($0)", "example-hidden", ["japandi"]) })
        #expect(hidden.kinds["japandi", default: []].isEmpty)
        let few = Self.photos((1...2).map { ("f\($0)", "example-shown", ["japandi"]) })
        #expect(few.kinds["japandi", default: []].isEmpty)
    }

    // MARK: Words

    @Test func lastingFactsAreAddedToWhatTheRoomSays() {
        #expect(InterviewText.about(nil, adding: " Two of us read here. ") == "Two of us read here.")
        #expect(
            InterviewText.about("A reading room.", adding: "A dog sleeps here.")
                == "A reading room.\nA dog sleeps here.")
        #expect(InterviewText.about("A reading room.", adding: " ") == "A reading room.")
        #expect(InterviewText.side(1) == "Option B")
    }

    @Test func anAnswerMustFitItsQuestion() {
        let one = InterviewQuestion(text: "?", form: .choice(options: ["A", "B"], several: false))
        let sides = InterviewQuestion(
            text: "?", form: .looks(InterviewLooks(profileIDs: ["japandi", "none"], kind: .sofa)))
        #expect(!InterviewAnswer().answers(one) && !InterviewAnswer(words: " \n").answers(one))
        #expect(InterviewAnswer(chosen: [1]).answers(one) && !InterviewAnswer(chosen: [0, 1]).answers(one))
        #expect(!InterviewAnswer(chosen: [2]).answers(one) && !InterviewAnswer(neither: true).answers(one))
        #expect(InterviewAnswer(chosen: [0, 1]).answers(sides) && InterviewAnswer(neither: true).answers(sides))
        #expect(InterviewAnswer.skip.answers(one))
    }
}
