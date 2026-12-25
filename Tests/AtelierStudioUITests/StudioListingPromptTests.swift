#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The instructions with a generation's photo in the listing sheet, and its paid edit (decisions 1335 and 1339),
    /// over scripted services and the stand-in finder, instructor and editor: no Vision, model, page, edit or
    /// generation is real.
    @MainActor
    final class StudioListingPromptTests {
        private let house: House
        private let directory: URL
        private let assets: ScriptedListingServices.Assets
        private let suiteName = "StudioListingPromptTests-\(UUID().uuidString)"

        /// This test process's folder of made-up photos and models, removed as the process ends.
        private nonisolated static let madeUpFolder = FileManager.default.temporaryDirectory.appending(
            path: "StudioListingPromptTests-assets-\(UUID().uuidString)")

        /// The made-up photos and models, drawn once for the suite and off the main actor, since no test changes them.
        private static let madeUp = Task.detached {
            atexit { try? FileManager.default.removeItem(at: StudioListingPromptTests.madeUpFolder) }
            return try ListingScriptAssets.write(into: madeUpFolder)
        }

        init() async throws {
            assets = try await Self.madeUp.value
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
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

        /// Holds every edit until it is opened or canceled, then answers as `inner` does.
        private struct HeldEditor: PhotoEditing {
            private final class Latch: Sendable {
                let isOpen = Mutex(false)
            }

            let inner: StandInPhotoEditor
            private let latch = Latch()
            var service: String { inner.service }
            var model: String { inner.model }

            init(inner: StandInPhotoEditor) { self.inner = inner }

            func open() { latch.isOpen.withLock { $0 = true } }
            func estimate() -> Money { inner.estimate() }

            func submit(photo: URL, instruction: String) async throws(GenerationError) -> SubmittedGeneration {
                try await inner.submit(photo: photo, instruction: instruction)
            }

            func waitForEdit(_ task: SubmittedGeneration, into folder: URL) async throws(GenerationError)
                -> EditedPhoto
            {
                while !latch.isOpen.withLock({ $0 }) {
                    if Task.isCancelled { throw .canceled }
                    try? await Task.sleep(for: .milliseconds(5))
                }
                return try await inner.waitForEdit(task, into: folder)
            }
        }

        /// Costs twice as much once `raisePrice()` is called, and otherwise answers as `inner` does.
        private final class RepricedEditor: PhotoEditing {
            private let isRaised = Mutex(false)
            let inner: StandInPhotoEditor
            var service: String { inner.service }
            var model: String { inner.model }

            init(inner: StandInPhotoEditor) { self.inner = inner }

            func raisePrice() { isRaised.withLock { $0 = true } }

            func estimate() -> Money {
                let price = inner.estimate()
                return isRaised.withLock { $0 } ? Money(amount: price.amount * 2, currency: price.currency) : price
            }

            func submit(photo: URL, instruction: String) async throws(GenerationError) -> SubmittedGeneration {
                try await inner.submit(photo: photo, instruction: instruction)
            }

            func waitForEdit(_ task: SubmittedGeneration, into folder: URL) async throws(GenerationError)
                -> EditedPhoto
            {
                try await inner.waitForEdit(task, into: folder)
            }
        }

        /// Refuses the first generation with `refusal`, then answers as `inner` does.
        private final class RefusingOnceGenerator: ModelGenerating {
            private let hasRefused = Mutex(false)
            let inner: StandInGenerator
            let refusal: GenerationError
            var service: String { inner.service }

            init(inner: StandInGenerator, refusal: GenerationError) {
                self.inner = inner
                self.refusal = refusal
            }

            func estimate(_ options: GenerationOptions) -> Money { inner.estimate(options) }

            func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
                let refuses = hasRefused.withLock { refused in
                    defer { refused = true }
                    return !refused
                }
                if refuses { throw refusal }
                return try await inner.submit(photo: photo, options: options)
            }

            func wait(
                for task: SubmittedGeneration, into folder: URL,
                progress: @escaping @Sendable (GenerationProgress) -> Void
            ) async throws(GenerationError) -> GeneratedModel {
                try await inner.wait(for: task, into: folder, progress: progress)
            }
        }

        /// A month's cap the owner raises, as Settings does while an import waits.
        private final class RisingCap: GenerationSpending {
            private let current: Mutex<StandInSpending>

            init(capUSD: Decimal) { current = Mutex(StandInSpending(capUSD: capUSD)) }

            var reservations: Int { current.withLock { $0 }.reservations }
            func raise(to capUSD: Decimal) { current.withLock { $0 = StandInSpending(capUSD: capUSD) } }

            func monthToDate() async throws(SpendingError) -> Money {
                try await current.withLock { $0 }.monthToDate()
            }
            func cap() async throws(SpendingError) -> Money { try await current.withLock { $0 }.cap() }
            func reserve(estimate: Money, service: String) async throws(SpendingError) -> SpendingReservation {
                try await current.withLock { $0 }.reserve(estimate: estimate, service: service)
            }
            func settle(_ reservation: SpendingReservation, cost: Money) async {
                await current.withLock { $0 }.settle(reservation, cost: cost)
            }
            func release(_ reservation: SpendingReservation) async {
                await current.withLock { $0 }.release(reservation)
            }
        }

        private struct Setup {
            var model: StudioModel
            var id: UUID
            var instructor: StandInPhotoInstructor
            var gate: Gate
            var generator: StandInGenerator
            var spending: StandInSpending
        }

        /// A row opened at its offer, the clean photo chosen, its box filled as far as it goes. With `bothBusy` that
        /// photo needs instructions too, and its suggestion may still be under way.
        private func offered(
            isGated: Bool = false, hasFinder: Bool = true, shortSide: Int = 1024, isOff: Bool = false,
            bothBusy: Bool = false, refusesPartThree: Bool = false, cutOut: URL? = nil, seenDelay: Duration = .zero,
            generator: ListingScript.Generator = .done, busyParts: PhotoSubjects = StudioListingPromptTests.busy,
            editor: (any PhotoEditing)? = nil, needsEdit: Bool = false, refusal: GenerationError? = nil,
            spending: (any GenerationSpending)? = nil, catalog: String = UUID().uuidString
        ) async throws -> Setup {
            let clean = PhotoStats(pixelWidth: 1600, pixelHeight: 1600, borderWhiteness: 0.99, coverage: 0.45)
            let room = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)
            let scripted = try ScriptedListingServices(
                script: ListingScript(
                    page: Self.page, withoutPageModels: true, generator: generator, photoStats: [room, clean],
                    kind: .armchair),
                fixtures: try FixtureCatalog(), assets: assets, catalogURL: directory.appending(path: catalog))
            let instructor = StandInPhotoInstructor([
                "a-1600.jpg": PhotoReading(
                    instruction: Self.suggestion, keep: [2], needsEdit: needsEdit, model: "stand-in"),
                "b-1600.jpg": PhotoReading(
                    instruction: Self.otherSuggestion, keep: [2], needsEdit: false, model: "stand-in"),
            ])
            let gate = Gate()
            var services = scripted.services
            if hasFinder {
                let finder = StandInSubjectFinder(
                    ["a-1600.jpg": busyParts, "b-1600.jpg": bothBusy ? Self.busy : Self.single],
                    cutOut: cutOut ?? assets.productPhoto, shortSide: shortSide)
                services.subjects = refusesPartThree ? PartThreeTooSmall(inner: finder) : finder
            }
            services.instructor = isGated ? GatedInstructor(inner: instructor, gate: gate) : instructor
            services.editor = editor
            if let refusal {
                services.generator = scripted.generator.map { RefusingOnceGenerator(inner: $0, refusal: refusal) }
            }
            if let spending { services.spending = spending }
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
                model: model, id: id, instructor: instructor, gate: gate, generator: try #require(scripted.generator),
                spending: scripted.spending)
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
            try await useTheOriginal(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
        }

        @Test func useTheOriginalClearsTheBoxAndThePreparation() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            try await useTheOriginal(setup)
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

        // MARK: The paid edit (decision 1339)

        private func finishing() -> StandInPhotoEditor { StandInPhotoEditor(.done(assets.productPhoto)) }

        /// The busy photo chosen, and prepared as a cut-out when asked, with `editor` available.
        private func readyToEdit(
            _ editor: (any PhotoEditing)?, isPrepared: Bool = false, seenDelay: Duration = .zero,
            needsEdit: Bool = false, catalog: String = UUID().uuidString
        ) async throws -> Setup {
            let setup = try await offered(
                seenDelay: seenDelay, editor: editor, needsEdit: needsEdit, catalog: catalog)
            await chooseBusy(setup)
            if isPrepared {
                setup.model.prepareListingPhoto()
                await setup.model.waitForListingPrompt(setup.id)
                try await see(setup)
            }
            return setup
        }

        /// Use the Original, and the rest its press leaves Generate in.
        private func useTheOriginal(_ setup: Setup) async throws {
            setup.model.useOriginalListingPhoto()
            try await waitUntil { self.isGenerate(setup.model.listingOfferButton) }
        }

        /// The month's spend the footer shows.
        private func monthShown(_ setup: Setup) -> String? {
            guard case .offer(let offer, _)? = setup.model.listingRow(setup.id)?.phase else { return nil }
            return offer.monthToDate.words
        }

        private func capShown(_ setup: Setup) -> String? {
            guard case .offer(let offer, _)? = setup.model.listingRow(setup.id)?.phase else { return nil }
            return offer.cap.words
        }

        @Test func withNoEditorThereIsNoEditButton() async throws {
            let setup = try await readyToEdit(nil)
            #expect(setup.model.listingEditEstimate == nil)
            #expect(!setup.model.canEditListingPhoto)
            setup.model.editListingPhoto()
            #expect(setup.model.listingPreparation == .idle)
            #expect(setup.spending.reservations == 0)
        }

        @Test func theEditButtonNamesItsPrice() async throws {
            let setup = try await readyToEdit(finishing(), needsEdit: true)
            let price = try #require(setup.model.listingEditEstimate)
            #expect(PhotoInstructionText.editButton(price) == "Edit with Tripo for $0.05")
            #expect(setup.model.canEditListingPhoto)
            #expect(!setup.model.isListingEditProminent)
            // Beside "Cutting out can't remove something that covers the product." it is the prominent one.
            setup.model.prepareListingPhoto()
            #expect(!setup.model.canEditListingPhoto)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(try ready(setup.model).notes == [PhotoInstructionText.cannotCutOutLine])
            #expect(setup.model.isListingEditProminent)
            // Off until the image is seen, so a click meant for Prepare Photo never pays.
            #expect(!setup.model.canEditListingPhoto)
            try await see(setup)
            #expect(setup.model.canEditListingPhoto)
            // With no words there is nothing to carry out.
            setup.model.setListingInstruction("  ")
            #expect(!setup.model.canEditListingPhoto)
        }

        @Test func editingShowsTheResultAndThenGenerate() async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor, isPrepared: true)
            setup.model.editListingPhoto()
            #expect(setup.model.listingPreparation == .editing)
            #expect(setup.model.listingOfferButton == .preparing)
            #expect(
                setup.model.importStatus(try #require(setup.model.listingSheet))
                    == .working("Tripo is editing the photo…"))
            await setup.model.waitForListingPrompt(setup.id)
            let edited = try ready(setup.model)
            #expect(edited.notes == ["Edited by Tripo. Check that the product itself is unchanged."])
            #expect(edited.subjects == nil && edited.input.method == .edit)
            #expect(editor.submissions.map(\.photo) == [edited.source])
            // Drawn and seen before it can be sent, and Return never sends it.
            #expect(setup.model.listingOfferButton == .preparing)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(!setup.model.listingOfferTakesReturn(for: try #require(setup.model.listingSheet)))
            for _ in 0..<GenerationLine<UUID>.standardLimit { _ = setup.model.generationLine.request(UUID()) }
            setup.model.confirmGeneration()
            await setup.model.waitForListing()
            let consent = try #require(setup.model.listingConsents[setup.id])
            #expect(consent.photo == edited.file && consent.input == edited.input)
        }

        @Test func aFailedEditSaysWhyAndKeepsTheCutOut() async throws {
            let setup = try await readyToEdit(StandInPhotoEditor(.refuses), isPrepared: true)
            let cutOut = try ready(setup.model)
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(try ready(setup.model) == cutOut)
            #expect(setup.model.currentListingPreparation?.kept == cutOut.kept)
            #expect(
                setup.model.currentListingPreparation?.problem
                    == "Nothing was charged: Tripo refused the edit (2010): made-up refusal")
            #expect(isGenerate(setup.model.listingOfferButton))
            // With no cut-out the reason stands alone, and the words can still be cut out or edited.
            let bare = try await readyToEdit(StandInPhotoEditor(.losesItsAnswer))
            bare.model.editListingPhoto()
            await bare.model.waitForListingPrompt(bare.id)
            guard case .failed(let reason) = bare.model.listingPreparation else {
                Issue.record("expected a failure")
                return
            }
            #expect(reason.hasSuffix("It is counted as charged."))
            #expect(bare.model.listingOfferButton == .prepare)
            #expect(bare.model.canEditListingPhoto)
            #expect(monthShown(bare) == "$0.05")
        }

        /// Tripo is busy: the edit costs nothing, and the words, the photo and the cut-out stay for another press
        /// (decision 1341).
        @Test func aBusyEditLeavesEverythingForAnotherPress() async throws {
            let setup = try await readyToEdit(StandInPhotoEditor(.busy), isPrepared: true)
            let cutOut = try ready(setup.model)
            let words = setup.model.listingInstruction(for: setup.id)
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(try ready(setup.model) == cutOut)
            #expect(setup.model.listingInstruction(for: setup.id) == words)
            #expect(setup.model.currentListingPreparation?.problem == GenerationError.busyLine)
            #expect(setup.model.canEditListingPhoto && !setup.model.hasPaidListingEdit)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(setup.spending.released == 1 && monthShown(setup) == "$0.00")
        }

        /// A busy generation comes back to its offer, the prepared photo with it, and the next press generates
        /// (decision 1341).
        /// So does one refused for a missing key or by the service before it charged (decision 1820).
        @Test(arguments: [
            GenerationError.busy, .noKey(.missing(.tripo)), .rejected(code: 2010, message: "Not enough credits."),
        ])
        func aRefusedGenerationComesBackToItsOffer(refusal: GenerationError) async throws {
            let setup = try await offered(refusal: refusal)
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let prepared = try await see(setup)
            setup.model.confirmGeneration()
            await setup.model.waitForListing()
            #expect(
                setup.model.listingRow(setup.id).map(setup.model.importStatus) == .needsYou(.choosePhoto))
            #expect(setup.model.notice?.message == refusal.description)
            #expect(setup.spending.released == 1 && setup.generator.submitCount == 0)
            #expect(setup.model.generationLine.running.isEmpty && setup.model.listingConsents.isEmpty)
            setup.model.openListingRow(setup.id)
            #expect(setup.model.listingSheet?.problem == refusal.description)
            #expect(try ready(setup.model) == prepared)
            #expect(isGenerate(setup.model.listingOfferButton))
            setup.model.confirmGeneration()
            #expect(setup.model.listingRow(setup.id)?.problem == nil)
            await setup.model.waitForListing()
            #expect(setup.generator.submitCount == 1)
            #expect(
                setup.model.listingRow(setup.id).map(setup.model.importStatus) == .needsYou(.readyToPlace))
        }

        /// A generation the month's cap refuses comes back to its offer, the prepared photo with it. Once the owner
        /// raises the cap, opening the import shows the new one and Generate goes on (decision 1820).
        @Test func aGenerationAtTheCapGoesOnOnceTheCapIsRaised() async throws {
            let spending = RisingCap(capUSD: 0)
            let setup = try await offered(spending: spending)
            await chooseBusy(setup)
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let prepared = try await see(setup)
            setup.model.confirmGeneration()
            await setup.model.waitForListing()
            #expect(setup.model.listingRow(setup.id).map(setup.model.importStatus) == .needsYou(.choosePhoto))
            let problem = try #require(setup.model.listingRow(setup.id)?.problem)
            #expect(problem.contains("cap") && setup.model.notice?.message == problem)
            #expect(spending.reservations == 0 && setup.generator.submitCount == 0)
            #expect(setup.model.generationLine.running.isEmpty && setup.model.listingConsents.isEmpty)

            spending.raise(to: 25)
            setup.model.openListingRow(setup.id)
            await setup.model.listingMonthTask?.value
            #expect(capShown(setup) == "$25.00")
            #expect(try ready(setup.model) == prepared)
            #expect(isGenerate(setup.model.listingOfferButton))
            setup.model.confirmGeneration()
            await setup.model.waitForListing()
            #expect(spending.reservations == 1 && setup.generator.submitCount == 1)
            #expect(setup.model.listingRow(setup.id).map(setup.model.importStatus) == .needsYou(.readyToPlace))
        }

        /// A second press while the edit runs, or just after it ended, pays for nothing; a later one is a new consent.
        @Test func aDoubledPressMakesOneEdit() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.editListingPhoto()
            setup.model.prepareListingPhoto()
            #expect(setup.model.listingPreparation == .editing)
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(editor.inner.submissions.count == 1 && setup.spending.reservations == 1)
            // Off again until the edit is seen; then another press is another edit.
            #expect(!setup.model.canEditListingPhoto)
            let first = try await see(setup)
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(editor.inner.submissions.count == 2 && setup.spending.reservations == 2)
            #expect(try ready(setup.model).file != first.file)

            let refused = StandInPhotoEditor(.refuses)
            let quick = try await readyToEdit(refused, seenDelay: .seconds(600))
            quick.model.editListingPhoto()
            try await waitUntil {
                if case .failed = quick.model.listingPreparation { true } else { false }
            }
            #expect(!quick.model.canEditListingPhoto)
            quick.model.editListingPhoto()
            #expect(refused.submissions.count == 1)
            quick.model.cancelListing()
        }

        /// Parts cannot be clicked while an edit runs.
        @Test func thePartsAreOffWhileAnEditRuns() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor, isPrepared: true)
            setup.model.editListingPhoto()
            setup.model.toggleListingPart(1)
            #expect(setup.model.listingPreparation == .editing)
            #expect(setup.model.currentListingPreparation?.kept == [2])
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(try ready(setup.model).input.method == .edit)
        }

        /// The words changed while the edit runs: its result is not shown for them, is paid for, and comes back with
        /// its own words without paying again.
        @Test func anEditForAnEarlierInstructionIsDropped() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.setListingInstruction("Remove the plant")
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.setListingInstruction("Remove the table")
            #expect(setup.model.listingPreparation == .idle)
            #expect(setup.model.listingEditLine == PhotoInstructionText.editingOtherLine)
            // Nothing else is prepared or edited meanwhile.
            #expect(setup.model.listingOfferButton == .preparing)
            #expect(!setup.model.canEditListingPhoto)
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .idle)
            #expect(setup.model.listingOfferButton == .prepare)
            #expect(
                setup.model.listingKeptEditLine
                    == "An edit you paid for is not shown. Show the Edit puts these words back: Remove the plant")
            #expect(setup.model.listingEditLine == nil)
            #expect(monthShown(setup) == "$0.05")
            setup.model.setListingInstruction("Remove the plant ")
            #expect(try ready(setup.model).input.method == .edit)
            #expect(setup.model.listingKeptEditLine == nil)
            #expect(setup.model.listingOfferButton == .preparing)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(setup.spending.reservations == 1)
        }

        /// Another photo chosen while the edit runs: the result waits for its own photo.
        @Test func anEditWaitsForItsPhoto() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.selectListingPhoto(Self.cleanPhoto)
            #expect(setup.model.listingPreparation == .idle)
            // Back while it runs, it is shown running.
            setup.model.selectListingPhoto(Self.busyPhoto)
            #expect(setup.model.listingPreparation == .editing)
            setup.model.selectListingPhoto(Self.cleanPhoto)
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .idle)
            #expect(
                setup.model.listingKeptEditLine
                    == "An edit you paid for is not shown. Show the Edit brings back its photo.")
            await chooseBusy(setup)
            #expect(try ready(setup.model).input.method == .edit)
            #expect(setup.spending.reservations == 1)
        }

        /// The offer's month to date is read again after an edit.
        @Test func theFooterCountsTheEdit() async throws {
            let setup = try await readyToEdit(finishing())
            #expect(monthShown(setup) == "$0.00")
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(monthShown(setup) == "$0.05")
            // The next offer, rebuilt with the owner's photo, still counts it.
            setup.model.addOwnListingPhotos([assets.roomPhoto])
            await setup.model.waitForListing()
            #expect(monthShown(setup) == "$0.05")
        }

        @Test func useTheOriginalClearsTheEdit() async throws {
            let setup = try await readyToEdit(finishing())
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            try await useTheOriginal(setup)
            #expect(setup.model.listingInstruction(for: setup.id).isEmpty)
            #expect(setup.model.listingPreparation == .idle)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(setup.model.preparedListingPhoto(in: setup.id) == nil)
            #expect(setup.model.listingKeptEditLine == Self.keptLine(Self.suggestion))
        }

        // MARK: Edits paid for earlier (decision 1791)

        /// The records in the catalog `name`.
        private func records(_ name: String) -> [PendingGeneration] {
            LocalProductCatalog(url: directory.appending(path: name)).pendingGenerations(now: .distantPast)
        }

        /// An import stopped while Tripo edits its photo: the product's next offer downloads the edit for nothing and
        /// holds it with the others, and Generate can send it.
        @Test func anEditLeftBehindComesBackWithTheNextOffer() async throws {
            let held = HeldEditor(inner: finishing())
            let first = try await readyToEdit(held, catalog: "left")
            first.model.editListingPhoto()
            try await waitUntil { self.records("left").first?.isConfirmed == true }
            first.model.cancelListing()
            try await waitUntil { first.model.listingRow(first.id) == nil }
            #expect(first.spending.reservations == 1 && first.spending.settled.isEmpty)

            let editor = finishing()
            let later = try await offered(editor: editor, catalog: "left")
            #expect(editor.submissions.isEmpty && later.spending.reservations == 0)
            #expect(later.spending.settled.map(\.words) == ["$0.05"])
            #expect(later.model.listingEditToDownload == nil && later.model.listingFetchNote == nil)
            // Another photo is chosen, which nothing takes away.
            #expect(later.model.listingPreparation == .idle)
            #expect(
                later.model.listingKeptEditLine
                    == "An edit you paid for is not shown. Show the Edit brings back its photo and these words: "
                    + Self.suggestion)
            later.model.showListingEdit()
            #expect(try ready(later.model).input.edit?.requestID == "made-up-edit-1")
            #expect(later.model.hasPaidListingEdit)
            try await see(later)
            #expect(isGenerate(later.model.listingOfferButton))
        }

        /// Paid for and not downloaded: the sheet offers it for nothing, the same edit is not sold again, other words
        /// are, and giving it up leaves it counted.
        @Test func anEditNotDownloadedIsOfferedForNothing() async throws {
            let editor = StandInPhotoEditor(.losesTheImage)
            let setup = try await readyToEdit(editor, catalog: "lost-image")
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let line = PhotoInstructionText.editToDownloadLine(words: Self.suggestion)
            #expect(setup.model.listingEditToDownload?.words == line)
            #expect(setup.model.listingEditToDownload?.isFetching == false)
            #expect(!setup.model.canEditListingPhoto)
            setup.model.editListingPhoto()
            #expect(editor.submissions.count == 1)
            setup.model.setListingInstruction("Remove the plant")
            #expect(setup.model.canEditListingPhoto)
            setup.model.setListingInstruction(Self.suggestion)
            #expect(!setup.model.canEditListingPhoto)

            setup.model.downloadListingEdit()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingFetchNote?.contains("the connection was lost") == true)
            #expect(setup.model.listingEditToDownload?.words == line)
            #expect(setup.spending.reservations == 1 && setup.spending.settled.isEmpty)

            setup.model.discardListingEdit()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingEditToDownload == nil && setup.model.listingFetchNote == nil)
            #expect(setup.spending.settled.map(\.words) == ["$0.05"] && monthShown(setup) == "$0.05")
            #expect(records("lost-image").isEmpty)
            #expect(setup.model.canEditListingPhoto)
        }

        /// A lost answer is told once when the product is next offered, and nothing is downloaded or sent.
        @Test func aLostAnswerIsToldOnceWithTheNextOffer() async throws {
            let first = try await readyToEdit(StandInPhotoEditor(.losesItsAnswer), catalog: "lost-answer")
            first.model.editListingPhoto()
            await first.model.waitForListingPrompt(first.id)
            #expect(first.model.listingEditToDownload == nil)
            let editor = finishing()
            let second = try await offered(editor: editor, catalog: "lost-answer")
            #expect(second.model.listingFetchNote == PhotoInstructionText.editLostLine)
            #expect(second.spending.settled.map(\.words) == ["$0.05"])
            let third = try await offered(editor: editor, catalog: "lost-answer")
            #expect(third.model.listingFetchNote == nil)
            #expect(editor.submissions.isEmpty && records("lost-answer").isEmpty)
        }

        /// A launch makes no row of an edit's record: it has no model to wait for.
        @Test func aLaunchLeavesAnEditForItsProductsOffer() async throws {
            let setup = try await readyToEdit(StandInPhotoEditor(.losesTheImage), catalog: "launch")
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(records("launch").count == 1)
            let next = StudioModel(house: house, playbook: nil)
            next.listingServices = setup.model.listingServices
            next.resumePendingGenerations()
            #expect(next.listingRows.isEmpty)
        }

        private static func keptLine(_ words: String) -> String {
            "An edit you paid for is not shown. Show the Edit puts these words back: \(words)"
        }

        /// The edit in view, before it was seen, from `words`.
        private func expectEditShown(
            _ setup: Setup, _ file: URL, words: String, sourceLocation: SourceLocation = #_sourceLocation
        ) throws {
            #expect(try ready(setup.model).file == file, sourceLocation: sourceLocation)
            #expect(setup.model.listingInstruction(for: setup.id) == words, sourceLocation: sourceLocation)
            #expect(setup.model.listingOfferButton == .preparing, sourceLocation: sourceLocation)
        }

        /// One typed character takes a paid edit out of view: the sheet says so, and Show the Edit brings the words and
        /// the image back, to be drawn and seen again, with nothing sent or reserved.
        @Test func typingAwayFromAnEditOffersItBackForNothing() async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingKeptEditLine == nil)
            let edited = try await see(setup)
            setup.model.setListingInstruction(Self.suggestion + "x")
            #expect(setup.model.listingKeptEditLine == Self.keptLine(Self.suggestion))
            setup.model.showListingEdit()
            try expectEditShown(setup, edited.file, words: Self.suggestion)
            #expect(setup.model.listingKeptEditLine == nil)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            // Emptying the box loses nothing either.
            setup.model.useOriginalListingPhoto()
            setup.model.showListingEdit()
            try expectEditShown(setup, edited.file, words: Self.suggestion)
            #expect(editor.submissions.count == 1 && setup.spending.reservations == 1)
        }

        /// The line is about the photo chosen now, not the one chosen when the edit ended.
        @Test func theKeptEditsLineFollowsTheChosenPhoto() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.setListingInstruction("Keep the chair")
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingKeptEditLine == Self.keptLine(Self.suggestion))
            setup.model.selectListingPhoto(Self.cleanPhoto)
            #expect(
                setup.model.listingKeptEditLine
                    == "An edit you paid for is not shown. Show the Edit brings back its photo and these words: "
                    + Self.suggestion)
            setup.model.showListingEdit()
            guard case .offer(_, let selected)? = setup.model.listingSheet?.phase else {
                Issue.record("expected an offer")
                return
            }
            #expect(selected == Self.busyPhoto)
            #expect(try ready(setup.model).input.method == .edit)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.suggestion)
            #expect(setup.model.listingInstruction(for: setup.id) != "Keep the chair")
            #expect(editor.inner.submissions.count == 1 && setup.spending.reservations == 1)
        }

        /// A failure out of view is told once in the window, and in the sheet only beside its own photo and words.
        @Test func aFailedEditsLineStaysWithItsPhotoAndWords() async throws {
            let setup = try await readyToEdit(StandInPhotoEditor(.losesItsAnswer))
            setup.model.editListingPhoto()
            setup.model.setListingInstruction("Keep the chair")
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingEditLine == nil && setup.model.listingKeptEditLine == nil)
            let reason = try #require(setup.model.notice?.message)
            #expect(reason.hasSuffix("It is counted as charged."))
            setup.model.selectListingPhoto(Self.cleanPhoto)
            #expect(setup.model.listingEditLine == nil)
            await chooseBusy(setup)
            #expect(setup.model.listingEditLine == nil)
            setup.model.setListingInstruction(Self.suggestion)
            #expect(setup.model.listingEditLine == reason)
        }

        /// Every edit paid for is kept, another press included, and Show the Edit steps through them.
        @Test func everyPaidEditCanBeShown() async throws {
            let setup = try await readyToEdit(finishing())
            #expect(!setup.model.hasPaidListingEdit)
            var files: [URL] = []
            for _ in 0..<3 {
                setup.model.editListingPhoto()
                await setup.model.waitForListingPrompt(setup.id)
                files.append(try await see(setup).file)
            }
            #expect(setup.model.hasPaidListingEdit)
            let price = try #require(setup.model.listingEditEstimate)
            #expect(PhotoInstructionText.editButton(price, isAgain: true) == "Edit Again with Tripo for $0.05")
            #expect(setup.model.listingKeptEditLine == "2 edits you paid for are not shown.")
            for expected in [files[1], files[0], files[2]] {
                setup.model.showListingEdit()
                try expectEditShown(setup, expected, words: Self.suggestion)
            }
            // Other words have no edit of their own; the newest comes first from there.
            setup.model.setListingInstruction("Keep the chair")
            #expect(!setup.model.hasPaidListingEdit)
            setup.model.showListingEdit()
            try expectEditShown(setup, files[2], words: Self.suggestion)
            #expect(setup.spending.reservations == 3)
        }

        /// Use the Cut-Out: the cut-out the words already have, seen again before it is sent, and the edit kept.
        @Test func useTheCutOutShowsTheOneTheWordsHave() async throws {
            let setup = try await readyToEdit(finishing(), isPrepared: true, needsEdit: true)
            let cutOut = try ready(setup.model)
            #expect(!setup.model.offersListingCutOut)
            #expect(setup.model.isListingEditProminent)
            setup.model.editListingPhoto()
            #expect(!setup.model.offersListingCutOut)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.offersListingCutOut)
            let edited = try await see(setup)
            setup.model.useListingCutOut()
            #expect(try ready(setup.model) == cutOut)
            #expect(setup.model.currentListingPreparation?.kept == cutOut.kept)
            #expect(setup.model.listingOfferButton == .preparing)
            #expect(!setup.model.offersListingCutOut)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            // Paid for already, so another edit is not pressed on the owner.
            #expect(!setup.model.isListingEditProminent && setup.model.canEditListingPhoto)
            #expect(setup.model.listingKeptEditLine == "An edit you paid for is not shown.")
            setup.model.showListingEdit()
            try expectEditShown(setup, edited.file, words: Self.suggestion)
            #expect(setup.spending.reservations == 1)
        }

        /// Away from an edit just drawn and back within the pause: the first drawing's pause does not count for the
        /// second, which is not drawn yet.
        @Test func anEditShownAgainWithinThePauseIsNotSeenYet() async throws {
            let setup = try await readyToEdit(finishing(), isPrepared: true, seenDelay: .milliseconds(200))
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            let edited = try ready(setup.model)
            setup.model.listingPreparedPhotoShown(edited.file)
            setup.model.useListingCutOut()
            setup.model.showListingEdit()
            #expect(try ready(setup.model).file == edited.file)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.currentListingPreparation?.seen == nil)
            #expect(setup.model.listingOfferButton == .preparing && !setup.model.canEditListingPhoto)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
        }

        /// Photos being added move the offer's photos, so Use the Cut-Out rests as Show the Edit does.
        @Test func useTheCutOutIsOffWhilePhotosAreAdded() async throws {
            let setup = try await readyToEdit(finishing())
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.canUseListingCutOut)
            setup.model.addOwnListingPhotos([assets.roomPhoto])
            #expect(setup.model.offersListingCutOut && !setup.model.canUseListingCutOut)
            setup.model.useListingCutOut()
            #expect(try ready(setup.model).input.method == .edit)
            await setup.model.waitForListing()
            await chooseBusy(setup)
            #expect(setup.model.canUseListingCutOut)
        }

        /// With no cut-out yet, Use the Cut-Out prepares one from the same words.
        @Test func useTheCutOutPreparesOneFromTheSameWords() async throws {
            let setup = try await readyToEdit(finishing())
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            setup.model.useListingCutOut()
            #expect(setup.model.listingPreparation == .preparing)
            await setup.model.waitForListingPrompt(setup.id)
            let cutOut = try ready(setup.model)
            #expect(cutOut.input.method == .cutOut && cutOut.instruction == Self.suggestion)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.suggestion)
            #expect(setup.model.listingKeptEditLine == "An edit you paid for is not shown.")
            #expect(setup.spending.reservations == 1)
        }

        @Test func aPhotoWithNothingToCutOutOffersNoCutOut() async throws {
            let setup = try await offered(busyParts: PhotoSubjects([]), editor: finishing())
            setup.model.selectListingPhoto(Self.busyPhoto)
            await setup.model.waitForListingPrompt(setup.id)
            setup.model.setListingInstruction("Keep the chair")
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(try ready(setup.model).input.method == .edit)
            #expect(!setup.model.offersListingCutOut)
        }

        /// The original is generated from while an edit runs: the edit ends with nowhere to be used.
        @Test func anEditThatEndsPastTheOfferSaysItWasNotUsed() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            try await useTheOriginal(setup)
            setup.model.confirmGeneration()
            await setup.model.waitForListing()
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.notice?.message == PhotoInstructionText.editUnusedLine)
        }

        /// The piece sheet opened over an offer goes back to it, so the edit is not lost.
        @Test func anEditThatEndsOverThePieceSheetIsKeptForTheOffer() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.continueToPlacing()
            #expect(setup.model.listingRow(setup.id)?.phase == .placing)
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.notice?.message == PhotoInstructionText.editReturnLine)
            setup.model.dismissPieceSheet()
            setup.model.openListingRow(setup.id)
            if setup.model.listingKeptEditLine != nil { setup.model.showListingEdit() }
            let edited = try ready(setup.model)
            #expect(edited.input.method == .edit)
            #expect(FileManager.default.fileExists(atPath: edited.file.path))
            #expect(monthShown(setup) == "$0.05")
        }

        /// A generation and an edit both running in one import: the quit names both, and Stop says both charges.
        @Test func stoppingAGenerationAndAnEditSaysBothCharges() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await offered(generator: .running, editor: editor)
            await chooseBusy(setup)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            try await useTheOriginal(setup)
            setup.model.confirmGeneration()
            try await waitUntil {
                if case .generating(let progress)? = setup.model.listingRow(setup.id)?.phase {
                    progress.fraction > 0
                } else {
                    false
                }
            }
            #expect(setup.model.quitQuestion == PhotoInstructionText.quitDuringBothLine)
            setup.model.stopListingRow(setup.id)
            let model = ListingFailure.canceledAfterCharge.description
            let edit = PhotoInstructionText.editFailure(.canceled, submitted: true)
            try await waitUntil {
                let said = setup.model.notice?.message ?? ""
                return said.contains(model) && said.contains(edit)
            }
        }

        /// An edit whose image cannot be drawn is not sent, and the cut-out before it comes back to be seen again.
        @Test func anEditThatCannotBeDrawnGivesWayToTheCutOut() async throws {
            let setup = try await readyToEdit(finishing(), isPrepared: true)
            let cutOut = try ready(setup.model)
            setup.model.editListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            setup.model.listingPreparedPhotoUnreadable(try ready(setup.model).file)
            #expect(try ready(setup.model) == cutOut)
            #expect(setup.model.currentListingPreparation?.kept == cutOut.kept)
            #expect(setup.model.currentListingPreparation?.problem == PhotoInstructionText.editUnreadableLine)
            #expect(setup.model.listingOfferButton == .preparing)
            try await see(setup)
            #expect(isGenerate(setup.model.listingOfferButton))
            // It is forgotten, so its words do not bring it back.
            let words = setup.model.listingInstruction(for: setup.id)
            setup.model.setListingInstruction("Keep the chair")
            setup.model.setListingInstruction(words)
            #expect(setup.model.listingPreparation == .idle)
        }

        /// Close leaves the edit running, and its result is there when the row is opened again.
        @Test func closingTheSheetLeavesTheEditRunning() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.closeListingSheet()
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            setup.model.openListingRow(setup.id)
            #expect(try ready(setup.model).input.method == .edit)
        }

        /// Stop Importing cancels an edit already sent, which stays counted, and says so as the row goes.
        @Test func stoppingAnImportDuringAnEditSaysItIsCharged() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            #expect(setup.model.quitQuestion == nil)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            #expect(setup.model.quitQuestion?.contains("editing a photo") == true)
            setup.model.cancelListing()
            #expect(setup.model.listingSheet == nil)
            try await waitUntil { setup.model.listingRow(setup.id) == nil }
            #expect(
                setup.model.notice?.message
                    == "Tripo finishes this edit, but Drawing Room no longer waits for it. It is counted as charged. It "
                    + "can be downloaded for 7 days without paying again.")
            #expect(setup.spending.released == 0)
            #expect(try await setup.spending.monthToDate().words == "$0.05")
            #expect(setup.model.quitQuestion == nil && setup.model.listingStopping.isEmpty)
        }

        /// The quit cancels the edit and waits for it.
        @Test func quittingWaitsForTheEdit() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            await setup.model.stopEverything(endChildProcesses: {})
            #expect(!setup.model.isEditingAnyListingPhoto)
            #expect(setup.spending.released == 0)
        }

        // MARK: One edit at a time (decision 1341)

        /// A second import of the made-up page, opened at its offer with the busy photo chosen.
        private func another(_ setup: Setup) async throws -> UUID {
            setup.model.closeListingSheet()
            let id = try #require(setup.model.startListing(url: Self.url))
            await setup.model.waitForListing(id)
            setup.model.openListingRow(id)
            setup.model.selectListingPhoto(Self.busyPhoto)
            await setup.model.waitForListingPrompt(id)
            return id
        }

        /// Takes the line's one place, as an edit of another import would, until `leaveEditLine` is given its ID.
        private func takeThePlace(_ setup: Setup) -> UUID {
            let other = UUID()
            let isRunning = setup.model.photoEditLine.request(other)
            #expect(isRunning)
            return other
        }

        private func status(_ setup: Setup, _ id: UUID) -> ImportRowStatus? {
            setup.model.listingRow(id).map(setup.model.importStatus)
        }

        /// One import's edit running over `editor`, and a second import's confirmed behind it, its sheet open.
        /// `words` are the second's, for one that must not ask for the first's own edit (decision 1791).
        private func oneBehind(_ editor: HeldEditor, words: String? = nil) async throws -> (setup: Setup, second: UUID)
        {
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            let second = try await another(setup)
            if let words { setup.model.setListingInstruction(words) }
            setup.model.editListingPhoto()
            return (setup, second)
        }

        /// Imports read in line, as Import All starts them, ask no model about their photos until the owner opens
        /// one, and each keeps its own words (decisions 1231 and 1335).
        @Test func importsInLineAskNothingUntilOpened() async throws {
            let setup = try await offered()
            setup.model.closeListingSheet()
            let calls = setup.instructor.calls
            var rows: [UUID] = []
            for _ in 0..<5 {
                rows.append(try #require(setup.model.startListing(url: Self.url, inLine: true)))
            }
            #expect(setup.model.pageReadLine.waiting.count == 2)
            await setup.model.waitForListing()
            try await waitUntil { setup.model.pageReadLine.running.isEmpty }
            for id in rows { await setup.model.waitForListing(id) }
            #expect(rows.allSatisfy { self.status(setup, $0) == .needsYou(.choosePhoto) })
            #expect(setup.instructor.calls == calls && setup.spending.reservations == 0)
            setup.model.openListingRow(rows[0])
            setup.model.selectListingPhoto(Self.busyPhoto)
            await setup.model.waitForListingPrompt(rows[0])
            #expect(setup.instructor.calls == calls + 1)
            #expect(setup.model.listingInstruction(for: rows[0]) == Self.suggestion)
            #expect(setup.model.listingInstruction(for: rows[1]).isEmpty)
        }

        @Test func editsRunOneAfterAnother() async throws {
            let editor = HeldEditor(inner: finishing())
            let (setup, second) = try await oneBehind(editor)
            #expect(status(setup, setup.id) == .working(PhotoInstructionText.editingLine))
            #expect(status(setup, second) == .waitingToEdit)
            #expect(setup.model.isListingEditWaiting && setup.model.listingPreparation == .editing)
            #expect(!setup.model.canEditListingPhoto && setup.model.listingOfferButton == .preparing)
            // Nothing is reserved or sent for it, and closing the sheet leaves it in line.
            setup.model.closeListingSheet()
            #expect(setup.spending.reservations == 1 && editor.inner.submissions.count == 1)
            #expect(setup.model.photoEditLine.waiting == [second])
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            await setup.model.waitForListingPrompt(second)
            #expect(editor.inner.submissions.count == 2 && setup.spending.reservations == 2)
            #expect(setup.model.photoEditLine.running.isEmpty && setup.model.photoEditLine.waiting.isEmpty)
            for id in [setup.id, second] {
                setup.model.closeListingSheet()
                setup.model.openListingRow(id)
                #expect(try ready(setup.model).input.method == .edit)
            }
        }

        /// However an edit ends, the next one starts and the line is empty at the end.
        @Test(arguments: ["done", "refuses", "busy", "losesItsAnswer", "endsWithoutAnImage"])
        func everyWayAnEditEndsStartsTheNext(way: String) async throws {
            let mode: StandInPhotoEditor.Mode =
                switch way {
                case "done": .done(assets.productPhoto)
                case "refuses": .refuses
                case "busy": .busy
                case "losesItsAnswer": .losesItsAnswer
                default: .endsWithoutAnImage
                }
            let editor = StandInPhotoEditor(mode)
            let setup = try await readyToEdit(editor)
            // Both wait behind an edit of neither.
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            let second = try await another(setup)
            setup.model.editListingPhoto()
            #expect(setup.model.photoEditLine.waiting == [setup.id, second])
            #expect(editor.submissions.isEmpty && setup.spending.reservations == 0)
            setup.model.leaveEditLine(other)
            try await waitUntil { setup.model.photoEditLine.running.isEmpty }
            #expect(editor.submissions.count == 2 && setup.model.photoEditLine.waiting.isEmpty)
        }

        /// An edit stopped while it runs starts the next; the waiting one stopped costs nothing and says so.
        @Test func stoppingAnImportMovesTheLineOn() async throws {
            let editor = HeldEditor(inner: finishing())
            let (setup, second) = try await oneBehind(editor, words: "Remove the plant")
            let third = try await another(setup)
            setup.model.editListingPhoto()
            #expect(setup.model.photoEditLine.waiting == [second, third])
            setup.model.cancelListing()
            #expect(setup.model.listingRow(third) == nil && setup.model.photoEditLine.waiting == [second])
            #expect(setup.model.notice?.message == PhotoInstructionText.editNotSentLine)
            #expect(PhotoInstructionText.editNotSentLine.contains("Nothing was charged"))
            #expect(setup.spending.reservations == 1 && editor.inner.submissions.count == 1)
            setup.model.stopListingRow(setup.id)
            try await waitUntil { editor.inner.submissions.count == 2 }
            #expect(setup.model.listingRow(setup.id) == nil)
            #expect(status(setup, second) == .working(PhotoInstructionText.editingLine))
            editor.open()
            await setup.model.waitForListingPrompt(second)
            #expect(setup.model.photoEditLine.running.isEmpty)
        }

        /// The same edit confirmed in a second import of the product, the first stopped while Tripo works: not paid for
        /// again, but offered for nothing (decision 1791).
        @Test func theSameEditBehindAStoppedOneIsOfferedForNothing() async throws {
            let editor = HeldEditor(inner: finishing())
            let (setup, second) = try await oneBehind(editor)
            setup.model.stopListingRow(setup.id)
            // The second starts only once the first has ended.
            try await waitUntil { setup.model.listingEditToDownload != nil }
            await setup.model.waitForListingPrompt(second)
            #expect(editor.inner.submissions.count == 1 && setup.spending.reservations == 1)
            #expect(setup.model.listingEditToDownload?.isFetching == false && !setup.model.canEditListingPhoto)
            editor.open()
            setup.model.downloadListingEdit()
            await setup.model.waitForListingPrompt(second)
            #expect(setup.model.listingEditToDownload == nil && setup.model.hasPaidListingEdit)
            #expect(editor.inner.submissions.count == 1 && setup.spending.settled.map(\.words) == ["$0.05"])
        }

        /// The month's cap reached while it waited: refused with the cap's sentence, nothing sent.
        @Test func aWaitingEditOverTheCapIsRefusedAtItsTurn() async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor)
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            #expect(setup.model.listingPreparation == .editing)
            // Another import's generation takes what was left of the month.
            let left = setup.spending.capUSD - (try await setup.spending.monthToDate().amount)
            #expect(left >= editor.estimate().amount)
            _ = try await setup.spending.reserve(estimate: Money(amount: left, currency: "USD"), service: "tripo")
            setup.model.leaveEditLine(other)
            await setup.model.waitForListingPrompt(setup.id)
            guard case .failed(let reason) = setup.model.listingPreparation else {
                Issue.record("expected the cap's refusal")
                return
            }
            #expect(reason.contains("cap"))
            #expect(editor.submissions.isEmpty && setup.model.photoEditLine.running.isEmpty)
        }

        /// The price went up while it waited: the press was for the old one, so nothing is reserved or sent.
        @Test func aWaitingEditWhosePriceMovedIsNotSent() async throws {
            let editor = RepricedEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            editor.raisePrice()
            setup.model.leaveEditLine(other)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .failed(PhotoInstructionText.editNotStartedLine))
            #expect(editor.inner.submissions.isEmpty && setup.spending.reservations == 0)
            #expect(setup.model.photoEditLine.running.isEmpty && setup.model.canEditListingPhoto)
        }

        /// The offer's photos moved while it waited, so the place its photo had holds another: nothing is sent.
        @Test func aWaitingEditWhosePhotoMovedIsNotSent() async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor)
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            guard case .offer(var offer, let selected?)? = setup.model.listingRow(setup.id)?.phase else {
                Issue.record("expected an offer with a photo chosen")
                return
            }
            offer.photos.reverse()
            let moved = offer.photos.count - 1 - selected
            #expect(moved != selected)
            setup.model.updateListingRow(setup.id) { $0.phase = .offer(offer, selected: moved) }
            setup.model.leaveEditLine(other)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.listingPreparation == .failed(PhotoInstructionText.editNotStartedLine))
            #expect(editor.submissions.isEmpty && setup.spending.reservations == 0)
        }

        /// Cancel the Edit takes a waiting edit out of line for nothing, whatever the box holds by then, and never
        /// touches one that was sent.
        @Test(arguments: [false, true])
        func aWaitingEditCanBeCanceled(isReworded: Bool) async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            if isReworded { setup.model.setListingInstruction("Remove the plant") }
            #expect(setup.model.isListingEditWaiting && !setup.model.canEditListingPhoto)
            setup.model.cancelWaitingListingEdit()
            #expect(!setup.model.isListingEditWaiting && setup.model.photoEditLine.waiting.isEmpty)
            #expect(setup.model.listingEditLine == nil)
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.canEditListingPhoto)
            setup.model.leaveEditLine(other)
            #expect(editor.inner.submissions.isEmpty && setup.spending.reservations == 0)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.cancelWaitingListingEdit()
            #expect(setup.model.listingPreparation == .editing && setup.model.photoEditLine.running == [setup.id])
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
        }

        /// The edit's button takes Cancel's place in the sheet, so it rests after the press: the second click of a
        /// double click buys nothing.
        @Test(arguments: [false, true])
        func aDoubledCancelNeverPays(isReworded: Bool) async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor, seenDelay: .milliseconds(200))
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            if isReworded { setup.model.setListingInstruction("Remove the plant") }
            setup.model.cancelWaitingListingEdit()
            #expect(!setup.model.canEditListingPhoto)
            setup.model.editListingPhoto()
            #expect(!setup.model.isListingEditWaiting && setup.model.photoEditLine.waiting.isEmpty)
            setup.model.leaveEditLine(other)
            try await waitUntil { setup.model.canEditListingPhoto }
            #expect(editor.submissions.isEmpty && setup.spending.reservations == 0)
        }

        /// Generate can come up under Use the Original as the sheet shrinks, so it rests after the press too.
        @Test(arguments: [false, true])
        func aDoubledUseTheOriginalNeverPays(isWaiting: Bool) async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor, isPrepared: true, seenDelay: .milliseconds(200))
            try await waitUntil { setup.model.canEditListingPhoto }
            let other = takeThePlace(setup)
            if isWaiting { setup.model.editListingPhoto() }
            setup.model.useOriginalListingPhoto()
            #expect(setup.model.listingOfferButton == .preparing && !setup.model.isListingEditWaiting)
            setup.model.confirmGeneration()
            #expect(setup.model.listingSheet?.id == setup.id)
            try await waitUntil { self.isGenerate(setup.model.listingOfferButton) }
            setup.model.leaveEditLine(other)
            #expect(editor.submissions.isEmpty && setup.spending.reservations == 0)
        }

        /// The import generated from the original before its edit's turn: the edit is never sent.
        @Test func aWaitingEditWhoseImportMovedOnIsNotSent() async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor)
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            setup.model.setListingInstruction("")
            #expect(setup.model.listingEditLine == PhotoInstructionText.editWaitingOtherLine)
            setup.model.confirmGeneration()
            await setup.model.waitForListing()
            setup.model.leaveEditLine(other)
            #expect(setup.model.notice?.message == PhotoInstructionText.editMovedOnLine)
            #expect(editor.submissions.isEmpty && setup.model.photoEditLine.running.isEmpty)
        }

        /// This Is Wall Art, with an edit still waiting: the edit is not sent, and the import says so (decision 1493).
        @Test func takingAnImportAsWallArtDropsItsWaitingEdit() async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor)
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            setup.model.takeListingAsWallArt()
            #expect(setup.model.notice?.message == PhotoInstructionText.editNotSentLine)
            await setup.model.waitForListing()
            setup.model.leaveEditLine(other)
            #expect(editor.submissions.isEmpty && setup.spending.reservations == 0)
            #expect(setup.model.listingRow(setup.id)?.review?.isWallArt == true)
        }

        /// An edit already sent goes on, and is there when Look for a Model Instead brings the offer back.
        @Test func anEditOutlivesItsImportTakenAsWallArt() async throws {
            let editor = HeldEditor(inner: finishing())
            let setup = try await readyToEdit(editor)
            setup.model.editListingPhoto()
            try await waitUntil { editor.inner.submissions.count == 1 }
            setup.model.takeListingAsWallArt()
            await setup.model.waitForListing()
            editor.open()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.notice?.message == PhotoInstructionText.editReturnLine)
            setup.model.openListingRow(setup.id)
            setup.model.lookForModelInstead()
            await setup.model.waitForListing()
            #expect(try ready(setup.model).input.method == .edit)
            #expect(monthShown(setup) == "$0.05" && setup.spending.reservations == 1)
        }

        /// Use the Original, on an edit still waiting, takes it out of line for nothing.
        @Test func useTheOriginalTakesAWaitingEditOutOfLine() async throws {
            let editor = finishing()
            let setup = try await readyToEdit(editor)
            let other = takeThePlace(setup)
            setup.model.editListingPhoto()
            try await useTheOriginal(setup)
            #expect(setup.model.photoEditLine.waiting.isEmpty && setup.model.listingEditLine == nil)
            #expect(isGenerate(setup.model.listingOfferButton))
            #expect(editor.submissions.isEmpty && setup.spending.reservations == 0)
        }

        /// A quit asks nothing for a waiting edit, and the edit it cancels starts no other.
        @Test func quittingNeverStartsAWaitingEdit() async throws {
            let editor = HeldEditor(inner: finishing())
            let (setup, second) = try await oneBehind(editor)
            #expect(setup.model.quitQuestion?.contains("editing a photo") == true)
            await setup.model.stopEverything(endChildProcesses: {})
            #expect(editor.inner.submissions.count == 1 && setup.spending.reservations == 1)
            #expect(setup.model.photoEditLine.running.isEmpty && !setup.model.isEditWaiting(in: second))
            // Only waiting: no question, as for a waiting generation.
            _ = takeThePlace(setup)
            setup.model.editListingPhoto()
            #expect(setup.model.isEditWaiting(in: second) && setup.model.quitQuestion == nil)
        }

        /// Once a quit has begun, choosing a photo that needs an instruction asks no model for one (decision 1505).
        @Test func quittingStartsNoInstructionReading() async throws {
            let setup = try await offered()
            await setup.model.stopEverything(endChildProcesses: {})
            await chooseBusy(setup)
            #expect(setup.instructor.calls == 0)
            #expect(setup.model.listingInstruction(for: setup.id) == Self.template)
        }

        /// A reading that waits for another to end is not made once a quit has begun (decision 1505).
        @Test func quittingWhileAReadingWaitsStartsNone() async throws {
            let setup = try await offered(isGated: true, bothBusy: true)
            try await waitUntil { setup.instructor.calls == 1 }
            // The second photo's call waits for the first's to end.
            setup.model.selectListingPhoto(Self.busyPhoto)
            try await waitUntil { setup.model.listingInstruction(for: setup.id) == Self.template }
            await setup.gate.open()
            setup.model.quitStop = .stopping
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.instructor.calls == 1)
        }

        /// Once a quit has begun, neither Prepare Photo nor a click on a part prepares anything (decision 1505).
        @Test func quittingStartsNoPreparation() async throws {
            let setup = try await offered()
            await chooseBusy(setup)
            // The owner's own words are read by the model as the photo is prepared.
            setup.model.setListingInstruction("Keep the chair")
            let calls = setup.instructor.calls
            await setup.model.stopEverything(endChildProcesses: {})
            guard case .prepare = setup.model.listingOfferButton else {
                Issue.record("expected Prepare Photo, got \(setup.model.listingOfferButton)")
                return
            }
            setup.model.prepareListingPhoto()
            await setup.model.waitForListingPrompt(setup.id)
            #expect(setup.model.currentListingPreparation == nil && setup.instructor.calls == calls)
        }

        /// While a request to the designer is read too, the question names the edit's charge, and the quit stops the
        /// request and starts no waiting edit (decisions 1214 and 1341).
        @Test func quittingWhileARequestIsReadStartsNoWaitingEdit() async throws {
            let editor = HeldEditor(inner: finishing())
            let (setup, second) = try await oneBehind(editor)
            let asking = Task<Void, Never> { try? await Task.sleep(for: .seconds(600)) }
            setup.model.askTask = asking
            #expect(setup.model.quitQuestion?.contains("editing a photo") == true)
            await setup.model.stopEverything(endChildProcesses: {})
            #expect(asking.isCancelled)
            #expect(editor.inner.submissions.count == 1 && setup.spending.reservations == 1)
            #expect(setup.model.photoEditLine.running.isEmpty && !setup.model.isEditWaiting(in: second))
        }

        /// The sheet draws the edited image, and again when it is shown again, so Generate comes on both times.
        @Test func theSheetReportsTheEditItDraws() async throws {
            let setup = try await readyToEdit(finishing())
            let window = try hostSheet(setup.model)
            defer { window.contentView = nil }
            setup.model.editListingPhoto()
            try await waitUntil { self.isGenerate(setup.model.listingOfferButton) }
            let words = setup.model.listingInstruction(for: setup.id)
            // Away and back within one pass of the run loop, so the view never went away.
            setup.model.setListingInstruction("Keep the chair")
            setup.model.setListingInstruction(words)
            #expect(setup.model.listingOfferButton == .preparing)
            try await waitUntil { self.isGenerate(setup.model.listingOfferButton) }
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
