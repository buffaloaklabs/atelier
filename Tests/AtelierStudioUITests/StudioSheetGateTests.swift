#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// One list of the window's sheets, `StudioModel.isSheetUp`, holds every command a sheet must hold (decision 1965).
    @MainActor
    struct StudioSheetGateTests {
        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            return model
        }

        private static func source(_ name: String) throws -> String {
            try String(contentsOf: repoRoot.appending(path: "Sources/AtelierStudioUI/\(name)"), encoding: .utf8)
        }

        /// The first group of `pattern`'s matches in `text`.
        private static func matches(_ pattern: String, in text: String) throws -> [String] {
            let expression = try NSRegularExpression(pattern: pattern)
            return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range(at: 1), in: text).map { String(text[$0]) }
            }
        }

        /// The source of the property or function that `opening` begins, to its closing brace.
        private static func body(of opening: String, in text: String) throws -> String {
            let start = try #require(text.range(of: opening), "\(opening)")
            let end = try #require(text.range(of: "\n        }\n", range: start.upperBound..<text.endIndex))
            return String(text[start.lowerBound..<end.lowerBound])
        }

        /// Reads each `.sheet(…)` in the views, finds the model's property that shows it, and looks for that property in
        /// the list. A sheet over another sheet's content needs no entry: the one under it is counted.
        @Test func everySheetOfTheWindowIsCounted() throws {
            let nested: Set = ["CatalogsView.swift", "SendSheet.swift", "TileArea.swift"]
            // Read through another property of the model.
            let aliases = ["listingSheet": "openListingRowID"]
            let list = try [
                Self.body(of: "func isSheetUp(", in: Self.source("StudioModel+Editing.swift")),
                Self.body(of: "var isAnySheetOpen", in: Self.source("StudioModel+Listing.swift")),
                Self.matches("(var showsLayoutSheet[^\n]*)", in: Self.source("StudioModel+RenameLayout.swift"))
                    .joined(),
            ].joined(separator: "\n")
            let folder = repoRoot.appending(path: "Sources/AtelierStudioUI")
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
                .filter { $0.hasSuffix(".swift") && !nested.contains($0) }.sorted()
            var counted = 0
            for file in files {
                let text = try Self.source(file)
                let hosts =
                    text.components(separatedBy: ".sheet(isPresented:").count
                    + text.components(separatedBy: ".sheet(item:").count - 2
                let shown = try Self.matches(#"\.sheet\((?:isPresented|item): ([$\w.]+)\)"#, in: text)
                #expect(shown.count == hosts, "\(file) shows a sheet in a form this test cannot read")
                for argument in shown {
                    let property: String
                    if argument.hasPrefix("$model.") {
                        property = String(argument.dropFirst("$model.".count))
                    } else {
                        let binding = try Self.body(of: "var \(argument): Binding<Bool>", in: text)
                        property = try #require(try Self.matches(#"\bmodel\.(\w+)"#, in: binding).first)
                    }
                    let name = aliases[property] ?? property
                    #expect(
                        try !Self.matches("\\b(\(name))\\b", in: list).isEmpty,
                        "isSheetUp does not count \(property), which shows a sheet of \(file)")
                    counted += 1
                }
            }
            #expect(counted > 25)
        }

        /// What was left out before: each now holds the layouts, Repair and Improve, the designer and the changes of
        /// another Mac.
        @Test func theSheetsLeftOutBeforeHoldTheWindow() async throws {
            let model = try await openGood()
            func expectHeld(_ held: Bool, _ name: Comment) {
                #expect(model.isPresentingSheet == held, name)
                #expect(model.canChooseLayout == !held, name)
                #expect(model.canRepair == !held, name)
                #expect(model.canImprove == !held, name)
                #expect((model.sheetBlock(besides: nil) != nil) == held, name)
                #expect(model.houseChangesWait == held, name)
            }
            expectHeld(false, "no sheet")
            model.openNewPiece()
            expectHeld(true, "the piece sheet")
            model.pieceSheet = nil
            model.showsModelCalls = true
            expectHeld(true, "Model Calls")
            model.showsModelCalls = false
            model.houseRename = "Made-up House"
            expectHeld(true, "Rename House")
            model.houseRename = nil
            model.pendingPieceDeletion = "harbor-sofa"
            expectHeld(true, "a piece's deletion question")
            model.pendingPieceDeletion = nil
            expectHeld(false, "every sheet closed")
        }

        /// Quick Look is no sheet: it holds the Edit menu and another Mac's changes, not the choice of a layout.
        @Test func quickLookHoldsNoLayoutChoice() async throws {
            let model = try await openGood()
            model.quickLookURL = URL(filePath: "/made-up/room.usdz")
            #expect(model.isPresentingSheet && !model.isSheetUp())
            #expect(model.canChooseLayout && model.sheetBlock(besides: nil) == nil)
        }
    }
#endif
