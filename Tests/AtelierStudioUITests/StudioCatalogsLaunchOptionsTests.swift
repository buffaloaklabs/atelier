#if os(macOS)
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// `--catalogs-demo`, `--catalogs-pane`, `--catalogs-install`, `--catalogs-remove` and `--suggest-show-expired`
    /// (decisions 952 and 954).
    struct StudioCatalogsLaunchOptionsTests {
        private let house = ["--fixture-house", "build/studio-house"]

        @Test func theDemoNeedsAMadeUpHouse() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-demo", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/made-up/house", "--catalogs-demo"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-demo", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app", "--catalogs-demo"])
            }
            let options = try StudioLaunchOptions.parse(["app"] + house + ["--catalogs-demo"])
            #expect(options.catalogsDemo && !options.catalogsPane)
        }

        @Test func updateNeedsThePaneAndExcludesTheOtherFlows() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-update", "without --catalogs-pane"))
            {
                try StudioLaunchOptions.parse(
                    ["app"] + house + ["--catalogs-demo", "--catalogs-update", "example-home"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-update", "--catalogs-remove")) {
                try StudioLaunchOptions.parse(
                    ["app"] + house + [
                        "--catalogs-demo", "--catalogs-pane", "--catalogs-update", "example-home", "--catalogs-remove",
                        "example-home",
                    ])
            }
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + ["--catalogs-demo", "--catalogs-pane", "--catalogs-update", "example-home"])
            #expect(options.catalogsUpdate == "example-home")
        }

        @Test func thePaneAndItsFlowsNeedTheDemo() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-pane", "without --catalogs-demo")) {
                try StudioLaunchOptions.parse(["app"] + house + ["--catalogs-pane"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-install", "without --catalogs-pane"))
            {
                try StudioLaunchOptions.parse(["app"] + house + ["--catalogs-demo", "--catalogs-install", "/made-up"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-remove", "without --catalogs-pane"))
            {
                try StudioLaunchOptions.parse(
                    ["app"] + house + ["--catalogs-demo", "--catalogs-remove", "example-home"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--catalogs-install", "--catalogs-remove")) {
                try StudioLaunchOptions.parse(
                    ["app"] + house + [
                        "--catalogs-demo", "--catalogs-pane", "--catalogs-install", "/made-up", "--catalogs-remove",
                        "x",
                    ])
            }
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + ["--catalogs-demo", "--catalogs-pane", "--catalogs-remove", "example-home"])
            #expect(options.catalogsPane && options.catalogsRemove == "example-home")
        }

        @Test func showExpiredNeedsSuggest() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggest-show-expired", "without --suggest")) {
                try StudioLaunchOptions.parse(["app"] + house + ["--suggest-show-expired"])
            }
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + [
                    "--suggestion-script", "Fixtures/studio/suggestion-script.json", "--room", "living-rect",
                    "--suggest", "sofa-1", "--suggest-show-expired",
                ])
            #expect(options.suggestShowsExpired)
        }
    }
#endif
