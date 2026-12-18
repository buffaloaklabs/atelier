import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import Foundation
import FoundationModels

extension PiecesCommand {
    /// `atelier pieces judge-styles` (decision 1064): the style judge on every piece with a photo and no current
    /// reading, each call counted in the ledger as it is made.
    public struct JudgeStyles: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            commandName: "judge-styles",
            abstract: "Judge the style of every piece in a catalog that has a photo and no current reading.",
            discussion: """
                Reads the catalog in --pieces (a house's pieces/ folder) and, for each piece whose catalog entry under \
                the data directory's catalog/ has a photo, asks --model for its style against the playbook's profiles \
                (with the owner's override and personal profile) on its main photo, its name, maker, kind and \
                finishes; never its notes. The reading is written into the piece beside any style the owner chose, \
                which is never overwritten; a piece whose owner chose its style is left alone. A piece is judged \
                again only when its photo or the prompt version changes, or with --force, which also judges a piece \
                judged before a profile shipped. A photo that does not decode makes no call. Pieces with a model and no photo are listed \
                and left for Drawing Room, which draws the model; pieces with neither are listed. Each call is \
                counted in the data directory's ledger as it is made (stand-in calls are not counted), under no cap \
                unless --cap names one. pcc runs only through the signed CLI (`just pieces judge-styles`). With --dry-run no call is made. Exit 0; 1 when the catalog cannot be read or \
                written, or a call is refused; 2 on a usage error; 130 when interrupted.
                """
        )

        @Option(help: "The pieces/ folder of a house.")
        var pieces: String

        @Option(help: "The style judge's model.")
        var model: String = "pcc"

        @Option(help: ArgumentHelp("The judge's prompt version: 1 or 2.", valueName: "version"))
        var promptVersion: Int = SuggestionsCommand.defaultPromptVersion

        @Option(help: "Stop after this many calls.")
        var limit: Int?

        @Option(help: "Refuse a call once the ledger holds this many calls of the model's billing; no cap by default.")
        var cap: Int?

        @Flag(help: "Judge pieces whose reading is current again, such as those judged before a profile shipped.")
        var force = false

        @Flag(help: "List the pieces that would be judged, and make no call.")
        var dryRun = false

        public init() {}

        public func run() async throws {
            try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
        }

        func execute(console: Console) async throws {
            guard StyleJudgePrompt.versions.contains(promptVersion) else {
                throw ArgumentParser.ValidationError(
                    "--prompt-version must be from \(StyleJudgePrompt.versions.lowerBound) to "
                        + "\(StyleJudgePrompt.versions.upperBound), not \(promptVersion).")
            }
            guard limit.map({ $0 >= 1 }) ?? true else {
                throw ArgumentParser.ValidationError("--limit must be positive.")
            }
            guard cap.map({ $0 >= 0 }) ?? true else {
                throw ArgumentParser.ValidationError("--cap must not be negative.")
            }
            let environment = CommandEnvironment.current
            let descriptor = try environment.descriptor(model)
            let profiles = try SuggestionsCommand.profiles(console: console)
            let judge: any PieceStyleJudging
            if dryRun {
                // A dry run makes no model at all (decision 1075).
                judge = StandInPieceStyleJudge(promptVersion: promptVersion) { _, _ in nil }
            } else {
                let languageModel: any LanguageModel
                do {
                    languageModel = try descriptor.make()
                } catch {
                    console.error("\(descriptor.name) could not be made: \(error)")
                    throw ExitCode(2)
                }
                // A model that bills nothing, the stand-in, makes no real call: the ledger has no entry for it
                // (decision 934). Every other call is counted as it is made, so a crash loses none, under no cap
                // unless --cap names one (decisions 1064 and 1075).
                let ledger = BudgetLedger(url: environment.dataDirectory.appending(path: "evals/ledger.json"), cap: cap)
                let accounting: CallAccounting = descriptor.billing == .none ? .uncounted : .counted(in: ledger)
                if descriptor.billing == .none {
                    console.output(
                        "The stand-in model answers with made-up judgments from the piece's name; no real model is "
                            + "called.")
                }
                judge = PieceStyleJudgeAdapter(
                    descriptor: descriptor, model: languageModel, promptVersion: promptVersion, accounting: accounting)
            }
            let catalog = LocalProductCatalog(url: environment.dataDirectory.appending(path: "catalog"))
            let pass = PieceStyleJudgingPass(
                pieces: PieceCatalog(url: URL(fileURLWithPath: pieces)), catalog: catalog, judge: judge,
                modelName: descriptor.name, profiles: profiles)
            let summary: PieceStyleJudgingSummary
            do {
                summary = try await pass.run(rejudge: force, dryRun: dryRun, limit: limit)
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            for line in Self.lines(summary, dryRun: dryRun) { console.output(line) }
            if summary.refusal != nil { throw ExitCode(1) }
            if Task.isCancelled { throw ExitCode(130) }
        }

        /// The summary, a line per group that is not empty.
        static func lines(_ summary: PieceStyleJudgingSummary, dryRun: Bool) -> [String] {
            var lines: [String] = []
            func group(_ label: String, _ ids: [String]) {
                if !ids.isEmpty { lines.append("\(label) (\(ids.count)): \(ids.joined(separator: ", "))") }
            }
            if dryRun {
                group("Would judge", summary.wouldJudge)
            } else {
                group("Judged", summary.judged)
            }
            group("Already current", summary.current)
            group("Style chosen by you, left alone", summary.ownersChoice)
            group("Model and no photo, left for Drawing Room", summary.modelOnly)
            group("No photo on this Mac and no model", summary.noSource)
            group("Photo could not be read, so no call was made on it", summary.unreadablePhotos)
            group("Changed while judged, not written", summary.changedMeanwhile)
            let failed = summary.failed.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value.rawValue))" }
            if !failed.isEmpty { lines.append("Failed (\(failed.count)): \(failed.joined(separator: ", "))") }
            if let refusal = summary.refusal { lines.append("Stopped: \(refusal)") }
            if summary.stoppedAtLimit { lines.append("Stopped at --limit; run it again to go on.") }
            lines.append("\(summary.calls) call\(summary.calls == 1 ? "" : "s").")
            return lines
        }
    }
}
