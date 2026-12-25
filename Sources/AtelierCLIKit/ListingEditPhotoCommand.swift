import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Synchronization

#if os(macOS)
    import AtelierListing
#endif

extension ListingCommand {
    /// `atelier listing edit-photo`: one paid edit of a photo with Tripo, as the app makes (decision 1338).
    public struct EditPhoto: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "edit-photo",
            abstract: "Edit one photo from words with Tripo, confirmed and capped.",
            discussion: """
                Prints the edit's price and this month's spend against the cap in generation.json, asks to go on (or \
                takes --yes; without a terminal, --yes is required), reserves the price in the budget ledger, records \
                the edit as pending in the catalog, uploads the photo, and sends the instruction followed by the \
                sentence the app adds. Asks for the photo's own shape. Writes the result to \
                edited-<model>.png and prints its path and both photos' sizes in pixels, \
                the model, the seconds taken and what Tripo charged. Refuses, before paying, when that file already \
                exists, or when the same edit of the same photo is paid for and still pending. An edit interrupted, \
                timed out or not downloaded stays pending and is finished with --resume <task-id> within seven days, \
                without asking or paying again. When Tripo's answer to the request is lost, the edit is counted as \
                charged and cannot be finished. The key is the one entered in Drawing Room's Settings, read from \
                the Keychain when the call is made; macOS may ask to allow it. Exit 0; 1 when the edit fails; 2 with \
                no key saved, without consent or on a usage error; 3 when the month's cap would be passed.
                """
        )

        @Argument(help: "The photo to edit, at most 20 MB; not with --resume.")
        var photo: String?

        @Option(help: "What to change, such as \"Remove the books on top of this table.\"; at most 500 characters.")
        var instruction: String?

        @Option(help: "The folder to write edited-<model>.png into.")
        var output: String

        @Option(help: ArgumentHelp(Self.modelHelp))
        var model: String = Self.defaultModel

        @Option(help: "Finish a pending edit by its task ID, without paying again; --model is the edit's own.")
        var resume: String?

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
            if resume != nil {
                guard photo == nil, instruction == nil else {
                    throw ValidationError("--resume takes no photo and no --instruction.")
                }
                return
            }
            guard photo != nil, let instruction else {
                throw ValidationError("Give a photo and --instruction, or --resume <task-id>.")
            }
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
                let variables = CommandEnvironment.current.variables
                let spending = ListingCommand.spending ?? LedgerGenerationSpending.live(environment: variables)
                let catalog = LocalProductCatalog(url: LocalProductCatalog.standardURL(environment: variables))
                if let resume {
                    let pending = try pendingEdit(resume, in: catalog, console: console)
                    let model = pending.editModel ?? model
                    let editor = try editor(model, console: console)
                    let file = try destination(model: model, console: console)
                    try await finish(
                        into: file, model: model, original: nil, catalog: catalog, console: console,
                        taskID: { pending.taskID },
                        edit: { work throws(ListingFailure) in
                            try await PaidPhotoEdit.fetch(
                                pending, editor: editor, spending: spending, catalog: catalog, into: work)
                        })
                    return
                }
                let editor = try editor(model, console: console)
                let photoURL = URL(fileURLWithPath: photo ?? "")
                guard let bytes = try? Data(contentsOf: photoURL) else {
                    let exists = FileManager.default.fileExists(atPath: photoURL.path)
                    console.error("\(photo ?? "") \(exists ? "could not be read" : "does not exist").")
                    throw ExitCode(2)
                }
                // Everything that can refuse the result is checked before it is paid for.
                let file = try destination(model: editor.model, console: console)
                let estimate = editor.estimate()
                try await ListingCommand.askToPay(
                    estimate, what: "edit", verb: "Edit", done: "edited", yes: yes, spending: spending,
                    console: console)
                let request = PaidPhotoEdit.Request(
                    photo: photoURL, sha256: SHA256Digest.hex(of: bytes),
                    instruction: PhotoInstructionText.cleaned(instruction ?? ""),
                    product: RecordedSubmission.Product(
                        identifiers: [], name: photoURL.deletingPathExtension().lastPathComponent, maker: nil,
                        productURL: ""))
                let submitted = Mutex<String?>(nil)
                try await finish(
                    into: file, model: editor.model, original: photoURL, catalog: catalog, console: console,
                    taskID: { submitted.withLock { $0 } },
                    edit: { work throws(ListingFailure) in
                        try await PaidPhotoEdit.run(
                            request, estimate: estimate, editor: editor, spending: spending, catalog: catalog,
                            into: work,
                            submitted: { pending in
                                submitted.withLock { $0 = pending.taskID }
                                console.output("Submitted task \(pending.taskID).")
                            })
                    })
            #else
                throw ValidationError("Editing photos needs macOS.")
            #endif
        }

        #if os(macOS)
            /// The editor for `model`: the one bound, else Tripo's with the key saved.
            private func editor(_ model: String, console: Console) throws -> any PhotoEditing {
                // An edit resumed is only downloaded, so its model's price does not matter.
                let known = TripoClient.EditModel(rawValue: model)
                guard let editModel = resume == nil ? known : known ?? TripoClient.editModel else {
                    throw ValidationError("The price of \"\(model)\" is not known.")
                }
                if let make = ListingCommand.editor { return make(model) }
                return TripoClient.live(
                    secrets: try ListingCommand.secretsWithTripoKey(console: console), editModel: editModel)
            }

            /// The pending edit `taskID` names, when its task can be waited for.
            private func pendingEdit(_ taskID: String, in catalog: LocalProductCatalog, console: Console) throws
                -> PendingGeneration
            {
                let records = catalog.pendingGenerations(now: Date())
                guard let found = records.first(where: { $0.taskID == taskID && $0.isPhotoEdit }) else {
                    console.error("No pending edit has the task ID \(taskID).")
                    throw ExitCode(2)
                }
                guard found.canRetry else {
                    console.error(ListingJob.unfinishableReason(found))
                    throw ExitCode(1)
                }
                return found
            }

            /// Where the edited photo goes, its folder made; refused when a file is there already.
            private func destination(model: String, console: Console) throws -> URL {
                let folder = URL(fileURLWithPath: output)
                let file = folder.appending(path: "edited-\(model).png")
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
                return file
            }

            /// Runs `edit`, moves its image to `file`, and only then forgets the record of its task, `taskID`; an edit
            /// left pending says how to finish it.
            private func finish(
                into file: URL, model: String, original: URL?, catalog: LocalProductCatalog, console: Console,
                taskID: () -> String?, edit: (URL) async throws(ListingFailure) -> EditedPhoto
            ) async throws {
                let work = FileManager.default.temporaryDirectory.appending(
                    path: "DrawingRoom-edit-\(UUID().uuidString)")
                let started = ContinuousClock.now
                let edited: EditedPhoto
                do throws(ListingFailure) {
                    edited = try await edit(work)
                } catch {
                    try? FileManager.default.removeItem(at: work)
                    console.error(error.description)
                    let left = if case .photoEditPending(let earlier) = error { earlier } else { taskID() }
                    if let left, catalog.storedPending(taskID: left)?.canRetry == true {
                        console.error("The edit stays pending; finish it with --resume \(left) within seven days.")
                    }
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
                if let id = taskID(), let done = catalog.storedPending(taskID: id) { catalog.forgetPending(done) }
                try? FileManager.default.removeItem(at: work)
                func pixels(_ url: URL) -> String {
                    VisionSubjectIsolator.uprightSize(url).map { "\($0.width) × \($0.height) pixels" }
                        ?? "size not readable"
                }
                if let original { console.output("Original: \(original.path), \(pixels(original))") }
                console.output("Edited photo: \(file.path), \(pixels(file))")
                console.output("Model: \(model)")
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
            }
        #endif
    }
}
