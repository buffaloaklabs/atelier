import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins update` (decision 990).
    public struct Update: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "update",
            abstract: "Update an installed plugin from its source, after you read what changed.",
            discussion: """
                Reads the plugin again from the folder or https git address it was installed from (or --from), \
                checks it as install does and shows what changed: its version, the manifest fields, the hosts, the \
                settings, the terms in words, the tier, the program and the hash of its files. Nothing changes until \
                you answer yes (or pass --yes). Your settings, secrets and tightenings are kept where the new version \
                still declares them; a dropped setting's value and a dropped secret are deleted. The products already \
                fetched are kept, under the new terms where those are stricter. An update that changes nothing says \
                so; it still finishes what an interrupted update left (dropped settings and secrets, terms applied to stored \
                data). --yes does not accept an update that adds a host, changes the tier or changes the program: answer the \
                question, or add --accept-new-reach. An unchanged update whose terms would delete stored data asks first. Exit 0 when updated or unchanged, 1 when refused, invalid or declined, 2 on a \
                usage error.
                """
        )

        @Argument(help: "The plugin's id.")
        var id: String

        @Option(help: "A folder holding plugin.json, or an https:// git address, in place of the recorded source.")
        var from: String?

        @Flag(help: "Update without asking, unless the update adds a host, changes the tier or changes the program.")
        var yes = false

        @Flag(help: "With --yes, also accept an update that adds a host, changes the tier or changes the program.")
        var acceptNewReach = false

        public init() {}

        public func run() async throws { try await execute(console: .standard) }

        func execute(console: Console) async throws {
            var source: PluginInstallSource?
            if let from {
                do { source = try PluginInstallSource.parse(from) } catch {
                    console.error(error.description)
                    throw ExitCode(2)
                }
            }
            let store = PluginsCommand.pluginStore
            let updater = PluginUpdater(
                store: store, fetcher: PluginsCommand.sourceFetcher ?? NoFetcher(), now: PluginsCommand.clock,
                secrets: PluginsCommand.secrets, suggestionStore: PluginsCommand.suggestionStore,
                programs: PluginsCommand.programHost)
            let plan: PluginUpdatePlan
            do { plan = try await updater.prepare(id: id, from: source) } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            for line in PluginUpdateSummary.lines(plan) { console.output(line) }
            if plan.isUnchanged {
                // What an interrupted update left undone is finished (decision 994), but data is deleted only after a
                // yes, as for any update (decision 996).
                if !plan.dataLoss.isEmpty, !yes {
                    guard let answer = PluginsCommand.confirm("Apply the terms and delete it? [y/N]") else {
                        updater.discard(plan)
                        console.error("There is no terminal to ask on; pass --yes to apply the terms.")
                        throw ExitCode(1)
                    }
                    guard answer else {
                        updater.discard(plan)
                        console.output("Nothing was deleted.")
                        throw ExitCode(1)
                    }
                }
                let outcome: PluginUpdateOutcome
                do { outcome = try updater.accept(plan) } catch {
                    console.error(error.description)
                    throw ExitCode(1)
                }
                console.output("Nothing changed; \(id) is as you accepted it.")
                for line in PluginUpdateSummary.outcomeLines(outcome) { console.output(line) }
                return
            }
            if plan.hasErrors {
                updater.discard(plan)
                console.error("The new version's manifest has errors; nothing is updated.")
                throw ExitCode(1)
            }
            let widens =
                plan.reasons.contains(.tier) || plan.reasons.contains(.program) || !plan.changes.hostsAdded.isEmpty
            if yes, widens, !acceptNewReach {
                // A script's yes does not reach a new host or a program it never ran (decisions 993 and 996).
                updater.discard(plan)
                console.error(
                    "The update adds a host, changes the tier or changes the program, which --yes does not accept; "
                        + "answer the question, or pass --accept-new-reach with --yes.")
                throw ExitCode(1)
            }
            if !yes {
                let question =
                    plan.manifest.tier == 2
                    ? "Trust this program to run on this Mac, in the sandbox? [y/N]" : "Update? [y/N]"
                guard let answer = PluginsCommand.confirm(question) else {
                    updater.discard(plan)
                    console.error("There is no terminal to ask on; pass --yes to update.")
                    throw ExitCode(1)
                }
                guard answer else {
                    updater.discard(plan)
                    console.output("Not updated.")
                    throw ExitCode(1)
                }
            }
            let outcome: PluginUpdateOutcome
            do { outcome = try updater.accept(plan) } catch {
                updater.discard(plan)
                console.error(error.description)
                throw ExitCode(1)
            }
            console.output("Updated \(id) to \(outcome.installed.manifest.version).")
            for line in PluginUpdateSummary.outcomeLines(outcome) { console.output(line) }
            for setting in plan.changes.settingsAdded where setting.required {
                console.output("Set \(setting.key) with `atelier plugins set \(id) \(setting.key)`.")
            }
            for key in plan.changes.settingsTurnedSecret + plan.changes.settingsTurnedPlain {
                console.output("Set \(key) again with `atelier plugins set \(id) \(key)`.")
            }
        }
    }
}
