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

        @Test func theLargerPhotoNeedsTheSheet() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--suggest-photo", "without --suggest")) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + ["--suggest-photo"])
            }
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + script + room + ["--suggest", "sofa-1", "--suggest-photo"])
            #expect(options.suggestPhoto)
        }

        /// `--not-interested` marks products of the script's index alone (decision 2100).
        @Test func notInterestedNeedsSuggestOrProducts() throws {
            let mark = ["--not-interested", "2"]
            let flag = "--not-interested"
            #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag, "without --suggest or --products")) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + mark)
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue(flag, "0")) {
                try StudioLaunchOptions.parse(["app"] + house + script + room + ["--suggest", "sofa-1", flag, "0"])
            }
            for list in [["--suggest", "sofa-1"], ["--layout", "good", "--products"]] {
                #expect(try StudioLaunchOptions.parse(["app"] + house + script + room + list + mark).notInterested == 2)
            }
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

        // MARK: Products (decision 1235)

        private let layout = ["--layout", "good"]
        private let listing = ["--listing-script", "Fixtures/studio/listing-script-auto-read.json"]

        /// Each Products flag with a value it takes.
        private static let productsFlags = [
            ["--products"], ["--products-select", "sofa-1"], ["--pin-product", "sofa-1=made-up-1"],
            ["--room-budget", "4000"], ["--products-auto-read"], ["--products-import-all"],
            ["--export-shopping-list"], ["--products-preview", "room"],
        ]

        @Test func productsFlagsNeedTheSuggestionScript() throws {
            #expect(Set(Self.productsFlags.map { $0[0] }) == Set(ProductsLaunch.Flag.allCases.map(\.rawValue)))
            for flag in Self.productsFlags {
                #expect(
                    throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "without --suggestion-script")
                ) {
                    try StudioLaunchOptions.parse(["app"] + house + room + layout + listing + flag)
                }
            }
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + script + room + layout + listing + Self.productsFlags.flatMap { $0 })
            #expect(options.products.flags == Set(ProductsLaunch.Flag.allCases))
            #expect(options.products.selectedItem == "sofa-1")
        }

        /// See the Room with These opens on the question, the room, or the room over products in every state (decision
        /// 1906); another word is refused.
        @Test func productsPreviewTakesThreeWords() throws {
            func parse(_ word: String) throws -> ProductsLaunch.Preview? {
                try StudioLaunchOptions.parse(
                    ["app"] + house + script + room + layout + listing + ["--products", "--products-preview", word]
                ).products.preview
            }
            #expect(try parse("ask") == .ask)
            #expect(try parse("room") == .room)
            #expect(try parse("states") == .states)
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--products-preview", "paid")) {
                _ = try parse("paid")
            }
        }

        @Test func productsFlagsAreRefusedWithHouse() {
            for flag in Self.productsFlags {
                for scripted in [[], script] {
                    #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "--house")) {
                        try StudioLaunchOptions.parse(["app", "--house", "/made-up/house"] + scripted + room + flag)
                    }
                }
            }
        }

        /// The flags beside `--products` need it; it needs the layout it opens over, and nothing else holding the
        /// window.
        @Test func productsNeedsALayoutAndTheWindow() {
            func refuses(_ first: String, _ second: String, _ arguments: [String]) {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(first, second)) {
                    try StudioLaunchOptions.parse(["app"] + house + script + arguments)
                }
            }
            for flag in Self.productsFlags.dropFirst() {
                refuses(flag[0], "without --products", room + layout + listing + flag)
            }
            refuses("--products", "without --room", layout + ["--products"])
            refuses("--products", "without --layout", room + ["--products"])
            refuses(
                "--products-auto-read", "without --listing-script",
                room + layout + ["--products", "--products-auto-read"])
            refuses(
                "--products-import-all", "without --listing-script",
                room + layout + ["--products", "--products-import-all"])
            refuses(
                "--products-preview", "without --listing-script",
                room + layout + ["--products", "--products-preview", "ask"])
            refuses("--products", "--suggest", room + layout + ["--products", "--suggest", "sofa-1"])
            refuses("--products", "--compare-all", room + layout + ["--products", "--compare-all"])
            refuses("--products", "--show-3d", room + layout + ["--products", "--show-3d"])
            refuses("--products", "--art-photo", room + layout + ["--products", "--art-photo", "wall-art-1"])
            refuses("--products", "--attach-room", room + layout + ["--products", "--attach-room", "office-small"])
            refuses(
                "--products", "--use-sent-page",
                room + layout + listing
                    + [
                        "--products", "--listing-inbox", "Fixtures/listings/surface-queue", "--use-sent-page", "0",
                    ])
            refuses(
                "--products", "--catalogs-pane", room + layout + ["--products", "--catalogs-demo", "--catalogs-pane"])
        }

        @Test func pinProductParsesItemAndProduct() throws {
            let products = ["app"] + house + script + room + layout + ["--products"]
            let options = try StudioLaunchOptions.parse(
                products + ["--pin-product", "sofa-1=made-up-1", "--pin-product", "armchair-1=made-up-2"])
            #expect(
                options.products.pins == [
                    .init(itemID: "sofa-1", productID: "made-up-1"),
                    .init(itemID: "armchair-1", productID: "made-up-2"),
                ])
            for value in ["sofa-1", "sofa-1=", "=made-up-1"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--pin-product", value)) {
                    try StudioLaunchOptions.parse(products + ["--pin-product", value])
                }
            }
        }

        @Test func roomBudgetMustBePositiveDollars() throws {
            let products = ["app"] + house + script + room + layout + ["--products"]
            #expect(try StudioLaunchOptions.parse(products + ["--room-budget", "4000"]).products.roomBudget == 4000)
            for value in ["0", "-5", "plenty", "40x"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--room-budget", value)) {
                    try StudioLaunchOptions.parse(products + ["--room-budget", value])
                }
            }
        }
    }
#endif
