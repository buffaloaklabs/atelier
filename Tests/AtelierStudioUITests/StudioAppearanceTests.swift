#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The Designer and Critique sheets' appearance boxes, and the notes a run started from them carries (decision
    /// 1272). No model is called, every image is made up, and the preference lives in a throwaway defaults suite.
    @Suite(.timeLimit(.minutes(1)))
    @MainActor
    final class StudioAppearanceTests {
        private let house: House
        /// This test's own defaults suite, removed when it ends, never the owner's domain.
        private let suiteName = "atelier-test-appearance-\(UUID().uuidString)"
        private let coder = RecordingCoder()

        init() throws {
            house = try smallFixtureHouse()
        }

        deinit {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }

        /// Decodes the stand-in format and records whether each decode ran on the main thread.
        private final class RecordingCoder: SwatchImageCoding {
            private let onMain = Mutex<[Bool]>([])
            var decodes: [Bool] { onMain.withLock { $0 } }

            func decode(_ data: Data) -> SwatchImage? {
                onMain.withLock { $0.append(Thread.isMainThread) }
                return StandInSwatchImageCoder().decode(data)
            }

            func png(_ image: SwatchImage) -> Data? { nil }
            func jpeg(_ image: SwatchImage) -> Data? { nil }
        }

        /// Records the call it is given and keeps the first candidate.
        private final class RecordingCritic: CritiqueCalling {
            private let received = Mutex<[CritiqueCall]>([])
            var calls: [CritiqueCall] { received.withLock { $0 } }

            func critique(_ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void) async
                -> CritiqueSummary
            {
                received.withLock { $0.append(call) }
                return await StandInCriticUI().critique(call, progress: progress)
            }
        }

        private func open(
            designer: any DesignCalling = StandIn([:]), critic: any CritiqueCalling = StandInCriticUI()
        ) async throws -> StudioModel {
            let model = StudioModel(
                house: house, playbook: try Playbook.load(from: repoRoot.appending(path: "Playbook")),
                designer: designer, critic: critic, calls: StandInLedger(remaining: 100))
            model.swatchCoder = coder
            model.appearanceDefaults = UserDefaults(suiteName: suiteName)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            return model
        }

        /// A made-up green image, stored in the house as an entered image is.
        private func storedImage() throws -> SurfaceImage {
            let pixels: [UInt8] = (0..<16).flatMap { _ in [0x4F, 0x6B, 0x57, UInt8(255)] }
            let bytes = try #require(StandInSwatchImageCoder().png(SwatchImage(width: 4, height: 4, rgba: pixels)))
            return try SurfaceImageLibrary(house: house).store(
                PreparedSurfaceImage(bytes: bytes, fileExtension: .png, pixelWidth: 4, pixelHeight: 4))
        }

        private let clay = SurfaceFinish(
            kind: .paint, color: LabColor(l: 55, a: 20, b: 22), name: "Made-up Clay", source: .lab)

        /// Gives the room a floor image and a wall color, and locks `sofa-1` as `harbor-sofa` in made-up linen.
        private func finishRoom(_ model: StudioModel) async throws {
            let floor = SurfaceFinish(kind: .wood, source: .image, image: try storedImage())
            await model.setRoomSurfaces(RoomSurfaces(floor: floor, walls: clay), replacing: model.roomSurfaces)
            let index = try #require(model.pieces.firstIndex { $0.id == "harbor-sofa" })
            await model.apply(.setPiece(itemID: "sofa-1", piece: PieceAssignment(model.pieces[index])))
            await model.apply(.lock(itemID: "sofa-1"))
            model.pieces[index].finishes = [linen]
        }

        private let linen = AppliedFinish(
            part: .upholstery, optionValue: "Made-up Linen", color: LabColor(l: 88, a: 0, b: 4),
            source: .builtIn(name: "made-up"))

        /// Opens the Designer sheet with a brief, changed by `change`, and runs it to its end.
        private func design(_ model: StudioModel, _ change: (inout DesignerSheetState) -> Void = { _ in }) async throws
        {
            model.openDesigner()
            await model.refreshTally()
            var sheet = try #require(model.designerSheet)
            sheet.brief = "Movies at night."
            change(&sheet)
            model.designerSheet = sheet
            await model.startDesign()
            await model.waitForRun()
        }

        // MARK: The boxes

        @Test func considerDefaultsOnAndIsRemembered() async throws {
            let model = try await open()
            model.referenceVariant = "no-lamps"
            model.openDesigner()
            #expect(model.designerSheet?.considerAppearance == true)
            // Cancel keeps nothing, as it keeps no model.
            model.designerSheet?.considerAppearance = false
            model.dismissDesigner()
            try await design(model) {
                #expect($0.considerAppearance)
                $0.considerAppearance = false
            }
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            #expect(defaults.object(forKey: StudioModel.considerAppearanceKey) as? Bool == false)
            #expect(StudioModel.considerAppearanceKey == "considerRoomAppearance")
            // Both sheets open with it, in this window and the next.
            model.openCritique()
            #expect(model.critiqueSheet?.considerAppearance == false)
            model.dismissCritique()
            let next = try await open()
            next.openDesigner()
            #expect(next.designerSheet?.considerAppearance == false)
            next.dismissDesigner()
            // The Critique sheet's choice is the same one.
            next.referenceVariant = "no-lamps"
            next.openCritique()
            await next.refreshTally()
            next.critiqueSheet?.brief = "Movies."
            next.critiqueSheet?.considerAppearance = true
            await next.startCritique()
            await next.waitForRun()
            next.openDesigner()
            #expect(next.designerSheet?.considerAppearance == true)
        }

        @Test func suggestDefaultsOffAndIsNotRemembered() async throws {
            let designer = StandIn([:])
            let model = try await open(designer: designer)
            model.openDesigner()
            #expect(model.designerSheet?.suggestFinishes == false)
            model.dismissDesigner()
            try await design(model) { $0.suggestFinishes = true }
            #expect(designer.receivedCalls.map(\.suggestFinishes) == [true])
            model.openDesigner()
            #expect(model.designerSheet?.suggestFinishes == false)
        }

        @Test func suggestTurnsConsiderOn() async throws {
            let model = try await open()
            model.openDesigner()
            model.designerSheet?.considerAppearance = false
            #expect(model.designerSheet?.sendsAppearance == false)
            model.designerSheet?.suggestFinishes = true
            #expect(model.designerSheet?.sendsAppearance == true)
            // Unchecked again, the box is back where the owner left it.
            model.designerSheet?.suggestFinishes = false
            #expect(model.designerSheet?.sendsAppearance == false)
            model.dismissDesigner()
            // A run that suggests does not change the remembered choice either way.
            try await design(model) {
                $0.considerAppearance = false
                $0.suggestFinishes = true
            }
            model.openDesigner()
            #expect(model.designerSheet?.considerAppearance == false)
        }

        private let script = ["app", "--fixture-house", "/tmp/h", "--design-script", "/tmp/s.json"]

        /// `--consider-appearance` and `--suggest-finishes` (decision 1273).
        @Test func launchFlagsSetTheDesignerBoxes() async throws {
            let designer = StandIn([:])
            let model = try await open(designer: designer)
            let off = try StudioLaunchOptions.parse(script + ["--designer-sheet", "--consider-appearance", "off"])
            await StudioLaunch.launchDesigner(off, model: model)
            #expect(model.designerSheet?.considerAppearance == false)
            #expect(model.designerSheet?.suggestFinishes == false)
            model.dismissDesigner()
            let suggest = try StudioLaunchOptions.parse(script + ["--designer-sheet", "--suggest-finishes"])
            await StudioLaunch.launchDesigner(suggest, model: model)
            #expect(model.designerSheet?.considerAppearance == true)
            #expect(model.designerSheet?.suggestFinishes == true)
            #expect(designer.receivedCalls.isEmpty)
            model.dismissDesigner()
            // With neither flag, the boxes open as they would for the owner.
            let plain = try StudioLaunchOptions.parse(script + ["--designer-sheet"])
            await StudioLaunch.launchDesigner(plain, model: model)
            #expect(model.designerSheet?.considerAppearance == true)
            #expect(model.designerSheet?.suggestFinishes == false)
        }

        /// `--consider-appearance`, `--critique-sheet` and `--show-designed` (decision 1273).
        @Test func launchFlagsSetTheCritiqueBoxAndShowTheResult() async throws {
            let critic = RecordingCritic()
            let model = try await open(critic: critic)
            let critique = script + ["--critique", "good,no-lamps"]
            let open = try StudioLaunchOptions.parse(critique + ["--critique-sheet", "--consider-appearance", "off"])
            await StudioLaunch.launchCritique(open, variants: ["good", "no-lamps"], model: model)
            #expect(model.critiqueSheet?.checked == ["good", "no-lamps"])
            #expect(model.critiqueSheet?.considerAppearance == false)
            #expect(critic.calls.isEmpty)
            model.dismissCritique()
            let run = try StudioLaunchOptions.parse(critique)
            await StudioLaunch.launchCritique(run, variants: ["good", "no-lamps"], model: model)
            #expect(model.critiqueSheet == nil)
            #expect(critic.calls.count == 1)

            let shown = try StudioLaunchOptions.parse(
                script + ["--design", "--design-brief", "Movies.", "--design-styles", "none", "--show-designed"])
            await StudioLaunch.launchDesigner(shown, model: model)
            let saved = try #require(model.designRun?.cards.first?.variant)
            #expect(model.activeVariant == saved)
        }

        /// The box's label is as it was; what it covers beyond the label's words is in its help (decision 1379).
        @Test func theBoxesHelpSaysItIncludesBuiltIns() {
            #expect(DesignerText.considerAppearance == "Consider the room's finishes and coverings")
            #expect(
                DesignerText.considerHelp(suggesting: false)
                    == "Includes the finishes of cabinets and other built-ins.")
            #expect(
                DesignerText.considerHelp(suggesting: true)
                    == "Suggesting colors always considers what the room has. Includes the finishes of cabinets and "
                    + "other built-ins.")
        }

        @Test func bothSheetsLayOutWithTheirBoxes() async throws {
            let model = try await open()
            func layOut<V: View>(_ view: V) {
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 900, height: 900)
                host.layoutSubtreeIfNeeded()
            }
            model.openDesigner()
            layOut(DesignerSheet(model: model))
            let sheet = try #require(model.designerSheet)
            let sends = DesignerSheet(model: model).binding(\.sendsAppearance, in: sheet)
            sends.wrappedValue = false
            #expect(model.designerSheet?.considerAppearance == false)
            model.designerSheet?.suggestFinishes = true
            #expect(sends.wrappedValue)
            layOut(DesignerSheet(model: model))
            model.dismissDesigner()
            model.referenceVariant = "no-lamps"
            model.openCritique()
            layOut(CritiqueSheet(model: model))
            model.dismissCritique()
            // The finish sheet over a designer's walls and accent wall.
            let suggested = SurfaceFinish(
                kind: .paint, color: LabColor(l: 40, a: -12, b: 10), name: "Made-up Moss", source: .designer)
            await model.setProposedSurfaces(
                RoomSurfaces(walls: suggested, wallFinishes: [WallFinish(wallID: "wall-1", finish: suggested)]),
                replacing: nil)
            model.openFinishSheet(.layout, .walls)
            #expect(model.finishSheet != nil)
            layOut(StudioWindow(model: model))
            let state = try #require(model.finishSheet)
            let room = try #require(model.session?.room.room)
            layOut(FinishSheet(model: model, state: state, room: room, start: state.start))
        }

        // MARK: What a run carries

        @Test func startDesignSendsNotesOnlyWhenConsidered() async throws {
            let designer = StandIn([:])
            let model = try await open(designer: designer)
            try await finishRoom(model)
            try await design(model)
            let notes = try #require(designer.receivedCalls.last?.appearance)
            #expect(notes.text.contains("Floor: wood, carrying an image, mostly "))
            #expect(notes.text.contains("named \"Made-up Clay\""))
            #expect(notes.text.contains("- sofa-1, the person's"))
            #expect(notes.text.contains("upholstery \"Made-up Linen\""))
            // The design starts as the room, so nothing is called the layout's proposal.
            #expect(!notes.text.contains("proposed"))
            // Off, the call asks for nothing and says nothing, and no image is read.
            let decodes = coder.decodes.count
            #expect(decodes == 1)
            try await design(model) { $0.considerAppearance = false }
            let off = try #require(designer.receivedCalls.last)
            #expect(designer.receivedCalls.count == 2)
            #expect(off.appearance == nil && !off.suggestFinishes)
            #expect(coder.decodes.count == decodes)
        }

        /// Asked for finishes with Consider off, the call still carries the notes whole, image colors and kept pieces
        /// included, not the ones the prompt would make from the room alone (decision 1268).
        @Test func suggestSendsTheFullNotes() async throws {
            let designer = StandIn([:])
            let model = try await open(designer: designer)
            try await finishRoom(model)
            try await design(model)
            try await design(model) {
                $0.considerAppearance = false
                $0.suggestFinishes = true
            }
            let calls = designer.receivedCalls
            try #require(calls.count == 2)
            #expect(calls.map(\.suggestFinishes) == [false, true])
            let notes = try #require(calls[1].appearance)
            #expect(notes == calls[0].appearance)
            #expect(notes.text.contains("mostly ") && notes.text.contains("Made-up Linen"))
        }

        @Test func notesAreBuiltOffTheMainActor() async throws {
            let model = try await open()
            try await finishRoom(model)
            let room = try #require(model.session?.room.room)
            let notes = await model.appearanceNotes(room: room, layout: nil, keptItems: [])
            #expect(notes.text.contains("mostly "))
            #expect(coder.decodes == [false])
        }

        /// A built-in's image, which the finish sheet cannot make yet, is read from the house as a wall's is (decision
        /// 1379).
        @Test func aBuiltInsImageIsSampledFromTheHouse() async throws {
            let model = try await open()
            var room = try fixtureCatalog.room("dining-cabinets")
            let index = try #require(room.fixedFeatures.firstIndex { $0.id == "island-1" })
            room.fixedFeatures[index].counterFinish = SurfaceFinish(
                kind: .tile, source: .image, image: try storedImage())
            let notes = await model.appearanceNotes(room: room, layout: nil, keptItems: [])
            #expect(notes.lines.map(\.group) == [.builtIns, .builtIns])
            #expect(notes.text.contains("; counter: tile, carrying an image, mostly "))
            #expect(coder.decodes == [false])
        }

        /// No model sees what stands in a closet (decision 1317).
        @Test func aClosetsItemIsNotInTheNotes() async throws {
            let model = try await open()
            let index = try #require(model.pieces.firstIndex { $0.id == "harbor-sofa" })
            model.pieces[index].finishes = [linen]
            let room = try fixtureCatalog.room("bedroom-closets")
            let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
            var inCloset = try #require(layout.items.first { ClosetRegions.closetID(of: $0, in: room) != nil })
            inCloset.pieceID = "harbor-sofa"
            var inRoom = try #require(layout.items.first { ClosetRegions.closetID(of: $0, in: room) == nil })
            inRoom.pieceID = "harbor-sofa"
            let notes = await model.appearanceNotes(room: room, layout: nil, keptItems: [inCloset, inRoom])
            #expect(notes.lines.map(\.group) == [.keptPieces])
            #expect(notes.text.contains("- \(inRoom.id), ") && !notes.text.contains("- \(inCloset.id), "))
        }

        @Test func critiqueSendsEachCandidatesNotes() async throws {
            let critic = RecordingCritic()
            let model = try await open(critic: critic)
            try await finishRoom(model)
            let sage = SurfaceFinish(
                kind: .paint, color: LabColor(l: 68, a: -9, b: 12), name: "Made-up Sage", source: .lab)
            await model.setProposedSurfaces(RoomSurfaces(walls: sage), replacing: nil)
            await model.waitForQueuedCommits()
            model.referenceVariant = "no-lamps"
            func critique(considering: Bool) async throws {
                model.openCritique()
                await model.refreshTally()
                #expect(model.critiqueSheet?.checked == ["good", "no-lamps"])
                model.critiqueSheet?.brief = "Movies."
                model.critiqueSheet?.considerAppearance = considering
                await model.startCritique()
                await model.waitForRun()
            }
            try await critique(considering: true)
            let call = try #require(critic.calls.last)
            let room = try #require(call.appearance)
            #expect(room.text.contains("Made-up Clay") && !room.text.contains("Made-up Sage"))
            let good = try #require(call.candidates.first { $0.variant == "good" }?.appearance)
            #expect(good.text.contains("named \"Made-up Sage\" (proposed for this layout)"))
            #expect(good.text.contains("mostly "))
            // `no-lamps` proposes nothing, so it reads as the room; it does not lock the sofa, so no notes name it.
            #expect(call.candidates.first { $0.variant == "no-lamps" }?.appearance == room)
            #expect(!good.text.contains("Made-up Linen"))
            // The floor's one image, in all three notes, is read once.
            #expect(coder.decodes == [false])

            try await critique(considering: false)
            #expect(critic.calls.count == 2)
            #expect(critic.calls.last?.appearance == nil)
            #expect(critic.calls.last?.candidates.allSatisfy { $0.appearance == nil } == true)
        }

        // MARK: Stopping while the images are read

        /// Calls its made-up model, here only counted, unless its task is already canceled, as the live critic does.
        private final class HonoringCritic: CritiqueCalling {
            private let counted = Mutex((entered: 0, called: 0))
            var entered: Int { counted.withLock { $0.entered } }
            var called: Int { counted.withLock { $0.called } }

            func critique(_ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void) async
                -> CritiqueSummary
            {
                counted.withLock { $0.entered += 1 }
                if Task.isCancelled { return CritiqueSummary(stopped: "Stopped.") }
                counted.withLock { $0.called += 1 }
                return await StandInCriticUI().critique(call, progress: progress)
            }
        }

        /// The stop comes before the test first gives up the main actor, on which the notes are begun, so no image has
        /// been read yet and the run's job is waiting for them.
        @Test func stoppingADesignWhileImagesAreReadCallsNothing() async throws {
            let designer = StandIn([:])
            let model = try await open(designer: designer)
            try await finishRoom(model)
            let before = model.variants.map(\.id)
            model.openDesigner()
            await model.refreshTally()
            var sheet = try #require(model.designerSheet)
            sheet.brief = "Movies at night."
            model.designerSheet = sheet
            await model.startDesign()
            #expect(coder.decodes.isEmpty)
            model.stopRun()
            await model.waitForRun()
            let run = try #require(model.designRun)
            #expect(!run.cards.isEmpty && run.cards.allSatisfy { $0.stage == .canceled })
            #expect(run.isFinished)
            #expect(designer.calls == 0)
            #expect(coder.decodes == [false])
            #expect(model.variants.map(\.id) == before)
            #expect(try house.store(forRoom: "living-rect").manifest().variants.map(\.name).sorted() == before.sorted())
        }

        @Test func stoppingACritiqueWhileImagesAreReadCallsNothing() async throws {
            let critic = HonoringCritic()
            let model = try await open(critic: critic)
            try await finishRoom(model)
            let before = model.variants.map(\.id)
            model.referenceVariant = "no-lamps"
            model.openCritique()
            await model.refreshTally()
            model.critiqueSheet?.brief = "Movies."
            await model.startCritique()
            #expect(coder.decodes.isEmpty)
            model.stopRun()
            await model.waitForRun()
            let run = try #require(model.designRun)
            #expect(run.cards.map(\.stage) == [.canceled])
            #expect(run.isFinished)
            #expect(critic.entered == 1 && critic.called == 0)
            #expect(coder.decodes == [false])
            #expect(model.variants.map(\.id) == before)
            #expect(try house.store(forRoom: "living-rect").manifest().variants.map(\.name).sorted() == before.sorted())
        }

        // MARK: A screenshot's launch

        @Test func screenshotLaunchDoesNotWriteThePreference() async throws {
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.set(false, forKey: StudioModel.considerAppearanceKey)
            let shot = try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/h", "--screenshot", "/tmp/s.png"])
            #expect(StudioLaunch.appearanceDefaults(for: shot, defaults: defaults) == nil)
            let launch = try StudioLaunchOptions.parse(["app"])
            #expect(StudioLaunch.appearanceDefaults(for: launch, defaults: defaults) === defaults)
            let model = try await open()
            model.appearanceDefaults = StudioLaunch.appearanceDefaults(for: shot, defaults: defaults)
            // On, whatever the owner chose, and a run changes nothing.
            try await design(model) { #expect($0.considerAppearance) }
            #expect(defaults.object(forKey: StudioModel.considerAppearanceKey) as? Bool == false)
            defaults.removeObject(forKey: StudioModel.considerAppearanceKey)
            try await design(model) { $0.considerAppearance = false }
            #expect(defaults.object(forKey: StudioModel.considerAppearanceKey) == nil)
        }
    }
#endif
