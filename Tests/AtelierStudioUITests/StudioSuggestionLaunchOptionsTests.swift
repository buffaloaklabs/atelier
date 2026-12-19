#if os(macOS)
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// `--suggestion-script`, `--suggest` and `--suggest-saved` (decision 873).
    struct StudioSuggestionLaunchOptionsTests {
        private let script = ["--suggestion-script", "Fixtures/studio/suggestion-script.json"]
        private let house = ["--fixture-house", "build/studio-house"]
        private let room = ["--room", "living-rect"]

        @Test func theScriptNeedsAMadeUpHouse() {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggestion-script", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/made-up/house"] + script)
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--suggestion-script", "without --fixture-house")
            ) {
                try StudioLaunchOptions.parse(["app"] + script)
            }
        }

        /// `--piece-styles`, the made-up readings for the screenshots (decision 1068), needs the made-up house.
        @Test func pieceStylesNeedsTheFixtureHouse() throws {
            let styles = ["--piece-styles", "Fixtures/studio/piece-styles.json"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--piece-styles", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/made-up/house"] + styles)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--piece-styles", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app"] + styles)
            }
            let options = try StudioLaunchOptions.parse(["app"] + house + room + styles)
            #expect(options.pieceStyles?.lastPathComponent == "piece-styles.json")
            #expect(!options.readsHouseLocation)
        }

        @Test func suggestNeedsTheScriptAndARoom() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggest", "without --suggestion-script")) {
                try StudioLaunchOptions.parse(["app"] + house + room + ["--suggest", "sofa-1"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggest", "without --room")) {
                try StudioLaunchOptions.parse(["app"] + house + script + ["--suggest", "sofa-1"])
            }
            let options = try StudioLaunchOptions.parse(["app"] + house + script + room + ["--suggest", "sofa-1"])
            #expect(options.suggest == "sofa-1")
        }

        @Test func suggestSavedReadsItemAndPiece() throws {
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + script + room + ["--suggest-saved", "sofa-1=harbor-sofa"])
            #expect(options.suggestSaved == .init(itemID: "sofa-1", pieceID: "harbor-sofa"))
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--suggest-saved", "sofa-1")) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + ["--suggest-saved", "sofa-1"])
            }
        }

        /// `--suggest-read-size` reads over the listing script's made-up page alone (decision 986).
        @Test func readSizeNeedsSuggestAndTheListingScript() throws {
            let listing = ["--listing-script", "Fixtures/studio/listing-script-reading.json"]
            let suggest = ["--suggest", "sofa-1"]
            let read = ["--suggest-read-size", "MU-0102"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggest-read-size", "without --suggest")) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + listing + read)
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--suggest-read-size", "without --listing-script")
            ) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + suggest + read)
            }
            let options = try StudioLaunchOptions.parse(["app"] + house + script + room + listing + suggest + read)
            #expect(options.suggestReadSize == "MU-0102")
        }

        /// `--suggest-auto-read` reads on its own over the listing script's made-up robots.txt and page alone (decision
        /// 1132).
        @Test func autoReadNeedsSuggestAndTheListingScript() throws {
            let listing = ["--listing-script", "Fixtures/studio/listing-script-auto-read.json"]
            let suggest = ["--suggest", "sofa-1"]
            let auto = ["--suggest-auto-read"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggest-auto-read", "without --suggest")) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + listing + auto)
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--suggest-auto-read", "without --listing-script")
            ) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + suggest + auto)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggest-auto-read", "--suggest-read-size")) {
                try StudioLaunchOptions.parse(
                    ["app"] + house + script + room + listing + suggest + auto + ["--suggest-read-size", "MU-0102"])
            }
            let options = try StudioLaunchOptions.parse(["app"] + house + script + room + listing + suggest + auto)
            #expect(options.suggestAutoRead)
            let decoded = try JSONDecoder().decode(
                ListingScript.self, from: Data(contentsOf: repoRoot.appending(path: listing[1])))
            #expect(decoded.pageFailure == .hangs && decoded.robots["shop.example.com"] != nil)
        }
    }
#endif
