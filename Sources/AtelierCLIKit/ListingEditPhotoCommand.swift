import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

#if os(macOS)
    import AtelierListing
#endif

extension ListingCommand {
    /// `atelier listing edit-photo`: one paid edit of a photo with Tripo, for the owner's trial (decision 1338).
    public struct EditPhoto: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "edit-photo",
            abstract: "Edit one photo from words with Tripo, confirmed and capped.",
            discussion: """
                Prints the edit's price and this month's spend against the cap in generation.json, asks to go on (or \
                takes --yes; without a terminal, --yes is required), reserves the price in the budget ledger, uploads \
                the photo, and sends the instruction followed by the sentence the app adds. Asks for the photo's own \
                shape. Writes the result to edited-<model>.png and prints its path and both photos' sizes in pixels, \
                the model, the seconds taken and what Tripo charged. Refuses, before paying, when that file already \
                exists. An edit leaves no pending record: one interrupted, timed out or not downloaded stays counted \
                as charged and is not fetched again. The key is the one entered in Drawing Room's Settings, read from \
                the Keychain when the call is made; macOS may ask to allow it. Exit 0; 1 when the edit fails; 2 with \
                no key saved, without consent or on a usage error; 3 when the month's cap would be passed.
                """
        )

        @Argument(help: "The photo to edit, at most 20 MB.")
        var photo: String

        @Option(help: "What to change, such as \"Remove the books on top of this table.\"; at most 500 characters.")
        var instruction: String

        @Option(help: "The folder to write edited-<model>.png into.")
        var output: String

        @Option(help: ArgumentHelp(Self.modelHelp))
        var model: String = Self.defaultModel

        @Flag(help: "Edit without asking.")
        var yes = false

        #if os(macOS)
            static let defaultModel = TripoClient.editModel.rawValue
            static let modelHelp: String = {
                let models = TripoClient.EditModel.allCases.map { "\($0.rawValue) (\($0.price.words))" }
                return "Tripo's edit model: \(models.joined(separator: ", "))."
            }()
        #else
            static let defaultModel = "seedream_v5"
            static let modelHelp = "Tripo's edit model."
        #endif

        public init() {}

        public func validate() throws {
            let words = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { throw ValidationError("--instruction holds no words.") }
            // Refused rather than cut, since a cut instruction would be paid for.
            guard words.count <= GenerationInput.maximumInstructionLength else {
                throw ValidationError(
                    "--instruction is longer than \(GenerationInput.maximumInstructionLength) characters.")
            }
            #if os(macOS)
                guard TripoClient.EditModel(rawValue: model) != nil else {
                    let known = TripoClient.EditModel.allCases.map(\.rawValue).joined(separator: ", ")
                    throw ValidationError(
                        "The price of \"\(model)\" is not known, so it is not used. Models: \(known).")
                }
            #endif
        }

        public func run() async throws {
            try await execute(console: .standard)
        }

        func execute(console: Console) async throws {
            #if os(macOS)
                guard let editModel = TripoClient.EditModel(rawValue: model) else {
                    throw ValidationError("The price of \"\(model)\" is not known.")
                }
                let editor: any PhotoEditing
                if let make = ListingCommand.editor {
                    editor = make(model)
                } else {
                    editor = TripoClient.live(
                        secrets: try ListingCommand.secretsWithTripoKey(console: console), editModel: editModel)
                }
                let spending =
                    ListingCommand.spending
                    ?? LedgerGenerationSpending.live(environment: CommandEnvironment.current.variables)
                let photoURL = URL(fileURLWithPath: photo)
                guard FileManager.default.fileExists(atPath: photoURL.path) else {
                    console.error("\(photo) does not exist.")
                    throw ExitCode(2)
                }
                // Everything that can refuse the result is checked before it is paid for.
                let folder = URL(fileURLWithPath: output)
                let file = folder.appending(path: "edited-\(editor.model).png")
                guard !FileManager.default.fileExists(atPath: file.path) else {
                    console.error("\(file.path) already exists. Move it or give another --output; nothing was edited.")
                    throw ExitCode(2)
                }
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    console.error("\(folder.path) could not be made: \(error.localizedDescription)")
                    throw ExitCode(2)
                }
                let estimate = editor.estimate()
                try await ListingCommand.askToPay(
                    estimate, what: "edit", verb: "Edit", done: "edited", yes: yes, spending: spending,
                    console: console)
                let work = FileManager.default.temporaryDirectory.appending(
                    path: "DrawingRoom-edit-\(UUID().uuidString)")
                let started = ContinuousClock.now
                let edited: EditedPhoto
                do throws(ListingFailure) {
                    edited = try await PaidPhotoEdit.run(
                        photo: photoURL, instruction: PhotoInstructionText.cleaned(instruction), estimate: estimate,
                        editor: editor, spending: spending, into: work
                    ) { console.output("Submitted task \($0.taskID).") }
                } catch {
                    try? FileManager.default.removeItem(at: work)
                    console.error(error.description)
                    if case .capReached = error { throw ExitCode(3) }
                    throw ExitCode(1)
                }
                let seconds = (ContinuousClock.now - started) / .seconds(1)
                do {
                    // A move never overwrites, so a file written meanwhile is kept.
                    try FileManager.default.moveItem(at: edited.file, to: file)
                } catch {
                    console.error("The image could not be moved to \(file.path); it is at \(edited.file.path).")
                    throw ExitCode(1)
                }
                try? FileManager.default.removeItem(at: work)
                func pixels(_ url: URL) -> String {
                    VisionSubjectIsolator.uprightSize(url).map { "\($0.width) × \($0.height) pixels" }
                        ?? "size not readable"
                }
                console.output("Original: \(photoURL.path), \(pixels(photoURL))")
                console.output("Edited photo: \(file.path), \(pixels(file))")
                console.output("Model: \(editor.model)")
                console.output("Time: \(String(format: "%.1f", seconds)) seconds")
                let charged =
                    switch edited.costSource {
                    case .amount: "Tripo's cost_amount: \(edited.cost.words), settled."
                    case .credits:
                        "Tripo gave no cost_amount; its credits_consumed at $0.01 each, "
                            + "\(edited.cost.words), was settled."
                    case .estimate:
                        "Tripo gave no cost_amount or credits_consumed, so the estimate, "
                            + "\(edited.cost.words), was settled."
                    }
                console.output(charged)
            #else
                throw ValidationError("Editing photos needs macOS.")
            #endif
        }
    }
}
