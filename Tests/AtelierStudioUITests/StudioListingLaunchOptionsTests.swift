#if os(macOS)
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// `--listing-script`, `--listing-url`, `--listing-stop` and `--listing-photo` (decision 451).
    struct StudioListingLaunchOptionsTests {
        private let script = ["--listing-script", "Fixtures/studio/listing-script.json"]
        private let house = ["--fixture-house", "build/studio-house"]
        private let url = ["--listing-url", "https://shop.example.com/p/made-up-lounge-chair/"]

        @Test func listingURLNeedsScript() {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-url", "without --listing-script")) {
                try StudioLaunchOptions.parse(["app"] + house + url)
            }
        }

        @Test func listingScriptNeedsFixtureHouse() {
            #expect(throws: StudioLaunchOptions.ParseError.listingScriptNeedsFixtureHouse) {
                try StudioLaunchOptions.parse(["app"] + script)
            }
            #expect(throws: StudioLaunchOptions.ParseError.listingScriptNeedsFixtureHouse) {
                try StudioLaunchOptions.parse(["app", "--house", "build/house"] + script)
            }
        }

        @Test func stopValuesParse() throws {
            for stop in StudioLaunchOptions.ListingStop.allCases {
                let options = try StudioLaunchOptions.parse(
                    ["app"] + house + script + url + ["--listing-stop", stop.rawValue, "--listing-photo", "1"])
                #expect(options.listingStop == stop)
                #expect(options.listingPhoto == 1)
                #expect(options.listingURL?.host() == "shop.example.com")
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--listing-stop", "paying")) {
                try StudioLaunchOptions.parse(["app"] + house + script + url + ["--listing-stop", "paying"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--listing-url", "file:///etc/hosts")) {
                try StudioLaunchOptions.parse(["app"] + house + script + ["--listing-url", "file:///etc/hosts"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-stop", "without --listing-url")) {
                try StudioLaunchOptions.parse(["app"] + house + script + ["--listing-stop", "offer"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--listing-url", "--compare-all")) {
                try StudioLaunchOptions.parse(["app"] + house + script + url + ["--compare-all"])
            }
        }
    }
#endif
