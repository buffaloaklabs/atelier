#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import ImageIO
    import Testing

    @testable import AtelierStudioUI

    struct StudioLaunchOptionsTests {
        @MainActor
        @Test func onlyAPlainLaunchKeepsTheSendToggles() throws {
            let suite = "StudioLaunchOptionsTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let shot = try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--screenshot", "/tmp/s.png"])
            #expect(!StudioLaunch.sendOptionMemory(for: shot, defaults: defaults).isPersistent)
            let fixture = try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h"])
            #expect(!StudioLaunch.sendOptionMemory(for: fixture, defaults: defaults).isPersistent)
            let plain = try StudioLaunchOptions.parse(["app"])
            #expect(StudioLaunch.sendOptionMemory(for: plain, defaults: defaults).isPersistent)
        }

        /// A launch that names a house or takes a screenshot has settings of its own, empty as it starts, a window ID
        /// of its own and no remembered Vision Pro (decision 1780).
        @MainActor
        @Test func onlyAPlainLaunchReadsTheOwnersSettings() throws {
            let suite = "StudioLaunchOptionsTests-\(UUID().uuidString)"
            let owner = try #require(UserDefaults(suiteName: suite))
            defer { owner.removePersistentDomain(forName: suite) }
            owner.set("centimeters", forKey: "pieceFormUnit")
            let plain = try StudioLaunchOptions.parse(["app", "--hide-sidebar"])
            #expect(StudioLaunch.settings(for: plain, owner: owner) === owner)
            #expect(StudioLaunch.pieceStyleJudgeSetting(for: plain).keepsChoice)
            for arguments in [
                ["--house", "/made-up/house"], ["--screenshot", "/made-up/a.png"], ["--fixture-house", "/tmp/h"],
            ] {
                let options = try StudioLaunchOptions.parse(["app"] + arguments)
                let own = StudioLaunch.settings(for: options, owner: owner)
                #expect(own !== owner && own.string(forKey: "pieceFormUnit") == nil)
                own.set("inches", forKey: "pieceFormUnit")
                #expect(owner.string(forKey: "pieceFormUnit") == "centimeters")
                #expect(StudioLaunch.settings(for: options, owner: owner).string(forKey: "pieceFormUnit") == nil)
                #expect(!StudioLaunch.pieceStyleJudgeSetting(for: options).keepsChoice)
                let remembered = StudioLaunch.rememberedVisionPro(for: options)
                #expect(!remembered.remembersOne && !remembered.url.path.contains("vision-pro"))
            }
            #expect(StudioLaunch.windowID(isPlain: true) != StudioLaunch.windowID(isPlain: false))
        }

        /// A command line that does not parse is no plain launch either.
        @MainActor
        @Test func aCommandLineThatDoesNotParseHasSettingsOfItsOwn() {
            let launch = StudioLaunch(arguments: ["app", "--listing-stop", "made-up"])
            #expect(!launch.isPlain && launch.settings !== UserDefaults.standard)
            #expect(!launch.pieceStyleJudgeSetting.keepsChoice)
        }

        /// The piece sheet's unit is kept in the window's settings, and no view names the app's defaults itself.
        @MainActor
        @Test func theWindowKeepsItsSettingsWhereTheLaunchSays() throws {
            let suite = "StudioLaunchOptionsTests-\(UUID().uuidString)"
            let own = try #require(UserDefaults(suiteName: suite))
            defer { own.removePersistentDomain(forName: suite) }
            let house = FileManager.default.temporaryDirectory.appending(path: "settings-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: house) }
            let model = StudioModel(house: try FixtureHouse.build(at: house, catalog: FixtureCatalog()), playbook: nil)
            model.settings = own
            let other = try #require(PieceForm.Unit.allCases.first { $0 != model.preferredPieceUnit })
            model.preferredPieceUnit = other
            #expect(own.string(forKey: "pieceFormUnit") == other.rawValue && model.preferredPieceUnit == other)

            let sources = try FixtureCatalog().root.deletingLastPathComponent()
                .appending(path: "Sources/AtelierStudioUI")
            for url in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            where !["StudioApp.swift", "StudioModel.swift"].contains(url.lastPathComponent) {
                let text = try String(contentsOf: url, encoding: .utf8)
                #expect(!text.contains("UserDefaults.standard") && !text.contains("defaults: .standard"), "\(url)")
            }
        }

        @Test func appearanceIsReadAsLightOrDark() throws {
            #expect(try StudioLaunchOptions.parse(["app", "--appearance", "dark"]).appearance == .dark)
            #expect(try StudioLaunchOptions.parse(["app", "--appearance", "light"]).appearance == .light)
            #expect(try StudioLaunchOptions.parse(["app"]).appearance == nil)
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--appearance", "dusk")) {
                try StudioLaunchOptions.parse(["app", "--appearance", "dusk"])
            }
        }

        @MainActor
        @Test func theForcedAppearanceIsAquaOrDarkAqua() {
            #expect(StudioAppDelegate.appearance(for: .dark)?.name == .darkAqua)
            #expect(StudioAppDelegate.appearance(for: .light)?.name == .aqua)
        }

        @Test func accessibilityFlagsAreRead() throws {
            let options = try StudioLaunchOptions.parse(["app", "--increase-contrast", "--reduce-transparency"])
            #expect(options.increaseContrast)
            #expect(options.reduceTransparency)
            let plain = try StudioLaunchOptions.parse(["app"])
            #expect(!plain.increaseContrast && !plain.reduceTransparency)
        }

        @Test func theStudioAppearanceForcesWhatTheOptionsSay() throws {
            let forced = try StudioLaunchOptions.parse(["app", "--increase-contrast", "--reduce-transparency"])
            #expect(
                StudioAppearance.resolve(contrast: .standard, reduceTransparency: false, options: forced)
                    == StudioAppearance(increasedContrast: true, reduceTransparency: true))
            let plain = StudioLaunchOptions()
            #expect(
                StudioAppearance.resolve(contrast: .increased, reduceTransparency: true, options: plain)
                    == StudioAppearance(increasedContrast: true, reduceTransparency: true))
            #expect(
                StudioAppearance.resolve(contrast: .standard, reduceTransparency: false, options: plain)
                    == StudioAppearance(increasedContrast: false, reduceTransparency: false))
        }

        @Test func selectItemNeedsALayout() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--select-item", "without --layout")) {
                try StudioLaunchOptions.parse(["app", "--select-item", "armchair-1"])
            }
            let options = try StudioLaunchOptions.parse(["app", "--layout", "good", "--select-item", "armchair-1"])
            #expect(options.selectItem == "armchair-1")
        }

        /// `--show-selected` scrolls the inspector to the selected item, so a screenshot shows its fields (decision 1398).
        @Test func showSelectedNeedsASelectedItem() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--show-selected", "without --select-item")) {
                try StudioLaunchOptions.parse(["app", "--layout", "good", "--show-selected"])
            }
            let options = try StudioLaunchOptions.parse(
                ["app", "--layout", "good", "--select-item", "armchair-1", "--show-selected"])
            #expect(options.showSelected)
        }

        @Test func selectItemsTakesSeveralIDs() throws {
            let options = try StudioLaunchOptions.parse(
                ["app", "--layout", "good", "--select-items", "armchair-1,side-table-1"])
            #expect(options.selectItems == ["armchair-1", "side-table-1"])
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--select-items", "armchair-1")) {
                try StudioLaunchOptions.parse(["app", "--layout", "good", "--select-items", "armchair-1"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--select-items", "without --layout")) {
                try StudioLaunchOptions.parse(["app", "--select-items", "a,b"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--select-item", "--select-items")) {
                try StudioLaunchOptions.parse([
                    "app", "--layout", "good", "--select-item", "a", "--select-items", "a,b",
                ])
            }
        }

        @Test func selectItemConflictsWithCompareAll() {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--select-item", "--compare-all")) {
                try StudioLaunchOptions.parse(["app", "--layout", "good", "--select-item", "a", "--compare-all"])
            }
        }

        @Test func selectItemConflictsWithTheImportMode() {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--select-item")) {
                try StudioLaunchOptions.parse([
                    "app", "--layout", "good", "--select-item", "a", "--import", "/tmp/plan.xml",
                ])
            }
        }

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

        /// `--finishes` and `--finish-sheet` (decision 768).
        @Test func finishFlagsParse() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--finishes", "/tmp/finishes.json",
                "--finish-sheet", "walls@wall-2",
            ])
            #expect(options.finishes == URL(fileURLWithPath: "/tmp/finishes.json"))
            #expect(options.finishSheet == FinishSheetLaunch(target: .room, surface: .walls, wallID: "wall-2"))
            for (text, sheet) in [
                ("floor", FinishSheetLaunch(target: .room, surface: .floor)),
                ("proposed-floor", FinishSheetLaunch(target: .layout, surface: .floor)),
                ("proposed-walls", FinishSheetLaunch(target: .layout, surface: .walls)),
            ] {
                #expect(
                    try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--finish-sheet", text]).finishSheet
                        == sheet)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--finishes", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--finishes", "/tmp/finishes.json"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--finish-sheet", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--finish-sheet", "floor"])
            }
            for bad in ["ceiling", "floor@wall-2", "walls@", "Walls"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--finish-sheet", bad)) {
                    try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--finish-sheet", bad])
                }
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--finishes")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--import", "/tmp/plan.xml", "--room", "living-rect",
                    "--finishes", "/tmp/finishes.json",
                ])
            }
        }

        /// `--finishes` saves made-up finishes in the room and the layout, so it runs only over the fixture house, as
        /// `--tiled-finish` does (decision 1274).
        @Test func finishesNeedsTheFixtureHouse() {
            let finishes = ["--room", "living-rect", "--finishes", "/tmp/finishes.json"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--finishes", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app"] + finishes)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--finishes", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/tmp/h"] + finishes)
            }
        }

        /// `--coverings` saves made-up coverings in the room and the layout, as `--finishes` does finishes, while
        /// `--covering-sheet` alone only opens the sheet (decision 1274).
        @Test func coveringsNeedsTheFixtureHouse() throws {
            let coverings = ["--room", "living-rect", "--coverings", "/tmp/coverings.json"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--coverings", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app"] + coverings)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--coverings", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/tmp/h"] + coverings)
            }
            let sheet = ["app", "--house", "/tmp/h", "--room", "living-rect", "--covering-sheet", "window-1"]
            #expect(try StudioLaunchOptions.parse(sheet).coveringSheet?.openingID == "window-1")
        }

        /// `--house-board` (decision 897).
        @Test func houseBoardFlagParses() throws {
            let options = try StudioLaunchOptions.parse(["app", "--house-board", "/tmp/board"])
            #expect(options.houseBoard == URL(fileURLWithPath: "/tmp/board"))
            #expect(try StudioLaunchOptions.parse(["app"]).houseBoard == nil)
        }

        /// `--coverings`, `--covering-sheet` and `--covering-catalog` (decision 888).
        @Test func coveringFlagsParse() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--coverings", "/tmp/coverings.json",
                "--covering-sheet", "proposed@window-2", "--covering-catalog", "/tmp/catalogs",
            ])
            #expect(options.coverings == URL(fileURLWithPath: "/tmp/coverings.json"))
            #expect(options.coveringSheet == CoveringSheetLaunch(target: .layout, openingID: "window-2"))
            #expect(options.coveringCatalog == URL(fileURLWithPath: "/tmp/catalogs"))
            #expect(
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--covering-sheet", "window-1"])
                    .coveringSheet == CoveringSheetLaunch(target: .room, openingID: "window-1"))
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--coverings", "without --room")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--coverings", "/tmp/coverings.json",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--covering-sheet", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--covering-sheet", "window-1"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--coverings", "--compare-all")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--coverings",
                    "/tmp/coverings.json", "--compare-all",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--covering-sheet", "--compare-all")) {
                try StudioLaunchOptions.parse([
                    "app", "--room", "living-rect", "--covering-sheet", "window-1", "--compare-all",
                ])
            }
            for bad in ["", "proposed@", "room@window-1", "@window-1"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--covering-sheet", bad)) {
                    try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--covering-sheet", bad])
                }
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--coverings")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--import", "/tmp/plan.xml", "--room", "living-rect",
                    "--coverings", "/tmp/coverings.json",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--covering-sheet")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--import", "/tmp/plan.xml", "--room", "living-rect",
                    "--covering-sheet", "window-1",
                ])
            }
        }

        /// `--nix-reading` reads made-up text into the finish sheet through the stand-in reader, and needs the sheet
        /// (decision 859).
        @Test func nixReadingNeedsTheFinishSheet() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--room", "living-rect", "--finish-sheet", "walls", "--nix-reading", "/tmp/nix.txt",
            ])
            #expect(options.nixReading?.path == "/tmp/nix.txt")
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--nix-reading", "without --finish-sheet")) {
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--nix-reading", "/tmp/nix.txt"])
            }
        }

        /// `--paint-page` reads a saved page into the finish sheet, and needs the sheet (decision 838).
        @Test func paintPageNeedsTheFinishSheet() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--room", "living-rect", "--finish-sheet", "walls", "--paint-page", "/tmp/paint.page.json",
            ])
            #expect(options.paintPage?.path == "/tmp/paint.page.json")
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--paint-page", "without --finish-sheet")) {
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--paint-page", "/tmp/p.page.json"])
            }
        }

        /// `--surface-page` reads a saved surface page into the finish sheet's tile area, and needs the sheet; it reads
        /// through the loader `--paint-page` would, so not both (decision 1192).
        @Test func surfacePageNeedsTheFinishSheet() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--finish-sheet", "floor",
                "--surface-page",
                "/tmp/tile.page.json",
            ])
            #expect(options.surfacePage?.path == "/tmp/tile.page.json")
            #expect(!options.tileCorrection)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--surface-page", "without --finish-sheet")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--surface-page", "/tmp/t.page.json",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--surface-page", "--paint-page")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--finish-sheet", "walls",
                    "--surface-page", "/tmp/t.page.json", "--paint-page", "/tmp/p.page.json",
                ])
            }
        }

        /// `--tile-correction` opens the correction view over `--surface-page`'s proposal, so it needs that page.
        @Test func tileCorrectionNeedsASurfacePage() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--finish-sheet", "floor",
                "--surface-page", "/tmp/plank.page.json", "--tile-correction",
            ])
            #expect(options.tileCorrection)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--tile-correction", "without --surface-page")) {
                try StudioLaunchOptions.parse([
                    "app", "--room", "living-rect", "--finish-sheet", "floor", "--tile-correction",
                ])
            }
        }

        /// `--tiled-finish` is repeatable, for the floor and the walls, and needs `--room`.
        @Test func tiledFinishParsesBothSurfaces() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--tiled-finish", "walls=wallpaper",
                "--tiled-finish", "floor=planks", "--tiled-finish", "floor=tile",
            ])
            #expect(
                options.tiledFinishes == [
                    TiledFinishLaunch(surface: .wall, swatch: .wallpaper),
                    TiledFinishLaunch(surface: .floor, swatch: .planks),
                    TiledFinishLaunch(surface: .floor, swatch: .tile),
                ])
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--tiled-finish", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--tiled-finish", "floor=tile"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--tiled-finish")) {
                try StudioLaunchOptions.parse(["app", "--import", "/tmp/plan.xml", "--tiled-finish", "floor=tile"])
            }
        }

        /// `--tiled-finish` stores made-up tiles and saves the room's finishes, so it needs `--fixture-house`, never
        /// `--house`: no launch writes made-up tiles into the owner's house (decision 1192).
        @Test func tiledFinishNeedsTheFixtureHouse() {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--tiled-finish", "--house")) {
                try StudioLaunchOptions.parse([
                    "app", "--house", "/made-up/house", "--room", "living-rect", "--tiled-finish", "floor=tile",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--tiled-finish", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--tiled-finish", "floor=tile"])
            }
        }

        /// `--finish-sheet built-ins@<feature-id>`, and with a reach the scope chosen in it (decision 1378).
        @Test func theBuiltInsFinishSheetParses() throws {
            let start = ["app", "--fixture-house", "/tmp/h", "--room", "dining-cabinets", "--finish-sheet"]
            #expect(
                try StudioLaunchOptions.parse(start + ["built-ins@baseCabinet-1"]).finishSheet
                    == FinishSheetLaunch(target: .room, surface: .builtIns, featureID: "baseCabinet-1"))
            #expect(
                try StudioLaunchOptions.parse(start + ["built-ins@baseCabinet-1@run"]).finishSheet
                    == FinishSheetLaunch(target: .room, surface: .builtIns, featureID: "baseCabinet-1", reach: .run))
            for text in [
                "built-ins", "built-ins@", "built-ins@baseCabinet-1@", "built-ins@baseCabinet-1@wall", "floor@a",
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--finish-sheet", text)) {
                    try StudioLaunchOptions.parse(start + [text])
                }
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--finish-sheet", "without --room")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--finish-sheet", "built-ins@island-1",
                ])
            }
        }

        /// `--built-in-sheet remove-all` opens Remove All… (decision 1888), and names nothing more.
        @Test func builtInSheetCanRemoveAll() throws {
            let start = ["app", "--fixture-house", "/tmp/h", "--room", "dining-cabinets", "--built-in-sheet"]
            #expect(try StudioLaunchOptions.parse(start + ["remove-all"]).builtInSheet?.action == .removeAll)
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(start + ["remove-all@island-1@run"])
            }
        }

        /// `--built-in-finish` writes the room, so it needs `--fixture-house`, never `--house` (decision 1378).
        @Test func builtInFinishNeedsTheFixtureHouse() throws {
            let finish = ["--room", "dining-cabinets", "--built-in-finish", "wallCabinet-1=#f2efe6"]
            let options = try StudioLaunchOptions.parse(
                ["app", "--fixture-house", "/tmp/h"] + finish + ["--built-in-finish", "island-1=#445566"])
            #expect(options.builtInFinishes.map(\.featureID) == ["wallCabinet-1", "island-1"])
            #expect(options.builtInFinishes.first?.finish.source == .hex)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--built-in-finish", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/made-up/house"] + finish)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--built-in-finish", "without --fixture-house"))
            {
                try StudioLaunchOptions.parse(["app"] + finish)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--built-in-finish", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h"] + finish.suffix(2))
            }
            for text in ["wallCabinet-1", "=#f2efe6", "wallCabinet-1=#f2ef", "wallCabinet-1=cream"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--built-in-finish", text)) {
                    try StudioLaunchOptions.parse(
                        ["app", "--fixture-house", "/tmp/h", "--room", "dining-cabinets", "--built-in-finish", text])
                }
            }
        }

        /// A feature the room does not have, or one the Built-ins group has no row for, is refused once the room is
        /// open (decision 1378).
        @Test func anUnknownFeatureIsAUsageError() throws {
            let room = try fixtureCatalog.room("dining-cabinets").validated()
            func parse(_ extra: [String]) throws -> StudioLaunchOptions {
                try StudioLaunchOptions.parse(
                    ["app", "--fixture-house", "/tmp/h", "--room", "dining-cabinets"] + extra)
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.invalidValue("--finish-sheet", "built-ins@baseCabinet-9")
            ) { try parse(["--finish-sheet", "built-ins@baseCabinet-9"]).checkFeatures(in: room) }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--built-in-finish", "sofa-1=#112233")) {
                try parse(["--built-in-finish", "sofa-1=#112233"]).checkFeatures(in: room)
            }
            // The island's every scope is the island alone.
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--finish-sheet", "built-ins@island-1@run")) {
                try parse(["--finish-sheet", "built-ins@island-1@run"]).checkFeatures(in: room)
            }
            try parse([
                "--finish-sheet", "built-ins@baseCabinet-1@run", "--built-in-finish", "island-1=#112233",
            ]).checkFeatures(in: room)
            try parse(["--finish-sheet", "walls@wall-1"]).checkFeatures(in: room)
        }

        /// `--find-built-ins` reads the plan of a room this launch added, so the plan is a made-up one, and
        /// `--accept-features` and `--check-feature` go with what they choose in (decision 1378).
        @Test func findBuiltInsNeedsAnImportedRoom() throws {
            typealias ParseError = StudioLaunchOptions.ParseError
            let house = ["app", "--fixture-house", "/tmp/h"]
            let added = house + ["--import", "/tmp/plan", "--add-found", "0=Made-up-Dining"]
            let find = ["--find-built-ins", "made-up-dining"]
            let options = try StudioLaunchOptions.parse(added + find + ["--check-feature", "mu-cab-1"])
            #expect(options.findBuiltIns == "made-up-dining" && options.checkFeatures == ["mu-cab-1"])
            #expect(throws: ParseError.conflicting("--find-built-ins", "without --import")) {
                try StudioLaunchOptions.parse(house + find)
            }
            #expect(throws: ParseError.conflicting("--find-built-ins", "without --add-found")) {
                try StudioLaunchOptions.parse(house + ["--import", "/tmp/plan"] + find)
            }
            #expect(throws: ParseError.invalidValue("--find-built-ins", "living-rect")) {
                try StudioLaunchOptions.parse(added + ["--find-built-ins", "living-rect"])
            }
            #expect(throws: ParseError.conflicting("--find-built-ins", "--update-from")) {
                try StudioLaunchOptions.parse(added + find + ["--update-from", "/tmp/after"])
            }
            #expect(throws: ParseError.conflicting("--find-built-ins", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/made-up/house"] + added.dropFirst(3) + find)
            }
            #expect(try StudioLaunchOptions.parse(added + ["--accept-features"]).acceptFeatures)
            #expect(throws: ParseError.conflicting("--accept-features", "without --add-found")) {
                try StudioLaunchOptions.parse(house + ["--import", "/tmp/plan", "--accept-features"])
            }
            #expect(throws: ParseError.conflicting("--check-feature", "without --update-from or --find-built-ins")) {
                try StudioLaunchOptions.parse(added + ["--check-feature", "mu-cab-1"])
            }
        }

        /// `--surface-page` stores a made-up tile when the sheet is saved, so it needs `--fixture-house`, never
        /// `--house` (decision 1192).
        @Test func surfacePageNeedsTheFixtureHouse() {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--surface-page", "--house")) {
                try StudioLaunchOptions.parse([
                    "app", "--house", "/made-up/house", "--room", "living-rect", "--finish-sheet", "floor",
                    "--surface-page", "/tmp/t.page.json",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--surface-page", "without --fixture-house")) {
                try StudioLaunchOptions.parse([
                    "app", "--room", "living-rect", "--finish-sheet", "floor", "--surface-page", "/tmp/t.page.json",
                ])
            }
        }

        @Test func anUnknownTiledFinishIsRefused() {
            for text in ["ceiling=tile", "floor=carpet", "floor", "walls=", "=planks", "floor=planks=tile"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--tiled-finish", text)) {
                    try StudioLaunchOptions.parse([
                        "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--tiled-finish", text,
                    ])
                }
            }
        }

        /// A launch that reads a surface page downloads its swatches from the made-up stand-in alone: every address it
        /// answers is on `images.example.com`, any other is refused, and a launch that reads none gets no transport
        /// (decision 1192).
        @MainActor
        @Test func theScriptedSurfaceFlagsReachNoRealAddress() async throws {
            let surface = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--finish-sheet", "walls",
                "--surface-page", "/tmp/w.page.json",
            ])
            let sent = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--listing-inbox", "/tmp/inbox",
                "--use-sent-page", "0",
            ])
            for options in [surface, sent] {
                let transport = try #require(StudioLaunch.scriptedSwatchTransport(for: options) as? StandInTransport)
                for address in SampleSurfaceImages.swatchAddresses.keys {
                    let url = try #require(URL(string: address))
                    #expect(url.scheme == "https" && url.host() == "images.example.com")
                    let response = try await transport.data(for: HTTPRequest(url: url))
                    #expect(response.status == 200 && !response.body.isEmpty)
                }
                let real = try #require(URL(string: "https://www.example.com/not-a-swatch.jpg"))
                await #expect(throws: TransportError.unreachable("not stubbed")) {
                    try await transport.data(for: HTTPRequest(url: real))
                }
            }
            let plain = try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--finish-sheet", "walls"])
            #expect(StudioLaunch.scriptedSwatchTransport(for: plain) == nil)
        }

        /// `--use-sent-page` uses a made-up inbox's page, so it needs `--listing-inbox`, and opens the sheet itself.
        @Test func useSentPageNeedsTheMadeUpInbox() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--listing-inbox", "/tmp/inbox",
                "--use-sent-page", "0",
            ])
            #expect(options.useSentPage == 0)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--use-sent-page", "without --listing-inbox")) {
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--use-sent-page", "0"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--use-sent-page", "--finish-sheet")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--listing-inbox", "/tmp/inbox",
                    "--use-sent-page", "0", "--finish-sheet", "walls",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--use-sent-page", "-1")) {
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--use-sent-page", "-1"])
            }
        }

        /// `--wall-image` and `--rug-image` (decision 829).
        @Test func imageFlagsParse() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--wall-image", "wall-2", "--rug-image",
                "rug-1",
            ])
            #expect(options.wallImage == "wall-2" && options.rugImage == "rug-1")
            #expect(
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--wall-image", "walls",
                ]).wallImage == "walls")
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--wall-image", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--wall-image", "walls"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--rug-image", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--rug-image", "rug-1"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--rug-image", "--compare-all")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--rug-image", "rug-1",
                    "--compare-all",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--wall-image")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--import", "/tmp/plan.xml", "--room", "living-rect",
                    "--wall-image", "walls",
                ])
            }
        }

        /// `--wall-image` and `--rug-image` store made-up images in the house and save a room answer or a piece, so
        /// each needs `--fixture-house`, never `--house`, as `--tiled-finish` does (decision 1200).
        @Test func imageFlagsNeedTheFixtureHouse() {
            for flag in [["--wall-image", "walls"], ["--rug-image", "rug-1"]] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "--house")) {
                    try StudioLaunchOptions.parse(["app", "--house", "/made-up/house", "--room", "living-rect"] + flag)
                }
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "without --fixture-house")) {
                    try StudioLaunchOptions.parse(["app", "--room", "living-rect"] + flag)
                }
            }
        }

        /// `--art-photo` and `--art-image` (decision 1200): each writes the made-up piece `made-up-art` into the house,
        /// so each needs `--fixture-house`, never `--house`.
        @Test func artPhotoNeedsTheFixtureHouse() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--art-photo", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--art-photo", "wall-art-1"])
            }
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--art-photo", "wall-art-1",
            ])
            #expect(options.artPhoto == "wall-art-1" && options.artImage == nil)
        }

        @Test func artImageIsRefusedWithHouse() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--art-image", "--house")) {
                try StudioLaunchOptions.parse([
                    "app", "--house", "/made-up/house", "--room", "living-rect", "--art-image", "wall-art-1",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--art-photo", "--house")) {
                try StudioLaunchOptions.parse([
                    "app", "--house", "/made-up/house", "--room", "living-rect", "--art-photo", "wall-art-1",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--art-image", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app", "--room", "living-rect", "--art-image", "wall-art-1"])
            }
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--art-image", "wall-art-1",
            ])
            #expect(options.artImage == "wall-art-1" && options.artPhoto == nil)
        }

        @Test func artFlagsNeedARoom() {
            for flag in ["--art-photo", "--art-image"] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag, "without --room")) {
                    try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", flag, "wall-art-1"])
                }
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--art-photo", "--art-image")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--art-photo", "wall-art-1",
                    "--art-image", "wall-art-1",
                ])
            }
        }

        @Test func artFlagsAreRefusedWithCompareAll() {
            for flag in ["--art-photo", "--art-image"] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag, "--compare-all")) {
                    try StudioLaunchOptions.parse([
                        "app", "--fixture-house", "/tmp/h", "--room", "living-rect", flag, "wall-art-1",
                        "--compare-all",
                    ])
                }
                #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", flag)) {
                    try StudioLaunchOptions.parse([
                        "app", "--fixture-house", "/tmp/h", "--import", "/tmp/plan.xml", "--room", "living-rect", flag,
                        "wall-art-1",
                    ])
                }
            }
        }

        @Test func sampleImagesAreDrawnNotRead() throws {
            for (data, width, height) in [
                (
                    SampleSurfaceImages.wallpaper(), SampleSurfaceImages.wallpaperSize.width,
                    SampleSurfaceImages.wallpaperSize.height
                ),
                (SampleSurfaceImages.rug(), SampleSurfaceImages.rugSize.width, SampleSurfaceImages.rugSize.height),
            ] {
                #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
                let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
                #expect(image.width == width && image.height == height)
            }
            #expect(SampleSurfaceImages.rug() == SampleSurfaceImages.rug())
        }

        @Test func parsesHideSidebar() throws {
            #expect(try StudioLaunchOptions.parse(["app", "--hide-sidebar"]).hidesSidebar)
            #expect(try !StudioLaunchOptions.parse(["app"]).hidesSidebar)
            #expect(
                try StudioLaunchOptions.parse(["app", "--reshow-sidebar", "--screenshot", "/tmp/shot.png"])
                    .reshowsSidebar)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--reshow-sidebar", "without --screenshot")) {
                try StudioLaunchOptions.parse(["app", "--reshow-sidebar"])
            }
            #expect(try StudioLaunchOptions.parse(["app", "--rename-house"]).renameHouse)
            #expect(try !StudioLaunchOptions.parse(["app"]).renameHouse)
            #expect(try StudioLaunchOptions.parse(["app", "--improve"]).improve)
        }

        @Test func parsesWindowSize() throws {
            #expect(
                try StudioLaunchOptions.parse(["app", "--window-size", "2200x1300", "--screenshot", "/tmp/shot.png"])
                    .windowSize == WindowSize(width: 2200, height: 1300))
            #expect(try StudioLaunchOptions.parse(["app"]).windowSize == nil)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--window-size", "without --screenshot")) {
                try StudioLaunchOptions.parse(["app", "--window-size", "1200x800"])
            }
            for text in ["1200", "800x1200x3", "big x 800", "640x480"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--window-size", text)) {
                    try StudioLaunchOptions.parse(["app", "--window-size", text, "--screenshot", "/tmp/shot.png"])
                }
            }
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
            #expect(
                try StudioLaunchOptions.parse(["app", "--delete-piece", "harbor-sofa"]).deletePiece == "harbor-sofa")
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--delete-piece")) {
                try StudioLaunchOptions.parse(["app", "--import", "/tmp/plan.xml", "--delete-piece", "harbor-sofa"])
            }
            #expect(try StudioLaunchOptions.parse(["app", "--delete-room", "living-rect"]).deleteRoom == "living-rect")
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import", "--delete-room")) {
                try StudioLaunchOptions.parse(["app", "--import", "/tmp/plan.xml", "--delete-room", "living-rect"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--delete-room", "--delete-piece")) {
                try StudioLaunchOptions.parse(["app", "--delete-room", "living-rect", "--delete-piece", "harbor-sofa"])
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

        @Test func parsesTheImportOptions() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--import", "/tmp/plan", "--add-found", "0=Made-up-Living",
                "--answer-row", "door-1", "--preview-swing", "hinged,right,in",
            ])
            #expect(options.importPath == URL(fileURLWithPath: "/tmp/plan"))
            #expect(options.addFound == [.init(index: 0, name: "Made-up-Living")])
            #expect(options.answerRow == "door-1")
            #expect(options.previewSwing == DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward))
            let selecting = try StudioLaunchOptions.parse([
                "app", "--house", "/tmp/h", "--import", "/tmp/plan", "--select-found", "4", "--room", "living-rect",
            ])
            #expect(selecting.selectFound == 4 && selecting.room == "living-rect" && !selecting.addSheet)
            #expect(
                try StudioLaunchOptions.parse([
                    "app", "--house", "/tmp/h", "--import", "/tmp/plan", "--select-found", "2", "--add-sheet",
                ])
                .addSheet)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--add-sheet", "without --select-found")) {
                try StudioLaunchOptions.parse(["app", "--house", "/tmp/h", "--import", "/tmp/plan", "--add-sheet"])
            }
            let furniture = try StudioLaunchOptions.parse([
                "app", "--house", "/tmp/h", "--import", "/tmp/plan", "--add-furniture",
            ])
            #expect(furniture.addFurniture && !furniture.selectFurniture)
            #expect(
                try StudioLaunchOptions.parse([
                    "app", "--house", "/tmp/h", "--import", "/tmp/plan", "--select-furniture",
                ])
                .selectFurniture)
            let annotating = try StudioLaunchOptions.parse([
                "app", "--house", "/tmp/h", "--annotate", "living-rect", "--answer-row", "ceilingHeight",
            ])
            #expect(annotating.annotate == "living-rect")
            #expect(StudioLaunchOptions.swing("pocket") == DoorSwing(style: .pocket))
            #expect(StudioLaunchOptions.swing("hinged,up,in") == nil)
            #expect(
                StudioLaunchOptions.swing("hinged,pair,out")
                    == DoorSwing(style: .hinged, direction: .outward, leaves: .pair))
            #expect(StudioLaunchOptions.swing("bifold,pair") == DoorSwing(style: .bifold, leaves: .pair))
            #expect(StudioLaunchOptions.swing("hinged,pair") == nil)
        }

        /// `--closet-sheet` (decision 1441).
        @Test func closetSheetNeedsTheFixtureHouseAndNoOtherSheet() throws {
            let fixture = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect"]
            for (text, sheet) in [
                ("add@wall-2", ClosetSheetLaunch(.add, target: "wall-2")), ("add", ClosetSheetLaunch(.add)),
                ("add@closetDoor-1", ClosetSheetLaunch(.add, target: "closetDoor-1")),
                ("closet-1", ClosetSheetLaunch(.change("closet-1"))),
            ] {
                #expect(try StudioLaunchOptions.parse(fixture + ["--closet-sheet", text]).closetSheet == sheet)
            }
            for bad in ["", "add@", "@wall-2", "closet-1@wall-2"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--closet-sheet", bad)) {
                    try StudioLaunchOptions.parse(fixture + ["--closet-sheet", bad])
                }
            }
            let closetSheet = ["--closet-sheet", "add"]
            for (arguments, other) in [
                (["app", "--room", "living-rect"], "without --fixture-house"),
                (["app", "--house", "/tmp/h", "--room", "living-rect"], "--house"),
                (["app", "--fixture-house", "/tmp/h"], "without --room"),
                (fixture + ["--finish-sheet", "floor"], "--finish-sheet"),
                (fixture + ["--covering-sheet", "window-1"], "--covering-sheet"),
                (fixture + ["--attach-room", "closet"], "--attach-room"),
                (fixture + ["--compare-all"], "--compare-all"),
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting("--closet-sheet", other)) {
                    try StudioLaunchOptions.parse(arguments + closetSheet)
                }
            }
        }

        /// `--built-in-sheet` (decision 1734).
        @Test func builtInSheetNeedsTheFixtureHouseAndABuiltInOfTheRoom() throws {
            let fixture = ["app", "--fixture-house", "/tmp/h", "--room", "dining-cabinets", "--built-in-sheet"]
            let room = try fixtureCatalog.room("dining-cabinets")
            for (text, action) in [
                ("add", BuiltInSheetLaunch.Action.add(.baseCabinet, closetID: nil)),
                ("add@island", .add(.island, closetID: nil)),
                ("baseCabinet-2", .change("baseCabinet-2", .feature)),
                ("baseCabinet-1@run", .change("baseCabinet-1", .run)),
            ] {
                let options = try StudioLaunchOptions.parse(fixture + [text])
                #expect(options.builtInSheet?.action == action)
                try options.checkFeatures(in: room)
            }
            for bad in ["", "add@", "add@sofa", "island-1@allCabinetry", "island-1@wide"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--built-in-sheet", bad)) {
                    try StudioLaunchOptions.parse(fixture + [bad])
                }
            }
            for missing in ["baseCabinet-9", "island-1@run"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--built-in-sheet", missing)) {
                    try StudioLaunchOptions.parse(fixture + [missing]).checkFeatures(in: room)
                }
            }
            // One in a closet, or added to it (decision 1814).
            let closets = try fixtureCatalog.room("bedroom-closet-shelves").validated()
            for (text, action) in [
                ("add@shelving@closet-2", BuiltInSheetLaunch.Action.add(.shelving, closetID: "closet-2")),
                ("shelving-2@kindInRun", .change("shelving-2", .kindInRun)),
            ] {
                let options = try StudioLaunchOptions.parse(fixture + [text])
                #expect(options.builtInSheet?.action == action)
                try options.checkFeatures(in: closets)
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--built-in-sheet", text)) {
                    try options.checkFeatures(in: room)
                }
            }
            for bad in ["add@shelving@", "shelving-2@run@closet-2", "add@@closet-2"] {
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--built-in-sheet", bad)) {
                    try StudioLaunchOptions.parse(fixture + [bad])
                }
            }
            for (arguments, other) in [
                (["app", "--room", "dining-cabinets", "--built-in-sheet"], "without --fixture-house"),
                (["app", "--fixture-house", "/tmp/h", "--built-in-sheet"], "without --room"),
                (["app", "--closet-sheet", "add"] + fixture.dropFirst(), "--closet-sheet"),
                (["app", "--finish-sheet", "floor"] + fixture.dropFirst(), "--finish-sheet"),
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.self, "\(other)") {
                    try StudioLaunchOptions.parse(arguments + ["add"])
                }
            }
        }

        /// `--closet-sheet` beside the built-ins' options: one sheet to a launch, and a finish saved before it opens.
        @Test func closetSheetAndTheBuiltInsOptions() throws {
            let start = [
                "app", "--fixture-house", "/tmp/h", "--room", "dining-cabinets", "--closet-sheet", "add@wall-4",
            ]
            let options = try StudioLaunchOptions.parse(start + ["--built-in-finish", "island-1=#445566"])
            #expect(options.closetSheet == ClosetSheetLaunch(.add, target: "wall-4"))
            #expect(options.builtInFinishes.map(\.featureID) == ["island-1"])
            let importing = ["--import", "/tmp/plan", "--add-found", "0=Made-up-Dining"]
            for (arguments, other) in [
                (["--finish-sheet", "built-ins@baseCabinet-1"], "--finish-sheet"),
                (importing + ["--find-built-ins", "made-up-dining"], "--import"),
                (importing + ["--accept-features"], "--import"),
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting("--closet-sheet", other)) {
                    try StudioLaunchOptions.parse(start + arguments)
                }
            }
        }

        /// `--ask-removal` and `--show-closets` open one question and one popover (decision 1819).
        @Test func theQuestionsNeedWhatTheyAskAbout() throws {
            let room = ["app", "--fixture-house", "/tmp/h", "--room", "bedroom-closet-shelves"]
            func question(_ arguments: [String]) throws -> LaunchQuestion? {
                try StudioLaunchOptions.parse(room + arguments).launchQuestion
            }
            #expect(try question([]) == nil)
            #expect(try question(["--built-in-sheet", "shelving-2", "--ask-removal"]) == .removal)
            #expect(try question(["--show-closets"]) == .closets)
            let checklist = ["app", "--fixture-house", "/tmp/h", "--annotate", "bedroom-closet-shelves"]
            let asking = try StudioLaunchOptions.parse(
                checklist + ["--answer-row", "closet-closet-1", "--ask-removal"])
            #expect(asking.launchQuestion == .removal)
            for refused in [
                room + ["--ask-removal"], room + ["--built-in-sheet", "add", "--ask-removal"],
                room + ["--show-closets", "--compare-all"], ["app", "--show-closets"],
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.self, "\(refused)") {
                    try StudioLaunchOptions.parse(refused)
                }
            }
        }

        /// The closet options write rooms, so each needs a fixture house (decision 1325).
        @Test func theClosetFlagsNeedAFixtureHouse() throws {
            let fixture = ["app", "--fixture-house", "/tmp/h"]
            let importing = ["--import", "/tmp/plan"]
            let adding = try StudioLaunchOptions.parse(
                fixture + importing + [
                    "--add-found", "2=Made-up-Hall", "--no-closets", "--attach-found", "3=made-up-hall",
                ])
            #expect(adding.noClosets)
            #expect(adding.attachFound == .init(index: 3, name: "made-up-hall"))
            #expect(try StudioLaunchOptions.parse(fixture + ["--attach-room", "closet"]).attachRoom == "closet")
            let attaching = try StudioLaunchOptions.parse(
                fixture + importing + [
                    "--add-found", "2=Made-up-Hall", "--add-found", "3=Made-up-Closet", "--no-closets",
                    "--attach-room", "made-up-closet",
                ])
            #expect(attaching.addFound.map(\.index) == [2, 3] && attaching.attachRoom == "made-up-closet")
            let flags = [
                importing + ["--add-found", "2=Made-up-Hall", "--no-closets"],
                importing + ["--attach-found", "3=made-up-hall"], ["--attach-room", "closet"],
            ]
            for flag in flags {
                for house in [[], ["--house", "/tmp/h"]] {
                    #expect(throws: StudioLaunchOptions.ParseError.self, "\(house + flag)") {
                        try StudioLaunchOptions.parse(["app"] + house + flag)
                    }
                }
            }
            for refused in [
                ["--no-closets"], ["--attach-found", "3=hall"], importing + ["--attach-found", "hall"],
                importing + ["--attach-room", "closet"], ["--attach-room", "closet", "--delete-room", "closet"],
                importing + ["--attach-found", "3=hall", "--select-found", "1"],
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.self, "\(refused)") {
                    try StudioLaunchOptions.parse(fixture + refused)
                }
            }
        }

        @Test func refusesImportConflicts() {
            func refuses(_ arguments: [String]) {
                #expect(throws: StudioLaunchOptions.ParseError.self, "\(arguments)") {
                    try StudioLaunchOptions.parse(["app", "--house", "/tmp/h"] + arguments)
                }
            }
            refuses(["--import", "/tmp/p", "--annotate", "living-rect"])
            refuses(["--import", "/tmp/p", "--compare-all"])
            refuses(["--import", "/tmp/p", "--style-gallery"])
            refuses(["--import", "/tmp/p", "--move", "a@1,1"])
            refuses(["--annotate", "living-rect", "--improve"])
            refuses(["--annotate", "living-rect", "--room", "living-rect"])
            refuses(["--annotate", "living-rect", "--layout", "good"])
            refuses(["--select-found", "1"])
            refuses(["--add-found", "0=Name"])
            refuses(["--answer-row", "door-1"])
            refuses(["--annotate", "living-rect", "--preview-swing", "pocket"])
            refuses(["--import", "/tmp/p", "--select-found", "1", "--add-found", "0=Name"])
            refuses(["--import", "/tmp/p", "--add-found", "zero=Name"])
            refuses(["--select-furniture"])
            refuses(["--add-furniture"])
            refuses(["--import", "/tmp/p", "--select-furniture", "--add-furniture"])
            refuses(["--import", "/tmp/p", "--select-furniture", "--select-found", "1"])
            refuses(["--import", "/tmp/p", "--add-furniture", "--add-found", "0=Name"])
        }

        /// `--import` and `--annotate` with no house named open the owner's house, as a plain launch does (decision
        /// 403); the data directory here is made up, so nothing is read or made.
        @Test func importAndAnnotateWithNoHouseOpenTheStandardHouse() throws {
            let environment = ["ATELIER_DATA_DIR": "/made-up/data"]
            let standard = StudioLaunchOptions.HouseSource.standard(URL(fileURLWithPath: "/made-up/data/house"))
            let importing = try StudioLaunchOptions.parse(["app", "--import", "/tmp/p"])
            #expect(importing.houseSource(environment: environment) == standard)
            let annotating = try StudioLaunchOptions.parse([
                "app", "--annotate", "living-rect", "--answer-row", "door-1",
            ])
            #expect(annotating.houseSource(environment: environment) == standard)
            #expect(try StudioLaunchOptions.parse(["app"]).houseSource(environment: environment) == standard)
            let named = try StudioLaunchOptions.parse(["app", "--house", "/tmp/h", "--import", "/tmp/p"])
            #expect(named.houseSource(environment: environment) == .existing(URL(fileURLWithPath: "/tmp/h")))
            let fixture = try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--annotate", "a"])
            #expect(fixture.houseSource(environment: environment) == .fixture(URL(fileURLWithPath: "/tmp/h")))
        }

        /// A launch that names a house or takes a screenshot never reads the house folder chosen on this Mac
        /// (decision 751); a defaults suite of the test's own holds the made-up choice.
        @Test func screenshotLaunchNeverReadsTheChosenFolder() throws {
            let (location, _, cleanup) = try madeUpLocation()
            defer { cleanup() }
            let environment = ["ATELIER_DATA_DIR": "/made-up/data"]
            let standard = StudioLaunchOptions.HouseSource.standard(URL(fileURLWithPath: "/made-up/data/house"))
            let shot = try StudioLaunchOptions.parse(["app", "--screenshot", "/tmp/s.png"])
            #expect(shot.houseSource(environment: environment, location: location) == standard)
            let named = try StudioLaunchOptions.parse(["app", "--house", "/tmp/h"])
            #expect(
                named.houseSource(environment: environment, location: location)
                    == .existing(URL(fileURLWithPath: "/tmp/h")))
            let fixture = try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h"])
            #expect(
                fixture.houseSource(environment: environment, location: location)
                    == .fixture(URL(fileURLWithPath: "/tmp/h")))
            #expect(!shot.readsHouseLocation && !named.readsHouseLocation && !fixture.readsHouseLocation)
        }

        @Test func chosenFolderComesAfterHouseOptions() throws {
            let (location, folder, cleanup) = try madeUpLocation()
            defer { cleanup() }
            let environment = ["ATELIER_DATA_DIR": "/made-up/data"]
            let plain = try StudioLaunchOptions.parse(["app"])
            #expect(plain.readsHouseLocation)
            guard case .chosen(let url) = plain.houseSource(environment: environment, location: location) else {
                Issue.record("not the chosen folder")
                return
            }
            #expect(url.resolvingSymlinksInPath() == folder.resolvingSymlinksInPath())
            // With nothing chosen, the standard house.
            location.clear()
            #expect(
                plain.houseSource(environment: environment, location: location)
                    == .standard(URL(fileURLWithPath: "/made-up/data/house")))
        }

        /// A chosen folder that is gone is reported as unavailable, never quietly replaced by the house on this Mac
        /// (the review's I2).
        @Test func aChosenFolderThatIsGoneIsUnavailable() throws {
            let (location, folder, cleanup) = try madeUpLocation()
            defer { cleanup() }
            try FileManager.default.removeItem(at: folder)
            let plain = try StudioLaunchOptions.parse(["app"])
            #expect(
                plain.houseSource(environment: ["ATELIER_DATA_DIR": "/made-up/data"], location: location)
                    == .unavailable)
        }

        /// A house location in a defaults suite of its own, holding a temporary folder; the closure removes both.
        private func madeUpLocation() throws -> (HouseLocation, URL, () -> Void) {
            let suite = "StudioLaunchOptionsTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let location = HouseLocation(defaults: defaults)
            try location.choose(folder)
            return (
                location, folder,
                {
                    defaults.removePersistentDomain(forName: suite)
                    try? FileManager.default.removeItem(at: folder)
                }
            )
        }

        @Test func aMissingHouseNamesBothOptions() {
            #expect(
                StudioLaunchOptions.ParseError.missingHouse("--send-to-vision-pro").description
                    == "'--send-to-vision-pro' needs '--house' or '--fixture-house'.")
        }

        @Test func parsesTheDesignerOptions() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json", "--design", "--design-brief",
                "Movies.", "--design-styles", "japandi,none", "--design-method", "direct", "--now",
                "2026-12-05T22:32:00Z",
            ])
            #expect(options.design)
            #expect(options.designScript == URL(fileURLWithPath: "/tmp/s.json"))
            #expect(options.designBrief == "Movies.")
            #expect(options.designStyles == ["japandi", nil])
            #expect(options.designMethod == .direct)
            #expect(options.now == ISO8601DateFormatter().date(from: "2026-12-05T22:32:00Z"))
            let sheet = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json", "--designer-sheet",
            ])
            #expect(sheet.designerSheet)
        }

        @Test func anInterviewNeedsTheDesignerSheet() throws {
            let script = ["app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json"]
            let options = try StudioLaunchOptions.parse(script + ["--designer-sheet", "--interview", "looks"])
            #expect(options.interview == .looks)
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--interview", "without --designer-sheet")
            ) { try StudioLaunchOptions.parse(script + ["--interview", "open"]) }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--interview", "all")) {
                try StudioLaunchOptions.parse(script + ["--designer-sheet", "--interview", "all"])
            }
        }

        @Test func theDesignerOptionsNeedTheScript() throws {
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--design", "without --design-script")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--design"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--designer-sheet", "without --design-script")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--designer-sheet"])
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting(
                    "--now", "without --design-script, --listing-inbox, --import or --ignore-finding")
            ) {
                try StudioLaunchOptions.parse(["app", "--now", "2026-12-05T22:32:00Z"])
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting(
                    "--design-brief", "without --design or --designer-sheet")
            ) {
                try StudioLaunchOptions.parse(["app", "--design-brief", "Movies."])
            }
        }

        @Test func aDesignScriptNeedsAFixtureHouse() throws {
            for arguments in [
                ["app", "--house", "/made-up/house", "--design-script", "/tmp/s.json", "--design"],
                ["app", "--design-script", "/tmp/s.json"],
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.designScriptNeedsFixtureHouse) {
                    try StudioLaunchOptions.parse(arguments)
                }
            }
            #expect(
                StudioLaunchOptions.ParseError.designScriptNeedsFixtureHouse.description.contains("--fixture-house"))
            _ = try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json"])
        }

        // MARK: The designer conversation (decision 1218)

        /// The script adds made-up pieces to the house it opens, and `--lock` saves a layout, so each needs the fixture
        /// house.
        @Test func conversationScriptNeedsTheFixtureHouse() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--conversation-script", "/tmp/c.json",
                "--lock", "sofa-1",
            ])
            #expect(options.conversationScript == URL(fileURLWithPath: "/tmp/c.json"))
            #expect(options.lock == "sofa-1")
            for flag in [["--conversation-script", "/tmp/c.json"], ["--lock", "sofa-1"]] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "without --fixture-house")) {
                    try StudioLaunchOptions.parse(["app", "--room", "living-rect"] + flag)
                }
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "--house")) {
                    try StudioLaunchOptions.parse(["app", "--house", "/tmp/h", "--room", "living-rect"] + flag)
                }
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--lock", "without --room")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--lock", "sofa-1"])
            }
        }

        @Test func askNeedsAConversationScript() throws {
            let room = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect"]
            let script = ["--conversation-script", "/tmp/c.json"]
            let options = try StudioLaunchOptions.parse(room + script + ["--ask", "One made-up", "--ask", "Another"])
            #expect(options.asks == ["One made-up", "Another"])
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--ask", "without --conversation-script")) {
                try StudioLaunchOptions.parse(room + ["--ask", "One made-up"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--ask", "without --room")) {
                try StudioLaunchOptions.parse(
                    ["app", "--fixture-house", "/tmp/h"] + script + ["--ask", "One made-up"])
            }
            // Each holds the field, so the request would never be asked.
            for other in [["--compare-all"], ["--improve"], ["--edit-piece", "grand-sofa"], ["--style-gallery"]] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting("--ask", other[0])) {
                    try StudioLaunchOptions.parse(room + script + ["--ask", "One made-up"] + other)
                }
            }
        }

        @Test func keepProposalNeedsAsk() throws {
            let script = [
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--conversation-script", "/tmp/c.json",
            ]
            let kept = try StudioLaunchOptions.parse(script + ["--ask", "One made-up", "--keep-proposal", "2"])
            #expect(kept.keepProposal == 2)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--keep-proposal", "without --ask")) {
                try StudioLaunchOptions.parse(script + ["--keep-proposal", "1"])
            }
            // Proposals are counted from 1.
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--keep-proposal", "0")) {
                try StudioLaunchOptions.parse(script + ["--ask", "One made-up", "--keep-proposal", "0"])
            }
        }

        /// The launch's parser replays the checked-in script under the made-up model's name and never asks the app's own,
        /// which only a plain launch takes; no other launch from the command line has one.
        @MainActor
        @Test func theScriptedParserMakesNoModel() async throws {
            struct LiveParser: EditParsing {
                var choices: [String] { ["live"] }
                func chain(chosen: String?) -> [String] { choices }
                func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
                    Issue.record("The app's own parser was asked.")
                    return EditParseResult(parsed: nil, modelName: nil, attempts: [], failure: "asked")
                }
            }
            let url = repoRoot.appending(path: "Fixtures/studio/conversation-script.json")
            let house = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect"]
            let options = try StudioLaunchOptions.parse(house + ["--conversation-script", url.path])
            let parser = try #require(try StudioLaunch.editParser(for: options, live: LiveParser()))
            #expect(parser is ScriptedEditParser)
            #expect(parser.chain(chosen: nil) == [ScriptedDesignService.modelName])
            let catalog = try FixtureCatalog()
            let request = EditParseRequest(
                room: try PreparedRoom(catalog.room("living-rect")),
                layout: try catalog.layout(room: "living-rect", variant: "good"), selectedItemID: nil, profiles: [],
                housePieces: [], turns: [], words: "Move the sofa left a foot")
            let result = await parser.parse(request, chosen: nil)
            #expect(result.parsed == .edits([.move(itemID: "sofa-1", direction: .left, distance: 0.3048)], dropped: []))
            #expect(result.modelName == ScriptedDesignService.modelName)

            #expect(try StudioLaunch.editParser(for: StudioLaunchOptions.parse(house), live: LiveParser()) == nil)
            #expect(try StudioLaunch.editParser(for: StudioLaunchOptions(), live: LiveParser()) is LiveParser)
        }

        @Test func theDesignerOptionsConflictWithOtherModes() throws {
            let script = ["app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json"]
            for (flag, extra) in [
                ("--compare-all", [String]()), ("--improve", []), ("--style-gallery", []), ("--import", ["/tmp/p"]),
                ("--edit-piece", ["grand-sofa"]),
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting("--design", flag)) {
                    try StudioLaunchOptions.parse(script + ["--design", flag] + extra)
                }
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--design", "--designer-sheet")) {
                try StudioLaunchOptions.parse(script + ["--design", "--designer-sheet"])
            }
        }

        // MARK: The appearance boxes (decision 1273)

        private static let scripted = ["app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json"]

        /// Only the Designer sheet has the Suggest box, so a critique refuses the flag rather than ignore it.
        @Test func suggestFinishesNeedsADesignerLaunch() throws {
            for mode in ["--designer-sheet", "--design"] {
                #expect(try StudioLaunchOptions.parse(Self.scripted + [mode, "--suggest-finishes"]).suggestFinishes)
                #expect(try !StudioLaunchOptions.parse(Self.scripted + [mode]).suggestFinishes)
            }
            let refusal = StudioLaunchOptions.ParseError.conflicting(
                "--suggest-finishes", "without --design or --designer-sheet")
            for arguments in [[], ["--critique", "good,no-lamps"]] {
                #expect(throws: refusal) {
                    try StudioLaunchOptions.parse(Self.scripted + arguments + ["--suggest-finishes"])
                }
            }
        }

        /// Suggesting finishes sends the room's appearance whatever the Consider box says, so off would say nothing.
        @Test func suggestFinishesRefusesConsiderAppearanceOff() throws {
            for mode in ["--designer-sheet", "--design"] {
                let launch = Self.scripted + [mode, "--suggest-finishes", "--consider-appearance"]
                #expect(
                    throws: StudioLaunchOptions.ParseError.conflicting(
                        "--consider-appearance off", "--suggest-finishes")
                ) {
                    try StudioLaunchOptions.parse(launch + ["off"])
                }
                #expect(try StudioLaunchOptions.parse(launch + ["on"]).considerAppearance == true)
            }
        }

        @Test func considerAppearanceParsesOnAndOff() throws {
            for mode in [["--designer-sheet"], ["--design"], ["--critique", "good,no-lamps"]] {
                let launch = Self.scripted + mode
                #expect(try StudioLaunchOptions.parse(launch).considerAppearance == nil)
                for (text, value) in [("on", true), ("off", false)] {
                    let options = try StudioLaunchOptions.parse(launch + ["--consider-appearance", text])
                    #expect(options.considerAppearance == value)
                }
                #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--consider-appearance", "yes")) {
                    try StudioLaunchOptions.parse(launch + ["--consider-appearance", "yes"])
                }
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting(
                    "--consider-appearance", "without --design, --designer-sheet or --critique")
            ) {
                try StudioLaunchOptions.parse(Self.scripted + ["--consider-appearance", "on"])
            }
        }

        /// A launch shows one sheet: a designer's mode and the finish sheet do not go together, while made-up finishes, a
        /// built-in's among them, are saved before the run (decisions 1273 and 1378).
        @Test func aDesignersModeExcludesTheFinishSheet() throws {
            let start = Self.scripted + ["--room", "dining-cabinets"]
            let finish = ["--built-in-finish", "island-1=#445566"]
            for mode in [["--designer-sheet"], ["--design"], ["--critique", "good,no-lamps", "--critique-sheet"]] {
                let name = mode[0]
                for sheet in ["built-ins@baseCabinet-1", "walls"] {
                    #expect(throws: StudioLaunchOptions.ParseError.conflicting(name, "--finish-sheet")) {
                        try StudioLaunchOptions.parse(start + mode + ["--finish-sheet", sheet])
                    }
                }
                let options = try StudioLaunchOptions.parse(start + mode + finish)
                #expect(options.builtInFinishes.map(\.featureID) == ["island-1"])
            }
        }

        /// A sent page used as a surface's image opens the finish sheet, so it goes with a designer's mode no more than
        /// `--finish-sheet` does.
        @Test func aDesignersModeExcludesASentPage() throws {
            let sent = ["--room", "living-rect", "--listing-inbox", "/tmp/made-up-inbox", "--use-sent-page", "0"]
            #expect(try StudioLaunchOptions.parse(Self.scripted + sent).useSentPage == 0)
            for mode in [["--designer-sheet"], ["--design"], ["--critique", "good,no-lamps"]] {
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(mode[0], "--use-sent-page")) {
                    try StudioLaunchOptions.parse(Self.scripted + mode + sent)
                }
            }
        }

        /// A critique may end in Compare All, whose line speaks of it (decision 1648); a sheet over the table may not, and
        /// nor may a designer run.
        @Test func aCritiqueMayEndInCompareAll() throws {
            let critique = Self.scripted + ["--critique", "good,no-lamps"]
            #expect(try StudioLaunchOptions.parse(critique + ["--compare-all"]).compareAll)
            for more in [
                critique + ["--critique-result"], critique + ["--critique-sheet"], Self.scripted + ["--design"],
            ] {
                let name = more.contains("--design") ? "--design" : "--critique"
                #expect(throws: StudioLaunchOptions.ParseError.conflicting(name, "--compare-all")) {
                    try StudioLaunchOptions.parse(more + ["--compare-all"])
                }
            }
        }

        /// `--critique-sheet` leaves the sheet open in place of starting the critique, so it has no result to show.
        @Test func critiqueSheetNeedsACritiqueAndHasNoResult() throws {
            let critique = Self.scripted + ["--critique", "good,no-lamps"]
            #expect(try StudioLaunchOptions.parse(critique + ["--critique-sheet"]).critiqueSheet)
            #expect(try !StudioLaunchOptions.parse(critique).critiqueSheet)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--critique-sheet", "without --critique")) {
                try StudioLaunchOptions.parse(Self.scripted + ["--critique-sheet"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--critique-sheet", "--critique-result")) {
                try StudioLaunchOptions.parse(critique + ["--critique-sheet", "--critique-result"])
            }
        }

        @Test func showDesignedNeedsADesign() throws {
            #expect(try StudioLaunchOptions.parse(Self.scripted + ["--design", "--show-designed"]).showDesigned)
            #expect(try !StudioLaunchOptions.parse(Self.scripted + ["--design"]).showDesigned)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--show-designed", "without --design")) {
                try StudioLaunchOptions.parse(Self.scripted + ["--designer-sheet", "--show-designed"])
            }
        }

        @Test func parsesACritique() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json", "--critique",
                "good,no-lamps,style-japandi", "--critique-result",
            ])
            #expect(options.critique == ["good", "no-lamps", "style-japandi"])
            #expect(options.critiqueResult)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--critique", "without --design-script")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--critique", "good,no-lamps"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--critique", "good")) {
                try StudioLaunchOptions.parse([
                    "app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json", "--critique", "good",
                ])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--critique-result", "without --critique")) {
                try StudioLaunchOptions.parse(["app", "--critique-result"])
            }
        }

        @Test func launchOptionsParseTheSendFlags() throws {
            let house = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            for mode in StandInSpatialPreview.Mode.allCases {
                let options = try StudioLaunchOptions.parse(
                    house + ["--send-to-vision-pro", "--spatial-preview", mode.rawValue])
                #expect(options.sendToVisionPro)
                #expect(options.spatialPreview == mode)
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--spatial-preview", "nearby")) {
                try StudioLaunchOptions.parse(house + ["--send-to-vision-pro", "--spatial-preview", "nearby"])
            }
            // Each needs the other, so no launch from the command line reaches a real headset (decision 393).
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--spatial-preview", "without --send-to-vision-pro")
            ) {
                try StudioLaunchOptions.parse(house + ["--spatial-preview", "none"])
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting(
                    "--send-to-vision-pro", "without --spatial-preview or --anchored-viewer")
            ) {
                try StudioLaunchOptions.parse(house + ["--send-to-vision-pro"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--send-to-vision-pro", "--compare-all")) {
                try StudioLaunchOptions.parse(
                    house + ["--send-to-vision-pro", "--spatial-preview", "none", "--compare-all"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.missingHouse("--send-to-vision-pro")) {
                try StudioLaunchOptions.parse(["app", "--send-to-vision-pro", "--spatial-preview", "none"])
            }
        }

        @Test func anchoredViewerParses() throws {
            let house = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            for mode in StandInAnchoredViewer.Mode.allCases {
                let options = try StudioLaunchOptions.parse(
                    house + ["--send-to-vision-pro", "--anchored-viewer", mode.rawValue])
                #expect(options.anchoredViewer == mode)
                #expect(options.spatialPreview == nil)
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--anchored-viewer", "nearby")) {
                try StudioLaunchOptions.parse(house + ["--send-to-vision-pro", "--anchored-viewer", "nearby"])
            }
        }

        /// `--send-to-vision-pro` needs exactly one made-up headset (decision 527).
        @Test func sendNeedsExactlyOneHeadset() throws {
            let house = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting(
                    "--send-to-vision-pro", "without --spatial-preview or --anchored-viewer")
            ) {
                try StudioLaunchOptions.parse(house + ["--send-to-vision-pro"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--spatial-preview", "--anchored-viewer")) {
                try StudioLaunchOptions.parse(
                    house + ["--send-to-vision-pro", "--spatial-preview", "none", "--anchored-viewer", "paired"])
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--anchored-viewer", "without --send-to-vision-pro")
            ) {
                try StudioLaunchOptions.parse(house + ["--anchored-viewer", "paired"])
            }
        }

        @Test func dismissSendNeedsAnAnchoredSend() throws {
            let house = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            let options = try StudioLaunchOptions.parse(
                house + ["--send-to-vision-pro", "--anchored-viewer", "paired", "--dismiss-send"])
            #expect(options.dismissSend)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--dismiss-send", "without --anchored-viewer")) {
                try StudioLaunchOptions.parse(
                    house + ["--send-to-vision-pro", "--spatial-preview", "none", "--dismiss-send"])
            }
        }

        @Test func aChangeIsSaidOnlyByAMadeUpHeadsetToAMadeUpParser() throws {
            let send = [
                "app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good",
                "--send-to-vision-pro", "--anchored-viewer", "paired",
            ]
            let say = ["--say-change", "sofa-1=Move it left = now"]
            let options = try StudioLaunchOptions.parse(
                send + ["--dismiss-send", "--conversation-script", "/tmp/s.json"] + say)
            #expect(options.saidChanges == [.init(itemID: "sofa-1", words: "Move it left = now")])
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--say-change", "without --conversation-script")
            ) { try StudioLaunchOptions.parse(send + ["--dismiss-send"] + say) }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--say-change", "without --dismiss-send")) {
                try StudioLaunchOptions.parse(send + say)
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--say-change", "without --anchored-viewer paired")
            ) { try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h"] + say) }
        }

        @Test func launchOptionsParseTheCaptureFlags() throws {
            let house = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            for mode in StandInCaptureProcessor.Mode.allCases {
                let options = try StudioLaunchOptions.parse(
                    house + ["--import-capture", "/tmp/c.objcap", "--capture-processor", mode.rawValue])
                #expect(options.importCapture?.path == "/tmp/c.objcap")
                #expect(options.captureProcessor == mode)
            }
            let turned = try StudioLaunchOptions.parse(
                house + [
                    "--import-capture", "/tmp/c.objcap", "--capture-processor", "done", "--capture-turn", "270",
                    "--capture-continue",
                ])
            #expect(turned.captureTurn == 270 && turned.captureContinue)
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--capture-processor", "live")) {
                try StudioLaunchOptions.parse(house + ["--import-capture", "/tmp/c", "--capture-processor", "live"])
            }
            // Each needs the other, so no launch from the command line runs photogrammetry (decision 428).
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--import-capture", "without --capture-processor")
            ) {
                try StudioLaunchOptions.parse(house + ["--import-capture", "/tmp/c.objcap"])
            }
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--capture-processor", "without --import-capture")
            ) {
                try StudioLaunchOptions.parse(house + ["--capture-processor", "done"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--capture-turn", "without --import-capture")) {
                try StudioLaunchOptions.parse(house + ["--capture-turn", "90"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--import-capture", "--compare-all")) {
                try StudioLaunchOptions.parse(
                    house + ["--import-capture", "/tmp/c", "--capture-processor", "done", "--compare-all"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.missingHouse("--import-capture")) {
                try StudioLaunchOptions.parse(["app", "--import-capture", "/tmp/c", "--capture-processor", "done"])
            }
        }

        /// The ignored findings' flags (decision 1415).
        @Test func ignoreFlagsParse() throws {
            let layout = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            let options = try StudioLaunchOptions.parse(
                layout + [
                    "--ignore-finding", "doorSwingClear@never used, see me@home", "--ignore-finding", "rugSizing",
                    "--show-ignored",
                ])
            #expect(
                options.ignoreFindings == [
                    IgnoreFindingLaunch(ruleID: "doorSwingClear", note: "never used, see me@home"),
                    IgnoreFindingLaunch(ruleID: "rugSizing"),
                ])
            #expect(options.showIgnored && options.ignorePopover == nil)
            let popover = try StudioLaunchOptions.parse(
                layout + ["--ignore-popover", "doorSwingClear", "--ignore-finding", "rugSizing"])
            #expect(popover.ignorePopover == "doorSwingClear")
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--ignore-finding", "@a note")) {
                try StudioLaunchOptions.parse(layout + ["--ignore-finding", "@a note"])
            }
        }

        @Test(arguments: [
            ["--ignore-finding", "doorSwingClear"], ["--ignore-popover", "doorSwingClear"], ["--show-ignored"],
            ["--show-history"],
        ])
        func ignoreFlagsNeedTheFixtureHouse(flag: [String]) {
            let layout = ["--room", "living-rect", "--layout", "good"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app"] + layout + flag)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/made-up/house"] + layout + flag)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "without --layout")) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--room", "living-rect"] + flag)
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting(flag[0], "--drag")) {
                try StudioLaunchOptions.parse(
                    ["app", "--fixture-house", "/tmp/h"] + layout + flag + ["--drag", "armchair-1@3.35,0.75"])
            }
        }

        @Test func nowDatesAnIgnoreMadeAtLaunch() throws {
            let layout = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            let now = ["--now", "2026-12-21T20:00:00Z"]
            let options = try StudioLaunchOptions.parse(layout + ["--ignore-finding", "doorSwingClear"] + now)
            #expect(options.now != nil)
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(layout + ["--show-ignored"] + now)
            }
        }

        @Test func anIgnoredFindingHasNoPopover() throws {
            let layout = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--ignore-popover", "--ignore-finding")) {
                try StudioLaunchOptions.parse(
                    layout + ["--ignore-popover", "doorSwingClear", "--ignore-finding", "doorSwingClear"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--show-ignored", "--compare-all")) {
                try StudioLaunchOptions.parse(layout + ["--show-ignored", "--compare-all"])
            }
            _ = try StudioLaunchOptions.parse(layout + ["--ignore-finding", "doorSwingClear", "--compare-all"])
        }

        /// `--show-history` goes with the edits it shows, and not with another part of the inspector (decision 1528).
        @Test func showHistoryParses() throws {
            let layout = ["app", "--fixture-house", "/tmp/h", "--room", "living-rect", "--layout", "good"]
            let options = try StudioLaunchOptions.parse(
                layout + ["--show-history", "--move", "armchair-1@3.35,0.75", "--lock", "sofa-1"])
            #expect(options.showHistory && options.move != nil && options.lock == "sofa-1")
            #expect(try !StudioLaunchOptions.parse(layout).showHistory)
            // `--undo` is for the history it shows (decision 1773).
            #expect(try StudioLaunchOptions.parse(layout + ["--show-history", "--undo"]).undoLast)
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(layout + ["--undo"])
            }
            for other in ["--show-ignored", "--compare-all"] {
                #expect(throws: StudioLaunchOptions.ParseError.self) {
                    try StudioLaunchOptions.parse(layout + ["--show-history", other])
                }
            }
        }

        /// Made-up stars are only ever shown over a made-up house (decision 1251).
        @Test func tasteScriptNeedsTheFixtureHouse() throws {
            let options = try StudioLaunchOptions.parse(["app", "--fixture-house", "/h", "--taste-script", "/t.json"])
            #expect(options.tasteScript?.path == "/t.json" && !options.tastePane)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--taste-script", "--house")) {
                try StudioLaunchOptions.parse(["app", "--house", "/h", "--taste-script", "/t.json"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--taste-script", "without --fixture-house")) {
                try StudioLaunchOptions.parse(["app", "--taste-script", "/t.json"])
            }
        }

        @Test func tastePaneNeedsTheScript() throws {
            let house = ["app", "--fixture-house", "/h"]
            let script = house + ["--taste-script", "/t.json"]
            #expect(try StudioLaunchOptions.parse(script + ["--taste-pane"]).tastePane)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--taste-pane", "without --taste-script")) {
                try StudioLaunchOptions.parse(house + ["--taste-pane"])
            }
            let scrolled = try StudioLaunchOptions.parse(
                script + ["--taste-pane", "--taste-pane-section", "not-proposed"])
            #expect(scrolled.tastePaneSection == .notProposed)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--taste-pane-section", "without --taste-pane"))
            {
                try StudioLaunchOptions.parse(script + ["--taste-pane-section", "accepted"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--taste-pane-section", "middle")) {
                try StudioLaunchOptions.parse(script + ["--taste-pane", "--taste-pane-section", "middle"])
            }
        }

        /// Only a launch on the owner's own house, with nothing done in the owner's place, records in the taste log
        /// (decision 1246).
        @Test func screenshotAndFixtureLaunchesDropTheStore() {
            let services = StudioServices(taste: StandInTasteLog())
            func keeps(_ arguments: [String]) -> Bool {
                StudioApp.servicesForLaunch(services, arguments: ["app"] + arguments).taste != nil
            }
            #expect(keeps([]))
            #expect(keeps(["--house", "/h"]))
            #expect(keeps(["--house", "/h", "--room", "den", "--layout", "good", "--appearance", "dark"]))
            #expect(keeps(["-NSDocumentRevisionsDebugMode", "YES"]))
            for dropped in [
                ["--screenshot", "/a.png"], ["--house", "/h", "--screenshot", "/a.png"], ["--fixture-house", "/h"],
                ["--fixture-house", "/h", "--listing-script", "/s.json"], ["--listing-script", "/s.json"],
                ["--catalogs-demo"], ["--suggestion-script", "/s.json"], ["--design-script", "/s.json"],
                ["--house", "/h", "--move", "sofa-1@1,1"], ["--made-up-later-option"],
                ["--fixture-house", "/h", "--taste-script", "/t.json"], ["--taste-script", "/t.json"],
            ] {
                #expect(!keeps(dropped), "\(dropped)")
            }
        }
    }
#endif
