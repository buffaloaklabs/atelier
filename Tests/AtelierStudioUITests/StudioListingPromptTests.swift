#if os(macOS)
    import AtelierCore
    import Foundation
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

        /// A row opened at its offer, the clean photo chosen, its box filled as far as it goes.
        private func offered(
            isGated: Bool = false, hasFinder: Bool = true, shortSide: Int = 1024, isOff: Bool = false
        ) async throws -> Setup {
            let clean = PhotoStats(pixelWidth: 1600, pixelHeight: 1600, borderWhiteness: 0.99, coverage: 0.45)
            let room = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)
            let scripted = try ScriptedListingServices(
                script: ListingScript(
                    page: Self.page, withoutPageModels: true, photoStats: [room, clean], kind: .armchair),
                fixtures: try FixtureCatalog(), assets: assets, catalogURL: directory.appending(path: "catalog"))
            let instructor = StandInPhotoInstructor([
                "a-1600.jpg": PhotoReading(
                    instruction: Self.suggestion, keep: [2], needsEdit: false, model: "stand-in")
            ])
            let gate = Gate()
            var services = scripted.services
            if hasFinder {
                services.subjects = StandInSubjectFinder(
                    ["a-1600.jpg": Self.busy, "b-1600.jpg": Self.single], cutOut: assets.productPhoto,
                    shortSide: shortSide)
            }
            services.instructor = isGated ? GatedInstructor(inner: instructor, gate: gate) : instructor
            let model = StudioModel(
                house: house, playbook: nil, pieceExtractor: ScriptedKindExtractor(kind: .armchair),
                listingSuggestionDelay: .zero)
            model.photoInstructionSetting = PhotoInstructionSetting(defaults: UserDefaults(suiteName: suiteName))
            if isOff { model.photoInstructionSetting.turnOff() }
            model.listingServices = services
            let id = try #require(model.startListing(url: Self.url))
            await model.waitForListing()
            model.openListingRow(id)
            await model.waitForListingPrompt(id)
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

        /// A photo passed over while another's call is made waits for it, and the answer goes to the photo asked about.
        @Test func oneSuggestionCallIsMadeAtATime() async throws {
            let setup = try await offered(isGated: true)
            setup.model.selectListingPhoto(Self.busyPhoto)
            try await waitUntil { setup.instructor.calls == 1 }
            setup.model.selectListingPhoto(Self.cleanPhoto)
            setup.model.selectListingPhoto(Self.busyPhoto)
            setup.model.selectListingPhoto(Self.cleanPhoto)
            await setup.gate.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.instructor.calls == 1)
            #expect(setup.model.listingInstruction(for: setup.id).isEmpty)
            setup.model.selectListingPhoto(Self.busyPhoto)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.suggestion)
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
            _ = try ready(setup.model)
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
            let prepared = try ready(setup.model)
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
