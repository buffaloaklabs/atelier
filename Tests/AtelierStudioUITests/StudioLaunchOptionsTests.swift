#if os(macOS)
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

        @Test func parsesEveryOption() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--house", "/tmp/house", "--layout", "good", "--reference", "no-lamps", "--compare-all",
            ])
            #expect(options.house == URL(fileURLWithPath: "/tmp/house"))
            #expect(options.layout == "good")
            #expect(options.reference == "no-lamps")
            #expect(options.compareAll)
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
    }
#endif
