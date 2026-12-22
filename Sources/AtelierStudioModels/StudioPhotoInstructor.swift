#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierStudio
    import Foundation
    import FoundationModels
    import ImageIO

    /// The photo-instruction reader as the studio runs it (decision 1333), modeled on `StudioPieceStyleJudge`: the
    /// model looked up by name among the subscription CLIs the budget offers, only those that can see, both images read
    /// with ImageIO, and `PhotoInstructionReader`'s one call counted against the launch's budget and in the ledger, so
    /// the views see only `PhotoInstructing` and link no model.
    public struct StudioPhotoInstructor: PhotoInstructing {
        private enum Problem: Error {
            case cannotSee
        }

        private let budget: StudioCallBudget
        /// The budget's models that can see an image, the only ones offered (decision 1073).
        public let modelNames: [String]

        /// The reader over `budget`; the app passes `.shared`, the one count of the launch.
        public init(budget: StudioCallBudget) {
            self.budget = budget
            modelNames = budget.modelChoices.map(\.name).filter { name in
                (try? budget.descriptor(named: name).make())?.capabilities.contains(.vision) == true
            }
        }

        public func read(_ request: PhotoInstructionRequest, modelName: String) async -> PhotoReadingOutcome {
            let descriptor: ModelDescriptor
            let model: any LanguageModel
            do {
                guard modelNames.contains(modelName) else { throw Problem.cannotSee }
                descriptor = try budget.descriptor(named: modelName)
                model = try descriptor.make()
            } catch {
                return PhotoReadingOutcome(
                    reading: nil,
                    refusal: "\(modelName) is not a model that can read a photo; choose another in Settings.")
            }
            // A photo that does not decode makes no call, as for the style judge (decision 1072).
            guard let photo = Self.image(request.photo), let marked = Self.image(request.markedPhoto) else {
                return PhotoReadingOutcome(reading: nil)
            }
            let outcome = await PhotoInstructionReader.read(
                productName: request.productName, kind: request.kind, selectionLines: request.selectionLines,
                numbers: request.numbers, instruction: request.instruction, photo: photo, markedPhoto: marked,
                model: model, modelName: descriptor.name, billing: descriptor.billing, accounting: budget.accounting,
                classifyFailure: descriptor.classifyFailure)
            if let refusal = outcome.refusal { return PhotoReadingOutcome(reading: nil, refusal: refusal) }
            guard let answer = outcome.answer else { return PhotoReadingOutcome(reading: nil) }
            return PhotoReadingOutcome(
                reading: PhotoReading(
                    instruction: answer.instruction, keep: Set(answer.keep), needsEdit: answer.needsEdit,
                    model: descriptor.name))
        }

        private static func image(_ url: URL) -> CGImage? {
            CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
    }
#endif
