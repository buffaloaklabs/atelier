import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins tighten`.
    public struct Tighten: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "tighten",
            abstract: "Make a plugin's terms stricter than its manifest states.",
            discussion: """
                Your tightenings are kept beside the plugin's acceptance and combined with its terms field by field, \
                taking the stricter: you can stop keeping products, photos or models, hide them in the app, shorten \
                the refresh or removal days, and forbid automated access, never the reverse. Data already stored follows at \
                once: no storing deletes the plugin's products, no photos deletes its photos, and shorter refresh days \
                mark its products out of date sooner. Given none of the \
                options it prints the effective terms. Exit 0, 1 for a loosening or an unknown plugin, 2 on a usage \
                error.
                """
        )

        /// The access a tightening may name.
        enum Access: String, CaseIterable, ExpressibleByArgument {
            case none, feed
        }

        @Argument(help: "The plugin's id.")
        var id: String

        @Flag(help: "Do not keep the plugin's products.")
        var noStore = false

        @Flag(help: "Do not keep its photos.")
        var noPhotos = false

        @Flag(help: "Do not keep its models.")
        var noModels = false

        @Flag(help: "Do not show its products in the app.")
        var noShow = false

        @Option(help: "Mark its products out of date after this many days.")
        var refreshDays: Int?

        @Option(
            help: """
                Record that a product the source dropped must go within this many days; it goes at the next complete \
                run, not by itself.
                """)
        var removalDays: Int?

        @Option(help: ArgumentHelp("Allow at most this access: none or feed.", valueName: "none|feed"))
        var access: Access?

        @Flag(help: "Forget every tightening before applying the options.")
        var clear = false

        public init() {}

        public func run() async throws { try execute(console: .standard) }

        func execute(console: Console) throws {
            let store = PluginsCommand.pluginStore
            let plugin = try PluginsCommand.installedPlugin(id, store: store, console: console)
            let terms = plugin.manifest.terms
            let tightenings: TermsTightenings
            do {
                tightenings = try TermsTightening.apply(
                    TermsTightening.Request(
                        noStore: noStore, noPhotos: noPhotos, noModels: noModels, noShow: noShow,
                        refreshDays: refreshDays, removalDays: removalDays,
                        access: access.flatMap { CatalogTerms.AutomatedAccess(rawValue: $0.rawValue) }, clear: clear),
                    to: plugin.record.tightenings, manifest: terms)
            } catch {
                console.error(error.description)
                if case .belowOne = error { throw ExitCode(2) }
                throw ExitCode(1)
            }
            let effect: StoredTermsEffect
            do {
                effect = try TermsTightening.record(
                    tightenings, for: id, plugins: store, suggestions: PluginsCommand.suggestionStore)
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            console.output(
                "Effective terms of \(id): \(PluginsCommand.termsLine(tightenings.effectiveTerms(of: terms))).")
            for line in TermsTightening.effectLines(effect) { console.output(line) }
        }
    }
}
