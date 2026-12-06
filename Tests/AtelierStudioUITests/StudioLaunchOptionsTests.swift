#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    struct StudioLaunchOptionsTests {
        @Test func parsesTheFixtureHouseAndSkipsCocoasOwnArguments() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--screenshot", "/tmp/s.png",
                "-NSDocumentRevisionsDebugMode", "YES",
            ])
            var expected = StudioLaunchOptions()
            expected.fixtureHouse = URL(fileURLWithPath: "/tmp/h")
            expected.room = "living-rect"
            expected.screenshot = URL(fileURLWithPath: "/tmp/s.png")
            #expect(options == expected)
        }

        @Test func parsesAMove() throws {
            let options = try StudioLaunchOptions.parse(["app", "--move", "armchair-1@3.4,-1.25"])
            #expect(options.move == .init(itemID: "armchair-1", position: Vec2(x: 3.4, z: -1.25)))
            let dragging = try StudioLaunchOptions.parse(["app", "--drag", "sofa-1@1,2"])
            #expect(dragging.drag == .init(itemID: "sofa-1", position: Vec2(x: 1, z: 2)))
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--move", "armchair-1")) {
                try StudioLaunchOptions.parse(["app", "--move", "armchair-1"])
            }
        }

        @Test func parsesTheRoomTypeAndTheStyleGallery() throws {
            let options = try StudioLaunchOptions.parse(["app", "--room-type", "unspecified", "--style-gallery"])
            #expect(options.roomType == .unspecified)
            #expect(options.styleGallery)
            #expect(try !StudioLaunchOptions.parse(["app"]).styleGallery)
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--room-type", "kitchen")) {
                try StudioLaunchOptions.parse(["app", "--room-type", "kitchen"])
            }
        }

        @Test func parsesHideSidebar() throws {
            #expect(try StudioLaunchOptions.parse(["app", "--hide-sidebar"]).hidesSidebar)
            #expect(try !StudioLaunchOptions.parse(["app"]).hidesSidebar)
            #expect(try StudioLaunchOptions.parse(["app", "--improve"]).improve)
        }

        @Test func parsesEveryOption() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--house", "/tmp/house", "--layout", "good", "--reference", "no-lamps", "--compare-all",
                "--rule", "passageConnectivity",
            ])
            #expect(options.house == URL(fileURLWithPath: "/tmp/house"))
            #expect(options.layout == "good")
            #expect(options.reference == "no-lamps")
            #expect(options.compareAll)
            #expect(options.rule == "passageConnectivity")
            #expect(options.fixtureHouse == nil && options.room == nil && options.screenshot == nil)
        }

        @Test func noArgumentsIsTheDefault() throws {
            #expect(try StudioLaunchOptions.parse(["app"]) == StudioLaunchOptions())
            #expect(try StudioLaunchOptions.parse([]) == StudioLaunchOptions())
        }

        @Test func anUnknownOptionThrows() {
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app", "--bogus"])
            }
        }

        @Test func anOptionWithoutItsValueThrows() {
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app", "--room"])
            }
        }

        @Test func aHouseAndAFixtureHouseTogetherThrow() {
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app", "--house", "/tmp/a", "--fixture-house", "/tmp/b"])
            }
        }

        @Test func launchOptionsParseThePieceFlags() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--edit-piece", "harbor-sofa", "--piece-proposal", "/tmp/proposal.json",
            ])
            #expect(options.editPiece == "harbor-sofa")
            #expect(options.pieceProposal == URL(fileURLWithPath: "/tmp/proposal.json"))
            #expect(throws: StudioLaunchOptions.ParseError.missingValue("--edit-piece")) {
                try StudioLaunchOptions.parse(["app", "--edit-piece"])
            }
        }

        @Test func launchOptionsParseAdd() throws {
            let options = try StudioLaunchOptions.parse(["app", "--add", "tableLamp@1.4,3.2"])
            #expect(options.add?.kind == .tableLamp)
            #expect(options.add?.position == Vec2(x: 1.4, z: 3.2))
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--add", "lamp@1,2")) {
                try StudioLaunchOptions.parse(["app", "--add", "lamp@1,2"])
            }
        }
    }
#endif
