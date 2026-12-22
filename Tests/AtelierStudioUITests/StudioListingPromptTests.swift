#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The instructions with a generation's photo in the listing sheet (decision 1335), over scripted services and the
    /// stand-in finder and instructor: no Vision, model, page or generation is real.
    @MainActor
    final class StudioListingPromptTests {
        private let house: House
        private let directory: URL
        private let assets: ScriptedListingServices.Assets
        private let suiteName = "StudioListingPromptTests-\(UUID().uuidString)"

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
            assets = try ListingScriptAssets.write(into: directory.appending(path: "assets"))
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults().removePersistentDomain(forName: suiteName)
        }

        // The made-up sleeper sofa's page: photo 0 a room scene, `a-1600.jpg`; photo 1 the product alone,
        // `b-1600.jpg`, which is preselected.
        private static let page = "listings/pages/visible-text-only.page.json"
        private static let url = URL(string: "https://shop.example.com/p/made-up")!
        private static let busyPhoto = 0
        private static let cleanPhoto = 1

        /// Three parts: 2 the largest, then 1, then 3, none overlapping.
        private static let busy = PhotoSubjects([
            PhotoSubject(number: 1, x: 0.05, y: 0.1, width: 0.25, height: 0.3, share: 0.1),
            PhotoSubject(number: 2, x: 0.4, y: 0.3, width: 0.5, height: 0.6, share: 0.3),
            PhotoSubject(number: 3, x: 0.0, y: 0.8, width: 0.1, height: 0.1, share: 0.02),
        ])
        private static let single = PhotoSubjects([
            PhotoSubject(number: 1, x: 0.2, y: 0.2, width: 0.6, height: 0.6, share: 0.3)
        ])
        private static let template = "Isolate the armchair."
        private static let suggestion = "Isolate the lounge chair; remove the side table and the plant."
        private static let otherSuggestion = "Isolate the lounge chair; remove the lamp."

        /// Refuses a cut-out that keeps part 3, as one too small.
        private struct PartThreeTooSmall: PhotoSubjectFinding {
            let inner: StandInSubjectFinder

            func subjects(in photo: URL) async -> PhotoSubjects? { await inner.subjects(in: photo) }

            func markedPhoto(of photo: URL, subjects: PhotoSubjects, into file: URL) async -> Bool {
                await inner.markedPhoto(of: photo, subjects: subjects, into: file)
            }

            func cutOut(_ photo: URL, keeping: Set<Int>, into file: URL) async throws(PhotoPreparationError) -> Int {
                if keeping.contains(3) { throw .tooSmall(pixels: 180) }
                return try await inner.cutOut(photo, keeping: keeping, into: file)
            }
        }

        /// Holds every reading until it is opened, then answers as `inner` does.
        private actor Gate {
            private var isOpen = false
            private var waiting: [CheckedContinuation<Void, Never>] = []

            func pass() async {
                if isOpen { return }
                await withCheckedContinuation { waiting.append($0) }
            }

            func open() {
                isOpen = true
                for continuation in waiting { continuation.resume() }
                waiting = []
            }
        }

        private struct GatedInstructor: PhotoInstructing {
            let inner: StandInPhotoInstructor
            let gate: Gate
            var modelNames: [String] { inner.modelNames }

            func read(_ request: PhotoInstructionRequest, modelName: String) async -> PhotoReadingOutcome {
                let outcome = await inner.read(request, modelName: modelName)
                await gate.pass()
                return outcome
            }
        }

        private struct Setup {
            var model: StudioModel
            var id: UUID
            var instructor: StandInPhotoInstructor
            var gate: Gate
            var generator: StandInGenerator
        }

        /// A row opened at its offer, the clean photo chosen, its box filled as far as it goes. With `bothBusy` that
        /// photo needs instructions too, and its suggestion may still be under way.
        private func offered(
            isGated: Bool = false, hasFinder: Bool = true, shortSide: Int = 1024, isOff: Bool = false,
            bothBusy: Bool = false, refusesPartThree: Bool = false, cutOut: URL? = nil, seenDelay: Duration = .zero
        ) async throws -> Setup {
            let clean = PhotoStats(pixelWidth: 1600, pixelHeight: 1600, borderWhiteness: 0.99, coverage: 0.45)
            let room = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)
            let scripted = try ScriptedListingServices(
                script: ListingScript(
                    page: Self.page, withoutPageModels: true, photoStats: [room, clean], kind: .armchair),
                fixtures: try FixtureCatalog(), assets: assets, catalogURL: directory.appending(path: "catalog"))
            let instructor = StandInPhotoInstructor([
                "a-1600.jpg": PhotoReading(
                    instruction: Self.suggestion, keep: [2], needsEdit: false, model: "stand-in"),
                "b-1600.jpg": PhotoReading(
                    instruction: Self.otherSuggestion, keep: [2], needsEdit: false, model: "stand-in"),
            ])
            let gate = Gate()
            var services = scripted.services
            if hasFinder {
                let finder = StandInSubjectFinder(
                    ["a-1600.jpg": Self.busy, "b-1600.jpg": bothBusy ? Self.busy : Self.single],
                    cutOut: cutOut ?? assets.productPhoto, shortSide: shortSide)
                services.subjects = refusesPartThree ? PartThreeTooSmall(inner: finder) : finder
            }
            services.instructor = isGated ? GatedInstructor(inner: instructor, gate: gate) : instructor
            let model = StudioModel(
                house: house, playbook: nil, pieceExtractor: ScriptedKindExtractor(kind: .armchair),
                listingSuggestionDelay: .zero, listingSeenDelay: seenDelay)
            model.photoInstructionSetting = PhotoInstructionSetting(defaults: UserDefaults(suiteName: suiteName))
            if isOff { model.photoInstructionSetting.turnOff() }
            model.listingServices = services
            let id = try #require(model.startListing(url: Self.url))
            await model.waitForListing()
            model.openListingRow(id)
            if !bothBusy { await model.waitForListingPrompt(id) }
            guard case .offer(let offer, let selected)? = model.listingSheet?.phase else {
                throw ListingFailure.catalog("expected an offer")
            }
            #expect(offer.photos[Self.busyPhoto].lastPathComponent.hasSuffix("a-1600.jpg"))
            #expect(selected == Self.cleanPhoto)
            return Setup(
                model: model, id: id, instructor: instructor, gate: gate, generator: try #require(scripted.generator))
        }

        /// The busy photo chosen and its box filled.
        private func chooseBusy(_ setup: Setup) async {
            setup.model.selectListingPhoto(Self.busyPhoto)
            await setup.model.waitForListingPrompt(setup.id)
        }

        private func waitUntil(_ holds: () -> Bool) async throws {
            for _ in 0..<500 {
                if holds() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("it never came to hold")
        }

        private func ready(_ model: StudioModel) throws -> PreparedPhoto {
            guard case .ready(let prepared) = model.listingPreparation else {
                Issue.record("expected a prepared photo, got \(model.listingPreparation)")
                throw ListingFailure.canceled
            }
            return prepared
        }

        /// The prepared image drawn, as the sheet reports it.
        @discardableResult
        private func see(_ setup: Setup) async throws -> PreparedPhoto {
            let prepared = try ready(setup.model)
            setup.model.listingPreparedPhotoShown(prepared.file)
            await setup.model.waitForListingPrompt(setup.id)
            return prepared
        }

        private func isGenerate(_ button: StudioModel.ListingOfferButton) -> Bool {
            if case .generate = button { true } else { false }
        }

        // MARK: Filling the box

        @Test func aCleanPhotoShowsAnEmptyBoxAndGenerate() async throws {
            let setup = try await offered()
            #expect(setup.model.showsListingInstructions)
            #expect(setup.model.listingInstruction(for: setup.id).isEmpty)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(setup.instructor.calls == 0)
        }

        @Test func selectingABusyPhotoFillsTheTemplateThenTheSuggestion() async throws {
            let setup = try await offered(isGated: true)
            setup.model.selectListingPhoto(Self.busyPhoto)
            try await waitUntil { setup.instructor.calls == 1 }
            #expect(setup.model.listingInstruction(for: setup.id) == Self.template)
            await setup.gate.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.suggestion)
            #expect(setup.instructor.calls == 1)
        }

        @Test func aLateSuggestionNeverOverwritesTypedText() async throws {
            let setup = try await offered(isGated: true)
            setup.model.selectListingPhoto(Self.busyPhoto)
            try await waitUntil { setup.instructor.calls == 1 }
            setup.model.setListingInstruction("Keep the chair")
            await setup.gate.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingInstruction(for: setup.id) == "Keep the chair")
        }

        /// Two photos that both need instructions: the second is asked about only once the first's call has ended, and
        /// each answer goes to the photo it was asked about.
        @Test func oneSuggestionCallIsMadeAtATime() async throws {
            let setup = try await offered(isGated: true, bothBusy: true)
            try await waitUntil { setup.instructor.calls == 1 }
            setup.model.selectListingPhoto(Self.busyPhoto)
            try await waitUntil { setup.model.listingInstruction(for: setup.id) == Self.template }
            try await Task.sleep(for: .milliseconds(200))
            #expect(setup.instructor.calls == 1)
            await setup.gate.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.instructor.calls == 2)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.suggestion)
            setup.model.selectListingPhoto(Self.cleanPhoto)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.otherSuggestion)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPromptWork[setup.id]?.tasks.isEmpty == true)
        }

        @Test func eachPhotoKeepsItsOwnText() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.setListingInstruction("Keep the chair")
            setup.model.selectListingPhoto(Self.cleanPhoto)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingInstruction(for: setup.id).isEmpty)
            await chooseBusy(setup)
            #expect(setup.model.listingInstruction(for: setup.id) == "Keep the chair")
        }

        @Test func addingAnOwnPhotoKeepsTheOtherPhotosText() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.setListingInstruction("Keep the chair")
            setup.model.addOwnListingPhotos([assets.roomPhoto])
            await setup.model.waitForListing()
            await setup.model.waitForListingPrompt(setup.id)
            guard case .offer(let offer, let selected?)? = setup.model.listingSheet?.phase else {
                Issue.record("expected an offer")
                return
            }
            #expect(offer.isOwnPhoto(selected))
            // The owner's photo has words of its own: the template, since it is not clean.
            #expect(setup.model.listingInstruction(for: setup.id) == Self.template)
            await chooseBusy(setup)
            #expect(setup.model.listingInstruction(for: setup.id) == "Keep the chair")
        }

        @Test func withTheSettingOffOnlyTheTemplateIsUsedAndNoCallIsMade() async throws {
            let setup = try await offered(isOff: true)
            await chooseBusy(setup)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.template)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let prepared = try ready(setup.model)
            #expect(prepared.kept == [2])
            #expect(prepared.notes == [PhotoInstructionText.noModelLine])
            #expect(setup.instructor.calls == 0)
        }

        @Test func withNoFinderTheBoxIsHidden() async throws {
            let setup = try await offered(hasFinder: false)
            await chooseBusy(setup)
            #expect(!setup.model.showsListingInstructions)
            #expect(setup.model.listingInstruction(for: setup.id).isEmpty)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(setup.instructor.calls == 0)
        }

        @Test func theTextIsCappedAndTheSameTextChangesNothing() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.setListingInstruction(String(repeating: "a", count: 600))
            let words = setup.model.listingInstruction(for: setup.id)
            #expect(words.count == GenerationInput.maximumInstructionLength)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            setup.model.setListingInstruction(words)
            _ = try ready(setup.model)
        }

        // MARK: Preparing

        @Test func textInTheBoxMakesTheButtonPreparePhoto() async throws {
            let setup = try await offered()
            setup.model.setListingInstruction("Keep the chair")
            #expect(setup.model.listingOfferButton == .prepare)
            // Generate does nothing while the words are not carried out.
            setup.model.confirmGeneration()
            #expect(setup.model.listingSheet != nil && setup.model.listingTasks.isEmpty)
            setup.model.prepareListingPhoto()
            #expect(setup.model.listingOfferButton == .preparing)
            await setup.model.waitForListingPrompt(setup.id)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            // Words of spaces alone are no words.
            setup.model.setListingInstruction("   ")
            #expect(setup.model.listingPreparation == .idle)
            #expect(isGenerate(setup.model.listingOfferButton))
        }

        @Test func aPreparationForAnEarlierInstructionIsDropped() async throws {
            let setup = try await offered(isGated: true)
            setup.model.selectListingPhoto(Self.busyPhoto)
            setup.model.setListingInstruction("Keep the chair")
            setup.model.prepareListingPhoto()
            try await waitUntil { setup.instructor.calls == 1 }
            setup.model.setListingInstruction("Keep the plant")
            #expect(setup.model.listingPreparation == .idle)
            await setup.gate.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .idle)
            #expect(setup.model.listingOfferButton == .prepare)
        }

        @Test func choosingAnotherPhotoDropsThePreparation() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            _ = try ready(setup.model)
            setup.model.selectListingPhoto(Self.cleanPhoto)
            #expect(setup.model.listingPreparation == .idle)
            setup.model.selectListingPhoto(Self.busyPhoto)
            #expect(setup.model.listingOfferButton == .prepare)
        }

        /// A photo chosen or added while another's preparation is under way: its answer is dropped, and the first
        /// photo's words stay to be prepared again.
        @Test(arguments: [false, true])
        func anotherPhotoDuringAPreparationDropsIt(isAdded: Bool) async throws {
            let setup = try await offered(isGated: true)
            setup.model.selectListingPhoto(Self.busyPhoto)
            setup.model.setListingInstruction("Keep the chair")
            setup.model.prepareListingPhoto()
            try await waitUntil { setup.instructor.calls == 1 }
            if isAdded {
                setup.model.addOwnListingPhotos([assets.roomPhoto])
                await setup.model.waitForListing()
            } else {
                setup.model.selectListingPhoto(Self.cleanPhoto)
            }
            #expect(setup.model.listingPreparation == .idle)
            await setup.gate.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .idle)
            setup.model.selectListingPhoto(Self.busyPhoto)
            #expect(setup.model.listingInstruction(for: setup.id) == "Keep the chair")
            #expect(setup.model.listingPreparation == .idle)
            #expect(setup.model.listingOfferButton == .prepare)
        }

        /// A click whose cut-out is refused keeps the last image, its parts and the right to send it, and says why.
        @Test func aFailedClickKeepsTheLastResult() async throws {
            let setup = try await offered(refusesPartThree: true)
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let first = try await see(setup)
            setup.model.toggleListingPart(3)
            #expect(setup.model.listingOfferButton == .preparing)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(try ready(setup.model) == first)
            #expect(setup.model.currentListingPreparation?.kept == [2])
            #expect(setup.model.currentListingPreparation?.problem == PhotoInstructionText.tooSmallLine(180))
            #expect(isGenerate(setup.model.listingOfferButton))
        }

        // MARK: Seeing the result

        /// Generate waits for the very image it would send to be drawn, after Prepare Photo and after each click.
        @Test func generateWaitsUntilThePreparedImageIsDrawn() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let first = try ready(setup.model)
            #expect(setup.model.listingOfferButton == .preparing)
            setup.model.confirmGeneration()
            #expect(setup.model.listingSheet != nil && setup.model.listingTasks.isEmpty)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            setup.model.toggleListingPart(1)
            await setup.model.waitForListingPrompt(setup.id)
            // The image before, drawn again, is not the one to be sent.
            setup.model.listingPreparedPhotoShown(first.file)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingOfferButton == .preparing)
            setup.model.confirmGeneration()
            #expect(setup.model.listingSheet != nil && setup.model.listingTasks.isEmpty)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
        }

        /// A second click landing as the image appears finds Generate still off, and Return never presses it.
        @Test func aDoubledPressOnPrepareNeverGenerates() async throws {
            #expect(StudioModel.preparedPhotoPause == .seconds(1))
            let held = try await offered(seenDelay: .seconds(600))
            await chooseBusy(held)
            held.model.prepareListingPhoto()
            await held.model.waitForListingPrompt(held.id)
            held.model.listingPreparedPhotoShown(try ready(held.model).file)
            try await Task.sleep(for: .milliseconds(50))
            #expect(held.model.listingOfferButton == .preparing)
            held.model.confirmGeneration()
            #expect(held.model.listingSheet != nil && held.model.listingTasks.isEmpty)
            held.model.cancelListing()

            let setup = try await offered()
            #expect(setup.model.listingOfferTakesReturn(for: try #require(setup.model.listingSheet)))
            await chooseBusy(setup)
            #expect(setup.model.listingOfferTakesReturn(for: try #require(setup.model.listingSheet)))
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(!setup.model.listingOfferTakesReturn(for: try #require(setup.model.listingSheet)))
        }

        @Test func anImageThatCannotBeDrawnIsNotSent() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            setup.model.listingPreparedPhotoUnreadable(try ready(setup.model).file)
            #expect(setup.model.listingPreparation == .failed(PhotoPreparationError.unreadable.description))
            #expect(setup.model.currentListingPreparation?.prepared == nil)
            #expect(setup.model.listingOfferButton == .prepare)
            setup.model.confirmGeneration()
            #expect(setup.model.listingSheet != nil && setup.model.listingTasks.isEmpty)
        }

        /// The last image reported undrawable while a click prepares again: it never comes back when the click fails.
        @Test func anUndrawableImageReportedDuringAClickIsForgotten() async throws {
            let setup = try await offered(refusesPartThree: true)
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let blank = try ready(setup.model)
            setup.model.toggleListingPart(3)
            #expect(setup.model.listingPreparation == .preparing)
            setup.model.listingPreparedPhotoUnreadable(blank.file)
            #expect(setup.model.currentListingPreparation?.prepared == nil)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .failed(PhotoInstructionText.tooSmallLine(180)))
            #expect(setup.model.listingOfferButton == .prepare)
        }

        /// The sheet itself, in a window never shown, reports each image it draws, and one it cannot decode.
        @Test func theSheetReportsTheImageItDraws() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let window = try hostSheet(setup.model)
            defer { window.contentView = nil }
            try await waitUntil { self.isGenerate(setup.model.listingOfferButton) }
            setup.model.toggleListingPart(1)
            #expect(setup.model.listingOfferButton == .preparing)
            try await waitUntil { self.isGenerate(setup.model.listingOfferButton) }
            #expect(try ready(setup.model).kept == [1, 2])

            let text = directory.appending(path: "not-an-image.png")
            try Data("not an image".utf8).write(to: text)
            let broken = try await offered(cutOut: text)
            await chooseBusy(broken)
            broken.model.prepareListingPhoto()
            await broken.model.waitForListingPrompt(broken.id)
            let other = try hostSheet(broken.model)
            defer { other.contentView = nil }
            try await waitUntil {
                broken.model.listingPreparation == .failed(PhotoPreparationError.unreadable.description)
            }
        }

        private struct HostedSheet: View {
            let model: StudioModel
            var body: some View {
                if let row = model.listingSheet { ListingSheet(model: model, state: row) }
            }
        }

        private func hostSheet(_ model: StudioModel) throws -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 800), styleMask: [.titled], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: HostedSheet(model: model))
            window.contentView?.layoutSubtreeIfNeeded()
            return window
        }

        @Test func togglingAPartPreparesAgainWithoutTheModel() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let first = try ready(setup.model)
            #expect(first.kept == [2])
            let calls = setup.instructor.calls
            setup.model.toggleListingPart(atX: 0.1, y: 0.2)
            // The image before stays in view, with the parts now asked for, and a second click adds to them.
            #expect(setup.model.listingPreparation == .preparing)
            #expect(setup.model.currentListingPreparation?.prepared == first)
            #expect(setup.model.currentListingPreparation?.kept == [1, 2])
            setup.model.toggleListingPart(3)
            await setup.model.waitForListingPrompt(setup.id)
            let second = try ready(setup.model)
            #expect(second.kept == [1, 2, 3])
            #expect(second.file != first.file)
            #expect(setup.instructor.calls == calls)
            // A click outside every part changes nothing.
            setup.model.toggleListingPart(atX: 0.99, y: 0.01)
            #expect(try ready(setup.model) == second)
        }

        @Test func droppingTheLastPartIsRefused() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let prepared = try ready(setup.model)
            #expect(prepared.kept == [2])
            setup.model.toggleListingPart(2)
            #expect(try ready(setup.model) == prepared)
            #expect(setup.model.currentListingPreparation?.kept == [2])
        }

        @Test func aPhotoThatCannotBePreparedSaysWhy() async throws {
            let setup = try await offered(shortSide: 180)
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .failed(PhotoInstructionText.tooSmallLine(180)))
            #expect(setup.model.listingOfferButton == .prepare)
            // The original is a way on.
            setup.model.useOriginalListingPhoto()
            #expect(isGenerate(setup.model.listingOfferButton))
        }

        @Test func useTheOriginalClearsTheBoxAndThePreparation() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            setup.model.useOriginalListingPhoto()
            #expect(setup.model.listingInstruction(for: setup.id).isEmpty)
            #expect(setup.model.listingPreparation == .idle)
            #expect(isGenerate(setup.model.listingOfferButton))
            // Choosing the photo again does not fill the box again.
            setup.model.selectListingPhoto(Self.cleanPhoto)
            await chooseBusy(setup)
            #expect(setup.model.listingInstruction(for: setup.id).isEmpty)
        }

        // MARK: Generating

        @Test func generatingAfterPreparingSendsThePreparedFile() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let prepared = try await see(setup)
            // Every place in the line taken, so the row's consent waits where the test can read it.
            for _ in 0..<GenerationLine<UUID>.standardLimit { _ = setup.model.generationLine.request(UUID()) }
            setup.model.confirmGeneration()
            await setup.model.waitForListing()
            let consent = try #require(setup.model.listingConsents[setup.id])
            #expect(consent.photo == prepared.file)
            #expect(consent.input == prepared.input)
            #expect(setup.generator.submitCount == 0)
        }

        @Test func endingTheRowForgetsItsWords() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.cancelListing()
            #expect(setup.model.listingPrompts.isEmpty)
            #expect(setup.model.listingPromptWork.isEmpty)
        }
    }
#endif
