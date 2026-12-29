#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierListing
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierCLIKit

    /// `atelier listing edit-photo` over `StandInPhotoEditor`, or Tripo's client over `StandInTransport` and a made-up
    /// key: no edit is paid for and the Keychain is never read (decision 1338).
    final class ListingEditPhotoCommandTests {
        private let folder: URL
        private let photo: URL
        private let output: URL

        init() throws {
            folder = try temporaryDirectory()
            photo = folder.appending(path: "photo.png")
            output = folder.appending(path: "out")
            try SyntheticGLB.png(red: 250, green: 250, blue: 250).write(to: photo)
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
        }

        private var environment: CommandEnvironment {
            CommandEnvironment(
                variables: ["ATELIER_DATA_DIR": folder.appending(path: "data").path], knownModels: [],
                resolveModel: { name in throw ArgumentParser.ValidationError("No model here: \(name)") })
        }

        private func arguments(_ extra: [String] = ["--yes"]) -> [String] {
            [photo.path, "--instruction", "Remove the books.", "--output", output.path] + extra
        }

        private func edit(
            _ arguments: [String], editor: @escaping @Sendable (String) -> any PhotoEditing,
            spending: StandInSpending = StandInSpending(), console: CapturedConsole = CapturedConsole(),
            answer: Bool? = nil
        ) async throws {
            try await CommandEnvironment.$current.withValue(environment) {
                try await ListingCommand.$editor.withValue(editor) {
                    try await ListingCommand.$spending.withValue(spending) {
                        try await ListingCommand.$confirm.withValue({ _ in answer }) {
                            try await ListingCommand.EditPhoto.parse(arguments).execute(console: console.console)
                        }
                    }
                }
            }
        }

        /// A made-up edited image, 8 by 8 pixels.
        private func edited() throws -> URL {
            let url = folder.appending(path: "edited-source.png")
            try SyntheticGLB.png(red: 200, green: 180, blue: 160, side: 8).write(to: url)
            return url
        }

        /// Tripo's own client over made-up answers, its finished task holding `cost`.
        private func tripo(cost: String) -> (transport: StandInTransport, make: @Sendable (String) -> any PhotoEditing)
        {
            let image = "https://downloads.example.com/made-up-edit-0001/image.png"
            func answer(_ text: String) -> StandInTransport.Stub { .body(Data(text.utf8)) }
            func address(_ path: String) -> String { TripoClient.baseURL.appending(path: path).absoluteString }
            let transport = StandInTransport([
                address("files"): answer(#"{"code": 0, "data": {"file_token": "file_made-up-0001"}}"#),
                address("generation/image-to-image"): answer(
                    #"{"code": 0, "data": {"task_id": "made-up-edit-0001"}}"#),
                address("tasks/made-up-edit-0001"): answer(
                    #"{"code": 0, "data": {"status": "success", \#(cost) "output": {"generated_image_url": "\#(image)"}}}"#
                ),
                image: .body(SyntheticGLB.png(red: 200, green: 180, blue: 160, side: 8)),
            ])
            return (
                transport,
                { model in
                    TripoClient(
                        transport: transport, secrets: InMemorySecretStore.withMadeUpKey(),
                        pollInterval: .milliseconds(10), editModel: TripoClient.EditModel(rawValue: model)!)
                }
            )
        }

        @Test(arguments: [
            ("seedream_v5", "$0.05", #""cost_amount": "0.05","#, "Tripo's cost_amount: $0.05, settled."),
            (
                "chat_image_2.5_flare", "$0.10", #""credits_consumed": 10.00,"#,
                "Tripo gave no cost_amount; its credits_consumed at $0.01 each, $0.10, was settled."
            ),
            (
                "chat_image_2.5_sunburst", "$0.10", "",
                "Tripo gave no cost_amount or credits_consumed, so the estimate, $0.10, was settled."
            ),
        ])
        func anEditIsWrittenPricedAndReported(model: String, price: String, cost: String, says: String) async throws {
            let (transport, make) = tripo(cost: cost)
            let spending = StandInSpending(spentUSD: Decimal(string: "0.30")!)
            let console = CapturedConsole()
            let options = model == "seedream_v5" ? [] : ["--model", model]
            try await edit(arguments(options), editor: make, spending: spending, console: console, answer: true)
            let file = output.appending(path: "edited-\(model).png")
            #expect(try FileManager.default.contentsOfDirectory(atPath: output.path) == [file.lastPathComponent])
            #expect(spending.settled.map(\.words) == [price] && spending.released == 0)
            let lines = console.outputText.split(separator: "\n").map(String.init)
            try #require(lines.count == 7, "\(lines)")
            #expect(lines[0] == "This edit costs \(price); this month's come to $0.30 of the $10.00 cap.")
            #expect(lines[1] == "Submitted task made-up-edit-0001.")
            #expect(lines[2] == "Original: \(photo.path), 4 × 4 pixels")
            #expect(lines[3] == "Edited photo: \(file.path), 8 × 8 pixels")
            #expect(lines[4] == "Model: \(model)")
            #expect(lines[5].hasPrefix("Time: ") && lines[5].hasSuffix(" seconds"))
            #expect(lines[6] == says)
            let create = try #require(transport.requests.first { $0.url.path.hasSuffix("image-to-image") })
            let body = try JSONSerialization.jsonObject(with: create.body ?? Data()) as? [String: String]
            #expect(body?["model"] == model)
            #expect(body?["prompt"] == "Remove the books. \(PhotoInstructionText.editSuffix)")
        }

        /// A second edit by the same model never replaces the first, and is refused before it is paid for.
        @Test func aSecondEditNeverOverwritesTheFirst() async throws {
            let editor = StandInPhotoEditor(.done(try edited()))
            let spending = StandInSpending()
            try await edit(arguments(), editor: { _ in editor }, spending: spending)
            let console = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await edit(arguments(), editor: { _ in editor }, spending: spending, console: console)
            }
            #expect(editor.submissions.count == 1 && spending.reservations == 1)
            #expect(console.errorText.contains("edited-made-up-edit.png already exists"))
        }

        @Test(arguments: [nil, false])
        func nothingIsEditedWithoutConsent(answer: Bool?) async throws {
            let editor = StandInPhotoEditor(.done(try edited()))
            let spending = StandInSpending()
            let console = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await edit(
                    arguments([]), editor: { _ in editor }, spending: spending, console: console, answer: answer)
            }
            #expect(editor.submissions.isEmpty && spending.reservations == 0)
            #expect((console.outputText + console.errorText).contains("Nothing was edited"))
        }

        @Test func theCapRefusesBeforeAnythingIsSent() async throws {
            let editor = StandInPhotoEditor(.done(try edited()))
            let console = CapturedConsole()
            await #expect(throws: ExitCode(3)) {
                try await edit(
                    arguments(), editor: { _ in editor },
                    spending: StandInSpending(capUSD: 10, spentUSD: Decimal(string: "9.98")!), console: console)
            }
            #expect(editor.submissions.isEmpty)
            #expect(console.errorText.contains("$9.98 of the $10.00 cap"))
        }

        /// A refusal gives the reservation back, a lost answer keeps it, and an edit with no image costs nothing.
        @Test func aFailedEditIsAccountedFor() async throws {
            let cases: [(StandInPhotoEditor.Mode, released: Int, settled: [String], spent: String)] = [
                (.refuses, 1, [], "$0.00"), (.busy, 1, [], "$0.00"), (.losesItsAnswer, 0, [], "$0.05"),
                (.endsWithoutAnImage, 0, ["$0.00"], "$0.00"),
            ]
            for (mode, released, settled, spent) in cases {
                let spending = StandInSpending()
                let console = CapturedConsole()
                await #expect(throws: ExitCode(1)) {
                    try await edit(
                        arguments(), editor: { _ in StandInPhotoEditor(mode) }, spending: spending, console: console)
                }
                #expect(spending.released == released && spending.settled.map(\.words) == settled)
                #expect(try await spending.monthToDate().words == spent)
                if case .endsWithoutAnImage = mode { #expect(console.errorText.contains("(status: failed)")) }
                if case .busy = mode { #expect(console.errorText.contains(GenerationError.busyLine)) }
            }
        }

        private var catalog: LocalProductCatalog {
            LocalProductCatalog(url: LocalProductCatalog.standardURL(environment: environment.variables))
        }

        /// An edit paid for and not downloaded is finished with `--resume`, settled once and never asked for again;
        /// the same command without it is refused rather than paid for twice (decision 1791).
        @Test func anEditNotDownloadedIsResumedWithoutPayingAgain() async throws {
            let spending = StandInSpending()
            let lost = CapturedConsole()
            await #expect(throws: ExitCode(1)) {
                try await edit(
                    arguments(), editor: { _ in StandInPhotoEditor(.losesTheImage) }, spending: spending,
                    console: lost)
            }
            #expect(lost.errorText.contains("finish it with --resume made-up-edit-1 within seven days"))
            #expect(spending.reservations == 1 && spending.settled.isEmpty)

            let editor = StandInPhotoEditor(.done(try edited()))
            let again = CapturedConsole()
            await #expect(throws: ExitCode(1)) {
                try await edit(arguments(), editor: { _ in editor }, spending: spending, console: again)
            }
            #expect(again.errorText.contains("paid for already") && again.errorText.contains("--resume made-up-edit-1"))
            #expect(editor.submissions.isEmpty && spending.reservations == 1)

            // The generation command does not take an edit for a model.
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(environment) {
                    try await ListingCommand.$generator.withValue(StandInGenerator(.failing)) {
                        try await ListingCommand.$spending.withValue(spending) {
                            try await ListingCommand.Generate.parse([
                                "--resume", "made-up-edit-1", "--output", output.path,
                            ]).execute(console: CapturedConsole().console)
                        }
                    }
                }
            }

            let console = CapturedConsole()
            let resume = ["--resume", "made-up-edit-1", "--output", output.path]
            try await edit(resume, editor: { _ in editor }, spending: spending, console: console, answer: false)
            let file = output.appending(path: "edited-made-up-edit.png")
            #expect(FileManager.default.fileExists(atPath: file.path))
            #expect(console.outputText.contains("Edited photo: \(file.path), 8 × 8 pixels"))
            #expect(!console.outputText.contains("This edit costs"))
            #expect(editor.submissions.isEmpty && spending.reservations == 1)
            #expect(spending.settled.map(\.words) == ["$0.05"])
            #expect(catalog.pendingGenerations(now: .distantPast).isEmpty)
            await #expect(throws: ExitCode(2)) {
                try await edit(resume, editor: { _ in editor }, spending: spending)
            }
        }

        /// A lost answer is counted and cannot be resumed.
        @Test func aLostAnswerCannotBeResumed() async throws {
            let spending = StandInSpending()
            let first = CapturedConsole()
            await #expect(throws: ExitCode(1)) {
                try await edit(
                    arguments(), editor: { _ in StandInPhotoEditor(.losesItsAnswer) }, spending: spending,
                    console: first)
            }
            #expect(!first.errorText.contains("--resume"))
            let record = try #require(catalog.pendingGenerations(now: .distantPast).first)
            let editor = StandInPhotoEditor(.done(try edited()))
            await #expect(throws: ExitCode(1)) {
                try await edit(
                    ["--resume", record.taskID, "--output", output.path], editor: { _ in editor }, spending: spending)
            }
            #expect(editor.submissions.isEmpty && spending.settled.isEmpty)
            #expect(try await spending.monthToDate().words == "$0.05")
        }

        /// With no key saved, an edit is refused before the price is shown (decision 447).
        @Test func anEditWithoutAKeyIsRefused() async throws {
            let spending = StandInSpending()
            let console = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(environment) {
                    try await ListingCommand.$secrets.withValue(InMemorySecretStore()) {
                        try await ListingCommand.$editor.withValue({ _ in StandInPhotoEditor(.refuses) }) {
                            try await ListingCommand.$spending.withValue(spending) {
                                try await ListingCommand.EditPhoto.parse(arguments()).execute(console: console.console)
                            }
                        }
                    }
                }
            }
            #expect(spending.reservations == 0 && console.outputText.isEmpty)
            #expect(console.errorText.contains("No Tripo API key is saved."))
        }

        /// A model without a known price, no words and too many words are usage errors.
        @Test func aBadArgumentIsAUsageError() {
            let base = [photo.path, "--output", output.path]
            for arguments in [
                base + ["--instruction", "Remove the books.", "--model", "chat_image_1.5"],
                base + ["--instruction", " "], base + ["--instruction", String(repeating: "a", count: 501)],
                base, ["--instruction", "Remove the books.", "--output", output.path],
                base + ["--resume", "made-up-edit-1"],
                ["--resume", "made-up-edit-1", "--instruction", "Remove the books.", "--output", output.path],
            ] {
                #expect(throws: (any Error).self) { try ListingCommand.EditPhoto.parse(arguments) }
            }
        }
    }
#endif
