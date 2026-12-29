import AtelierCore
import Foundation

/// What a listing job remembers of its photos' preparation (decision 1334), by the photo's file, so an offer rebuilt
/// with the owner's photos (decision 1280) keeps each photo's objects, marked photo and readings.
struct PhotoPreparationState: Sendable {
    /// A reading of a photo's instruction, by the photo and the cleaned words.
    struct ReadingKey: Hashable, Sendable {
        var photo: URL
        var instruction: String
    }

    /// A suggestion, by the photo and the model asked.
    struct SuggestionKey: Hashable, Sendable {
        var photo: URL
        var model: String
    }

    /// Each photo's objects, found once; `nil` inside when they could not be found.
    var subjects: [URL: Task<PhotoSubjects?, Never>] = [:]
    /// Each photo marked with its objects' numbers.
    var marked: [URL: URL] = [:]
    /// Each suggestion asked for, one call per photo and model; `nil` inside when no call was made.
    var suggestions: [SuggestionKey: Task<PhotoReadingOutcome?, Never>] = [:]
    /// Every reading a model gave, the suggestions' included, so the same words are never read twice.
    var readings: [ReadingKey: PhotoReading] = [:]
    /// Each photo's SHA-256, computed once.
    var digests: [URL: String] = [:]
    /// The marked photos and the prepared images written, and the edits submitted, which number the next file or
    /// folder.
    var markedCount = 0
    var preparedCount = 0
    var editedCount = 0
    /// The consents to a paid edit already used, by ID, so each pays for at most one (decision 1337).
    var usedEditConsents: Set<UUID> = []
}

extension ListingJob {
    // MARK: Preparing a generation's photo (decision 1334)

    /// The instruction that fills the box at once, with no model, for photo `index` of the last offer: "Isolate the
    /// armchair." from the proposed kind, else "Isolate the product."; `nil` when there is no finder or the photo needs
    /// none (`PhotoInstructionText.needsInstruction`). Finds the photo's objects once.
    public func templateInstruction(forPhoto index: Int) async -> String? {
        guard services.subjects != nil, let offer = lastOffer, offer.photos.indices.contains(index) else { return nil }
        guard await needsInstruction(index, in: offer) else { return nil }
        return PhotoInstructionText.template(kind: review?.proposal.kind)
    }

    /// A model's instruction for photo `index`, and the objects it keeps: one counted call per photo and model,
    /// cached; `nil` when the photo needs none, there is no instructor, or the call gave nothing. A refused call is not
    /// cached, since none was made.
    public func suggestedInstruction(forPhoto index: Int, modelName: String) async -> PhotoReading? {
        guard let instructor = services.instructor, let offer = lastOffer, offer.photos.indices.contains(index)
        else { return nil }
        let photo = offer.photos[index]
        let key = PhotoPreparationState.SuggestionKey(photo: photo, model: modelName)
        if let asked = photoPreparation.suggestions[key] { return await asked.value?.reading }
        // The task itself keeps the reading, or forgets a call that was not made, before any caller resumes, so no
        // caller can ask about the same words again in between.
        let asking = Task { () -> PhotoReadingOutcome? in
            guard await self.needsInstruction(index, in: offer),
                let found = await self.subjects(of: photo), !found.subjects.isEmpty,
                let outcome = await self.read(
                    photo, subjects: found, instruction: nil, modelName: modelName, with: instructor),
                outcome.refusal == nil
            else {
                self.photoPreparation.suggestions[key] = nil
                return nil
            }
            if let reading = outcome.reading {
                let words = PhotoInstructionText.cleaned(reading.instruction)
                self.photoPreparation.readings[.init(photo: photo, instruction: words)] = reading
            }
            return outcome
        }
        photoPreparation.suggestions[key] = asking
        return await asking.value?.reading
    }

    /// Prepares photo `index` of the last offer from `instruction`: the objects to keep are `keeping` when given (the
    /// owner's clicks, no model call), else those a model's reading names (the cached reading when the words are the
    /// model's own unedited suggestion or were read before, else one call to `modelName`), else the largest, with
    /// `PhotoInstructionText.noModelLine`. Cut out into `prepared/<n>.png` in the work folder, a fresh `n` each time,
    /// with `cannotCutOutLine` when the reading says a cut-out cannot carry it out and `smallWarningLine` when its short
    /// side is under `PhotoInstructionText.warningShortSide`. Free, and before any consent.
    public func prepare(photo index: Int, instruction: String, keeping: Set<Int>? = nil, modelName: String?)
        async throws(PhotoPreparationError) -> PreparedPhoto
    {
        guard let finder = services.subjects else { throw .unavailable }
        guard let offer = lastOffer, offer.photos.indices.contains(index) else { throw .unreadable }
        let photo = offer.photos[index]
        guard let found = await subjects(of: photo) else { throw .unreadable }
        guard let largest = found.largest else { throw .noSubjects }
        let words = PhotoInstructionText.cleaned(instruction)
        let given = words.isEmpty ? nil : words
        var notes: [String] = []
        let kept: Set<Int>
        var needsEdit = false
        var model: String?
        if let keeping {
            kept = found.kept(from: Array(keeping))
            needsEdit =
                given.flatMap { photoPreparation.readings[.init(photo: photo, instruction: $0)] }?.needsEdit
                ?? false
        } else {
            var answer: PhotoReading?
            if let given {
                answer = await reading(of: photo, subjects: found, instruction: given, modelName: modelName)
            }
            let named = answer.map { found.kept(from: Array($0.keep)) } ?? []
            if let answer, !named.isEmpty {
                kept = named
                model = answer.model
            } else {
                kept = [largest]
                notes.append(answer == nil ? PhotoInstructionText.noModelLine : PhotoInstructionText.noPartNamedLine)
            }
            needsEdit = answer?.needsEdit ?? false
        }
        guard !kept.isEmpty else { throw .noSubjects }
        let folder = workFolder.appending(path: "prepared")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(photoPreparation.preparedCount).png")
        photoPreparation.preparedCount += 1
        let shortSide = try await finder.cutOut(photo, keeping: kept, into: file)
        if needsEdit { notes.append(PhotoInstructionText.cannotCutOutLine) }
        if shortSide < PhotoInstructionText.warningShortSide {
            notes.append(PhotoInstructionText.smallWarningLine(shortSide))
        }
        guard
            let input = generationInput(
                from: photo, prepared: file, method: .cutOut, instruction: given, instructionModel: model)
        else { throw .unreadable }
        return PreparedPhoto(
            source: photo, file: file, instruction: given, subjects: found, kept: kept, needsEdit: needsEdit,
            notes: notes, input: input)
    }

    /// What the model reading a photo's instruction is shown (decision 1333): the product's name and every line of the
    /// page's selection, each cleaned as data to one line (`QuotedName.clean`, decision 1071), so no page's words can
    /// forge another line of the prompt; the kind in words.
    static func instructionRequest(
        productName: String, kind: FurnitureKind?, selection: ProductSelection?, photo: URL, markedPhoto: URL,
        numbers: [Int], instruction: String?
    ) -> PhotoInstructionRequest {
        let name = QuotedName.clean(productName)
        return PhotoInstructionRequest(
            productName: name.isEmpty ? "Product" : name, kind: kind.map(RetexturePrompt.noun),
            selectionLines: SelectionText.lines(selection, kind: kind).map { QuotedName.clean($0) }.filter {
                !$0.isEmpty
            },
            photo: photo, markedPhoto: markedPhoto, numbers: numbers, instruction: instruction)
    }

    /// Whether something in `photo` can be cut out: its objects are found once, as for preparing it.
    public func hasParts(_ photo: URL) async -> Bool { await subjects(of: photo)?.subjects.isEmpty == false }

    // MARK: Helpers

    /// What a generation records of `file`, prepared from an offer's `photo`: both digests, and the photo's address on
    /// the page or, for a photo that was not downloaded from one, that it is the owner's own (decision 1280); `nil` when
    /// either file cannot be read.
    func generationInput(
        from photo: URL, prepared file: URL, method: GenerationInput.Method, instruction: String?,
        instructionModel: String? = nil, edit: GenerationInput.Edit? = nil
    ) -> GenerationInput? {
        guard let sourceDigest = digest(of: photo) else { return nil }
        return generationInput(
            sourceSHA256: sourceDigest, address: downloadedSources[photo]?.absoluteString, prepared: file,
            method: method, instruction: instruction, instructionModel: instructionModel, edit: edit)
    }

    /// The same for a photo known by its digest and its address on the page, as an edit's record keeps it.
    func generationInput(
        sourceSHA256 sourceDigest: String, address: String?, prepared file: URL, method: GenerationInput.Method,
        instruction: String?, instructionModel: String? = nil, edit: GenerationInput.Edit? = nil
    ) -> GenerationInput? {
        guard let preparedBytes = try? Data(contentsOf: file) else { return nil }
        return GenerationInput(
            instruction: instruction, method: method, sourceSHA256: sourceDigest,
            sourceURL: address.flatMap { Piece.isWebAddress($0) ? $0 : nil }, ownPhoto: address == nil,
            preparedSHA256: SHA256Digest.hex(of: preparedBytes), instructionModel: instructionModel, edit: edit)
    }

    /// Whether photo `index` of `offer` needs an instruction, by its statistics, its content and its objects.
    private func needsInstruction(_ index: Int, in offer: GenerationOffer) async -> Bool {
        let found = await subjects(of: offer.photos[index])
        return PhotoInstructionText.needsInstruction(
            stats: offer.stats.indices.contains(index) ? offer.stats[index] : nil,
            content: offer.contents.indices.contains(index) ? offer.contents[index] : nil, subjects: found)
    }

    /// The photo's objects, found once however many ask at the same time; `nil` with no finder or when they could not
    /// be found.
    private func subjects(of photo: URL) async -> PhotoSubjects? {
        guard let finder = services.subjects else { return nil }
        if let finding = photoPreparation.subjects[photo] { return await finding.value }
        let finding = Task { await finder.subjects(in: photo) }
        photoPreparation.subjects[photo] = finding
        return await finding.value
    }

    /// The photo marked with its objects' numbers, written once into `marked/` in the work folder; `nil` when it could
    /// not be.
    private func markedPhoto(of photo: URL, subjects: PhotoSubjects) async -> URL? {
        if let marked = photoPreparation.marked[photo], FileManager.default.fileExists(atPath: marked.path) {
            return marked
        }
        guard let finder = services.subjects else { return nil }
        let folder = workFolder.appending(path: "marked")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(photoPreparation.markedCount).jpg")
        photoPreparation.markedCount += 1
        guard await finder.markedPhoto(of: photo, subjects: subjects, into: file) else { return nil }
        photoPreparation.marked[photo] = file
        return file
    }

    /// The reading of `instruction` for the photo: one already given for the same words, else one call to
    /// `modelName`; `nil` with no model or instructor, or when the call gave nothing.
    private func reading(of photo: URL, subjects: PhotoSubjects, instruction: String, modelName: String?) async
        -> PhotoReading?
    {
        let key = PhotoPreparationState.ReadingKey(photo: photo, instruction: instruction)
        if let known = photoPreparation.readings[key] { return known }
        guard let modelName, let instructor = services.instructor else { return nil }
        let outcome = await read(
            photo, subjects: subjects, instruction: instruction, modelName: modelName, with: instructor)
        guard let reading = outcome?.reading else { return nil }
        photoPreparation.readings[key] = reading
        return reading
    }

    /// One call to the instructor over the marked photo; `nil` when the photo could not be marked, so no call was
    /// made.
    private func read(
        _ photo: URL, subjects: PhotoSubjects, instruction: String?, modelName: String,
        with instructor: any PhotoInstructing
    ) async -> PhotoReadingOutcome? {
        guard let marked = await markedPhoto(of: photo, subjects: subjects) else { return nil }
        // A photo's file name says nothing of what it shows, so it is not sent.
        let request = Self.instructionRequest(
            productName: isFromPhotos ? "" : productName, kind: review?.proposal.kind,
            selection: review?.listing.selection, photo: photo, markedPhoto: marked, numbers: subjects.numbers,
            instruction: instruction)
        return await instructor.read(request, modelName: modelName)
    }

    /// The photo's SHA-256, read and computed once; `nil` when it cannot be read.
    func digest(of photo: URL) -> String? {
        if let known = photoPreparation.digests[photo] { return known }
        guard let bytes = try? Data(contentsOf: photo) else { return nil }
        let digest = SHA256Digest.hex(of: bytes)
        photoPreparation.digests[photo] = digest
        return digest
    }
}
