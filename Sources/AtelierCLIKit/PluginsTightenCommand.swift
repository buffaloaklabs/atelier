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
                the refresh or removal days, and forbid automated access, never the reverse. Given none of the \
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

        @Option(help: "Treat its products as expired after this many days.")
        var refreshDays: Int?

        @Option(help: "Delete products it dropped within this many days.")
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
            var tightenings = clear ? TermsTightenings() : plugin.record.tightenings
            if noStore { tightenings.storeProducts = false }
            if noPhotos { tightenings.keepPhotos = false }
            if noModels { tightenings.keepModels = false }
            if noShow { tightenings.showInApp = false }
            try tighten(
                &tightenings.refreshDays, to: refreshDays, manifest: terms.refreshDays, name: "--refresh-days",
                console: console)
            try tighten(
                &tightenings.removalDeadlineDays, to: removalDays, manifest: terms.removalDeadlineDays,
                name: "--removal-days", console: console)
            if let access {
                let wanted = CatalogTerms.AutomatedAccess(rawValue: access.rawValue) ?? .feed
                guard Self.rank(wanted) <= Self.rank(terms.automatedAccess) else {
                    console.error(
                        "--access \(access.rawValue) would loosen the manifest's \(terms.automatedAccess.rawValue): "
                            + "tightening only.")
                    throw ExitCode(1)
                }
                if let existing = tightenings.automatedAccess, Self.rank(existing) < Self.rank(wanted) {
                    // An earlier, stricter tightening stays.
                } else {
                    tightenings.automatedAccess = wanted
                }
            }
            if tightenings != plugin.record.tightenings {
                do { try store.updateTrust { $0.plugins[id]?.tightenings = tightenings } } catch {
                    console.error(error.description)
                    throw ExitCode(1)
                }
            }
            console.output(
                "Effective terms of \(id): \(PluginsCommand.termsLine(tightenings.effectiveTerms(of: terms))).")
        }

        /// Sets `current` to `requested` when that is stricter than both the manifest and what is already set.
        private func tighten(
            _ current: inout Int?, to requested: Int?, manifest: Int?, name: String, console: Console
        ) throws {
            guard let requested else { return }
            guard requested >= 1 else {
                console.error("\(name) must be at least 1.")
                throw ExitCode(2)
            }
            if let manifest, requested > manifest {
                console.error("\(name) \(requested) would loosen the manifest's \(manifest): tightening only.")
                throw ExitCode(1)
            }
            current = min(current ?? requested, requested)
        }

        private static func rank(_ access: CatalogTerms.AutomatedAccess) -> Int {
            switch access {
            case .none: 0
            case .feed: 1
            case .allowed: 2
            }
        }
    }
}
