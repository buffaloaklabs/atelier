import Foundation
import Testing

@testable import AtelierCore

/// No rule, plan, solver, repair or improve reads a finish; designer and solver results start "as the room", and repair
/// and improve keep a layout's proposals (decision 765). No such reader names an image either (decision 821), nor a
/// window covering (decision 885), nor a fixed feature's finish (decision 1365). A designer's or critic's prompt says
/// what the room looks like, its built-ins included (decision 1379), only in the words of `AppearanceNotes`, and the
/// blind judge's prompt not at all (decision 1266).
struct FinishGuardTests {
    static let white = SurfaceFinish(
        kind: .paint, color: LabColor(l: 95, a: 0, b: 2), name: "Made-up White", source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let oak = SurfaceFinish(kind: .wood, source: .imported(from: .magicPlan, value: "Hardwood"))
    static let carpet = SurfaceFinish(kind: .carpet, color: LabColor(l: 70, a: 3, b: 12), source: .photo)

    static let cases: [String] = {
        let catalog = FixtureCatalog(root: fixturesRoot)
        return catalog.rooms().flatMap { room in catalog.layouts(forRoom: room).map { "\(room)/\($0)" } }
    }()

    static let honeycomb = WindowCovering(
        type: .honeycomb, mount: .inside, opacity: .lightFiltering, color: LabColor(l: 92, a: 0, b: 4), source: .lab)
    static let drapery = WindowCovering(
        type: .drapery, mount: .outside, material: "linen", length: .floor, source: .designer)

    /// `features`, each with a body finish and, where its kind takes one, a counter finish.
    static func finished(_ features: [FixedFeature]) -> [FixedFeature] {
        features.map {
            var feature = $0
            feature.bodyFinish = green
            feature.counterFinish = feature.kind.takesCounter ? oak : nil
            return feature
        }
    }

    /// The room given a floor, walls and one wall of its own, every fixed feature its finishes, every door glass and
    /// every window and door a covering; the layout a proposal for another wall, the floor and every window.
    static func dressed(_ room: Room, _ layout: Layout) -> (Room, Layout) {
        var room = room
        var layout = layout
        room.surfaces = RoomSurfaces(
            floor: oak, walls: white, wallFinishes: [WallFinish(wallID: room.walls[0].id, finish: green)])
        room.fixedFeatures = finished(room.fixedFeatures)
        layout.proposedSurfaces = RoomSurfaces(
            floor: carpet, wallFinishes: [WallFinish(wallID: room.walls[1].id, finish: green)])
        for index in room.openings.indices where room.openings[index].isDoor {
            room.openings[index].glazed = true
            room.openings[index].sourceUID = "made-up-\(index)"
        }
        let covered = room.openings.filter(\.canTakeCovering)
        room.coverings =
            covered.isEmpty ? nil : covered.map { OpeningCovering(openingID: $0.id, covering: honeycomb) }
        let windows = room.openings.filter { $0.kind == .window }
        layout.proposedCoverings =
            windows.isEmpty ? nil : windows.map { OpeningCovering(openingID: $0.id, covering: drapery) }
        return (room, layout)
    }

    @Test(arguments: cases)
    func noRuleReadsFinishes(name: String) throws {
        let parts = name.split(separator: "/").map(String.init)
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room(parts[0]).validated()
        let layout = try catalog.layout(room: parts[0], variant: parts[1])
        let (finishedRoom, finishedLayout) = Self.dressed(room, layout)
        let plain = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let finished = RuleCatalog.standard.evaluate(
            room: try finishedRoom.validated(), layout: try finishedLayout.validated(in: finishedRoom.validated()))
        #expect(try ContractCoding.encoder.encode(plain) == ContractCoding.encoder.encode(finished))
        for options in [PlanOptions(), PlanOptions(look: .blueprint)] {
            #expect(
                PlanSceneBuilder.build(room: room, layout: layout, report: plain, options: options)
                    == PlanSceneBuilder.build(
                        room: finishedRoom, layout: finishedLayout, report: finished, options: options))
        }
    }

    /// The plan drawn with no report, so nothing but the room and its items is on it.
    @Test(arguments: cases)
    func noPlanSceneReadsAFeaturesFinish(name: String) throws {
        let parts = name.split(separator: "/").map(String.init)
        let room = try fixtureCatalog.room(parts[0]).validated()
        let layout = try fixtureCatalog.layout(room: parts[0], variant: parts[1])
        let (finishedRoom, finishedLayout) = Self.dressed(room, layout)
        #expect(finishedRoom.fixedFeatures.allSatisfy { $0.bodyFinish != nil })
        for look in [PlanOptions.Look.classic, .blueprint] {
            let options = PlanOptions(look: look)
            #expect(
                PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: options)
                    == PlanSceneBuilder.build(
                        room: finishedRoom, layout: finishedLayout, report: nil, options: options))
        }
    }

    /// The fixture rooms do not hold every kind of feature, so each is checked in a made-up room as well.
    @Test(arguments: FixedFeature.Kind.allCases)
    func noRuleOrPlanReadsTheFinishOfAnyKind(kind: FixedFeature.Kind) throws {
        var feature = CabinetryContractTests.feature(kind)
        feature.id = "made-up-\(kind.rawValue)"
        let room = try CabinetryContractTests.room(with: feature).validated()
        var finishedRoom = room
        finishedRoom.fixedFeatures = Self.finished(room.fixedFeatures)
        finishedRoom = try finishedRoom.validated()
        #expect(finishedRoom != room)
        let plain = RuleCatalog.standard.evaluate(room: room, layout: Samples.layout)
        let finished = RuleCatalog.standard.evaluate(room: finishedRoom, layout: Samples.layout)
        #expect(try ContractCoding.encoder.encode(plain) == ContractCoding.encoder.encode(finished))
        for options in [PlanOptions(), PlanOptions(look: .blueprint)] {
            #expect(
                PlanSceneBuilder.build(room: room, layout: Samples.layout, report: plain, options: options)
                    == PlanSceneBuilder.build(
                        room: finishedRoom, layout: Samples.layout, report: finished, options: options))
        }
    }

    /// The folders whose code must not name a finish, and the names it must not use.
    static let guardedFolders = [
        "Sources/AtelierCore/Rules", "Sources/AtelierCore/Solver", "Sources/AtelierCore/Repair",
        "Sources/AtelierCore/Improve", "Sources/AtelierCore/Placement", "Sources/AtelierCore/Render",
        "Sources/AtelierDesigner", "Sources/AtelierCore/Critique", "Sources/AtelierCore/Profiles",
        "Sources/AtelierEvals",
        "Sources/AtelierStudio/Designer", "Sources/AtelierStudio/Taste", "Sources/AtelierStudio/Suggestions",
        "Sources/AtelierStudio/PieceStyles",
        "Sources/AtelierStudio/Conversation",
    ]
    /// The studio's calls to the designer, the critic and the request parser. `TasteGuardTests` repeats `guardedFolders`
    /// and cannot hold this one, which opens the taste log.
    static let modelsFolder = "Sources/AtelierStudioModels"
    static let surfaceForbidden = [
        "RoomSurfaces", "SurfaceFinish", "proposedSurfaces", ".surfaces", "SurfaceImage", "surfaceImage", "drawnImage",
        "imageKinds", "bodyFinish", "counterFinish", "featureFinishes",
    ]
    static let coveringForbidden = [
        "WindowCovering", "OpeningCovering", "CoveringType", "proposedCoverings", ".coverings", "glazed",
        "sourceUID", "CoveringExtent", "CoveringsExport", "HouseBoard",
    ]
    static let forbidden = surfaceForbidden + coveringForbidden

    /// The designer's window-coverings section and wire conversion may name coverings and no finish (decision 892); the
    /// critic's and judge's placements still strip both.
    static let coveringExemptPaths: Set<String> = [
        "Sources/AtelierDesigner/Prompts/CoveringsPromptSection.swift",
        "Sources/AtelierDesigner/Wire/CoveringConversion.swift",
    ]

    /// The appearance section and the finishes' wire conversion are exempt from both lists (decision 1266), beside
    /// `coveringExemptPaths`; no other file in `guardedFolders` is. The section uses its exemption for nothing
    /// (`appearanceSectionNamesOnlyTheNotes`).
    static let appearanceExemptPaths: Set<String> = [
        "Sources/AtelierDesigner/Prompts/AppearancePromptSection.swift",
        "Sources/AtelierDesigner/Wire/SurfaceConversion.swift",
    ]

    /// The words of a room's appearance and the section that prints them, which nothing that measures and not the blind
    /// judge may name.
    static let appearanceWords = ["AppearanceNotes", "ColorWords", "CoveringWords", "AppearancePromptSection"]

    /// Core's guarded folders, and the blind judge's prompt.
    static let appearanceGuarded =
        guardedFolders.filter { $0.hasPrefix("Sources/AtelierCore/") } + [
            "Sources/AtelierDesigner/Prompts/JudgePrompt.swift"
        ]

    /// The Swift files at `path` in the repository: the file itself, or every one under the folder.
    private static func swiftFiles(at path: String) -> [URL] {
        let url = fixturesRoot.deletingLastPathComponent().appending(path: path)
        guard url.pathExtension != "swift" else { return [url] }
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects ?? []).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    @Test func appearanceSectionNamesOnlyTheNotes() throws {
        let path = "Sources/AtelierDesigner/Prompts/AppearancePromptSection.swift"
        let text = try String(contentsOf: try #require(Self.swiftFiles(at: path).first), encoding: .utf8)
        #expect(text.contains("AppearanceNotes"))
        #expect(Self.forbidden.filter { text.contains($0) }.isEmpty)
    }

    @Test(arguments: appearanceGuarded)
    func appearanceIsReadByNoGuardedCoreFolder(path: String) throws {
        let files = Self.swiftFiles(at: path)
        #expect(!files.isEmpty, "\(path) holds no Swift file")
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(Self.appearanceWords.filter { text.contains($0) }.isEmpty, "\(url.lastPathComponent)")
        }
    }

    /// The names of a fixed feature's finish and of the answer that gives one (decision 1365).
    static let featureForbidden = ["bodyFinish", "counterFinish", "featureFinishes"]

    /// The one file that puts a fixed feature's finish into words (decision 1379).
    static let featureNotesPath = "Sources/AtelierCore/Appearance/AppearanceNotes.swift"

    /// Of the notes' folder and the files exempt from `noReaderNamesFinishes`, only `AppearanceNotes.swift` may name a
    /// fixed feature's finish, and not the answer that gives one: the other exemptions are for the room's floor, walls
    /// and coverings (decisions 1266, 1365 and 1379).
    @Test(arguments: ["Sources/AtelierCore/Appearance"] + (appearanceExemptPaths.union(coveringExemptPaths)).sorted())
    func noPromptTextNamesAFeaturesFinish(path: String) throws {
        #expect(Self.featureForbidden.allSatisfy(Self.surfaceForbidden.contains))
        let files = Self.swiftFiles(at: path)
        #expect(!files.isEmpty, "\(path) holds no Swift file")
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            let isNotes = url.path.hasSuffix("/\(Self.featureNotesPath)")
            #expect(
                Self.featureForbidden.filter { text.contains($0) }
                    == (isNotes ? ["bodyFinish", "counterFinish"] : []), "\(url.lastPathComponent)")
        }
    }

    @Test func noReaderNamesFinishes() throws {
        let repo = fixturesRoot.deletingLastPathComponent()
        var found: [String] = []
        for folder in Self.guardedFolders + [Self.modelsFolder] {
            let folderURL = repo.appending(path: folder)
            let enumerator = FileManager.default.enumerator(at: folderURL, includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                guard !Self.appearanceExemptPaths.contains(where: { url.path.hasSuffix("/\($0)") }) else { continue }
                let isCoveringExempt = Self.coveringExemptPaths.contains { url.path.hasSuffix("/\($0)") }
                let names = isCoveringExempt ? Self.surfaceForbidden : Self.forbidden
                // `AtelierDesigner` may strip proposals for a prompt, and nothing else.
                let text = try String(contentsOf: url, encoding: .utf8)
                    .replacingOccurrences(of: "withoutProposedSurfaces", with: "")
                    .replacingOccurrences(of: "withoutProposals", with: "")
                for name in names where text.contains(name) {
                    found.append("\(folder)/\(url.lastPathComponent): \(name)")
                }
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func repairKeepsProposedSurfaces() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        layout.proposedSurfaces = RoomSurfaces(floor: Self.carpet)
        layout.proposedCoverings = [OpeningCovering(openingID: "window-1", covering: Self.drapery)]
        let result = LayoutRepairer.repair(layout, in: try PreparedRoom(room))
        let repaired = try #require(result.layout)
        #expect(repaired.items != layout.items)
        #expect(repaired.proposedSurfaces == layout.proposedSurfaces)
        #expect(repaired.proposedCoverings == layout.proposedCoverings)
    }

    @Test func improveKeepsProposedSurfaces() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps").validated(in: room)
        layout.proposedSurfaces = RoomSurfaces(walls: Self.green)
        layout.proposedCoverings = [OpeningCovering(openingID: "window-2", covering: Self.honeycomb)]
        let improvement = try #require(
            LayoutImprover.improve(
                prepared: try PreparedRoom(room), layout: layout, profile: nil,
                options: ImproveOptions(seed: 7, evaluationBudget: 150, workers: 1)))
        #expect(improvement.layout.proposedSurfaces == layout.proposedSurfaces)
        #expect(improvement.layout.proposedCoverings == layout.proposedCoverings)
    }

    @Test func solverResultsHaveNoProposedSurfaces() throws {
        let output = SolverRun(
            input: try SolverFixtures.input("office-small--video-calls", options: SolverFixtures.small)
        ).run()
        #expect(!output.layouts.isEmpty)
        for scored in output.layouts {
            #expect(scored.layout.proposedSurfaces == nil)
            #expect(scored.layout.proposedCoverings == nil)
            #expect(scored.layout.schemaVersion == 1)
        }
    }
}
