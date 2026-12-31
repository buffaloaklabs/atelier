import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension SuggestionsCommand {
    /// `atelier suggestions sizes`.
    public struct Sizes: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            commandName: "sizes",
            abstract: "Read the sizes a catalog source leaves out from its products' own pages, resumably.",
            discussion: """
                Only for an installed plugin whose terms, with your tightenings, have automated access allowed and \
                let its products be stored. Takes the source's furniture with no usable size and asks for each page \
                once, one at a time, at the plugin's pace and never above one a second, following each host's \
                robots.txt. Only the page's HTML is fetched; no script runs and no model is called. Sizes go to \
                suggestions/page-sizes.json, where the app keeps those it reads, and a page with no size is not \
                asked for again within the source's refresh days; nor is a size kept when the page gives several and \
                does not say which is the product's. The plugin cannot be run, updated, \
                tightened or removed meanwhile: interrupt the reading first. Each page is kept as it is read, so run \
                it again to go on. Exit 0 when it ends, finished or at --limit; 3 \
                when the store refuses a page, asks twice for fewer requests, has a robots.txt that cannot be read \
                or stops answering; 130 when interrupted, by you or because the source was removed or its terms \
                became stricter meanwhile; 1 when the index cannot be read or written or the plugin is busy; 2 on a \
                usage error or a source whose terms do not allow it.
                """
        )

        /// The pages between two lines of progress.
        static let progressEvery = 25

        @Argument(help: "The catalog's source ID.")
        var source: String

        @Option(help: "Stop after asking for this many pages.")
        var limit: Int?

        public init() {}

        public func run() async throws {
            try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
        }

        func execute(console: Console) async throws {
            guard limit.map({ $0 >= 1 }) ?? true else {
                throw ArgumentParser.ValidationError("--limit must be positive.")
            }
            let store = SuggestionsCommand.store
            guard let reader = SourceRegistry.loadInstalled(store: store).source(id: source) else {
                console.error("No catalog source '\(PlainText.oneLine(source))' is installed.")
                throw ExitCode(2)
            }
            if let why = SuggestionPageSizePass.refusal(of: source, terms: reader.terms) {
                console.error(why)
                throw ExitCode(2)
            }
            guard store.hasIndex else {
                console.error("No suggestion index yet; run `atelier suggestions index \(source)` first.")
                throw ExitCode(2)
            }
            guard let base = SuggestionsCommand.transport else {
                console.error("No network transport is available (none on this platform, or none bound).")
                throw ExitCode(1)
            }
            let found: PluginPageAccess?
            // Held for the whole reading, as a run holds it: no run asks the store at the same time with a pace of its
            // own, and no update changes the hosts or the pace meanwhile.
            let lock: PluginLock
            do throws(PluginInstallError) {
                let plugins = PluginStore(
                    dataDirectory: DataDirectory.url(environment: CommandEnvironment.current.variables))
                lock = try plugins.lockPlugin(source)
                found = try plugins.pageAccess(for: source, base: base, sleep: SuggestionsCommand.pageSleep)
            } catch {
                console.error(PlainText.oneLine(error.description))
                if case .busy = error { throw ExitCode(1) }
                throw ExitCode(2)
            }
            defer { lock.release() }
            guard let access = found else {
                console.error("\(source) is not an installed plugin, so no hosts or pace are declared for its pages.")
                throw ExitCode(2)
            }
            let summary: SuggestionPageSizeSummary
            do throws(SuggestionStoreError) {
                guard let hold = try store.holdPageReading() else {
                    throw SuggestionStoreError.unwritable(
                        path: store.pageSizesFile.path, reason: "another `suggestions sizes` is running")
                }
                defer { hold.release() }
                let pass = SuggestionPageSizePass(
                    store: store, source: source, access: access, limit: limit, sleep: SuggestionsCommand.pageSleep,
                    now: SuggestionsCommand.clock)
                let plan = try pass.plan()
                let products = plan.pages.reduce(0) { $0 + $1.products.count }
                console.output("\(products) products of \(source) have no size, on \(plan.pages.count) pages to read.")
                if plan.outOfReach > 0 {
                    console.output(
                        "\(plan.outOfReach) more have no https page on the hosts the plugin declares; left alone.")
                }
                summary = try await pass.run(plan) { summary in
                    guard summary.done % Self.progressEvery == 0 else { return }
                    console.output(
                        "\(summary.done) of \(summary.planned) pages: \(summary.sized) with a size, "
                            + "\(summary.withoutSize) without.")
                }
            } catch {
                console.error(PlainText.oneLine(error.description))
                throw ExitCode(1)
            }
            for trouble in summary.troubles { console.output(PlainText.oneLine(trouble)) }
            console.output(
                "\(summary.read) pages read: \(summary.sized) with a size, for \(summary.productsSized) products, and "
                    + "\(summary.withoutSize) without one. \(summary.disallowed) kept out by robots.txt, "
                    + "\(summary.gone) gone, \(summary.refused) refused, \(summary.failed) failed; "
                    + "\(summary.planned - summary.done) left.")
            switch summary.status {
            case .finished: console.output("Status: finished.")
            case .stoppedAtLimit: console.output("Status: stopped at the limit.")
            case .interrupted:
                console.output("Status: interrupted.")
                throw ExitCode(130)
            case .withdrawn(let why):
                console.output(PlainText.oneLine(why))
                throw ExitCode(130)
            case .stopped(let why):
                console.output(PlainText.oneLine(why))
                throw ExitCode(3)
            }
        }
    }
}
