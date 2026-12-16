import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins install`.
    public struct Install: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "install",
            abstract: "Install a plugin from a folder or an https git address, after you read its terms.",
            discussion: """
                Copies the plugin into a read-only folder Drawing Room owns, checks its manifest and shows its name, \
                version, license, the hosts it may reach, its terms in words and a hash of its files. Drawing Room \
                enforces the terms a plugin states but does not verify them. Nothing is installed until you answer \
                yes (or pass --yes). A git address must be https; submodules are not fetched. Exit 0 when \
                installed, 1 when refused, invalid or declined, 2 on a usage error.
                """
        )

        @Argument(help: "A folder holding plugin.json, or an https:// git address.")
        var source: String

        @Flag(help: "Install without asking.")
        var yes = false

        public init() {}

        public func run() async throws { try await execute(console: .standard) }

        func execute(console: Console) async throws {
            let parsed: PluginInstallSource
            do { parsed = try PluginInstallSource.parse(source) } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
            if case .git = parsed, PluginsCommand.sourceFetcher == nil {
                console.error("This platform cannot fetch a git address; name a folder.")
                throw ExitCode(2)
            }
            let store = PluginsCommand.pluginStore
            let installer = PluginInstaller(
                store: store, fetcher: PluginsCommand.sourceFetcher ?? NoFetcher(), now: PluginsCommand.clock,
                programs: PluginsCommand.programHost)
            let plan: PluginInstallPlan
            do { plan = try await installer.prepare(parsed) } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            let manifest = plan.manifest
            let terms = SuggestionSourceTerms(manifest.terms.catalogTerms, termsVersion: manifest.terms.termsVersion)
            console.output("\(manifest.name) \(manifest.version) (id \(manifest.id), tier \(manifest.tier))")
            console.output("  license: \(manifest.license)")
            console.output("  from: \(plan.origin.words)")
            console.output("  hosts it may reach: \(manifest.network.hosts.joined(separator: ", "))")
            console.output("  terms: \(PluginsCommand.termsLine(terms))")
            if let credit = manifest.terms.attribution { console.output("  attribution: \(credit)") }
            if let program = manifest.program {
                console.output(
                    "  program: "
                        + (program.interpreter.map { "a script, run by \($0)" }
                            ?? "a compiled program, which must be signed")
                        + " (\(program.executable))")
                console.output(
                    "  it runs in a sandbox on this Mac: it writes only a scratch folder, has no network, and Drawing Room "
                        + "fetches for it from the hosts above")
                for line in PluginsCommand.programReach(program) { console.output(line) }
                console.output(
                    "  its limits: \(PluginCeilings.programCPUSeconds) s of CPU, "
                        + "\(PluginCeilings.programMemoryBytes / (1024 * 1024)) MiB of memory, "
                        + "\(Int(program.maxRunSeconds.map(Double.init) ?? PluginCeilings.maxRunSeconds)) s in all")
            }
            let secrets = manifest.settings.filter(\.secret).map(\.key)
            if !manifest.settings.isEmpty {
                console.output("  settings: \(manifest.settings.map(\.key).joined(separator: ", "))")
                if !secrets.isEmpty { console.output("  kept in the Keychain: \(secrets.joined(separator: ", "))") }
            }
            console.output("  files hash: \(plan.treeHash)")
            for finding in plan.findings { console.output("  \(finding)") }
            console.output("Drawing Room enforces these terms but does not verify them.")
            if plan.hasErrors {
                installer.discard(plan)
                console.error("The plugin's manifest has errors; nothing is installed.")
                throw ExitCode(1)
            }
            if !yes {
                let question =
                    manifest.tier == 2
                    ? "Trust this program to run on this Mac, in the sandbox? [y/N]" : "Install? [y/N]"
                guard let answer = PluginsCommand.confirm(question) else {
                    installer.discard(plan)
                    console.error("There is no terminal to ask on; pass --yes to install.")
                    throw ExitCode(1)
                }
                guard answer else {
                    installer.discard(plan)
                    console.output("Not installed.")
                    throw ExitCode(1)
                }
            }
            let installed: InstalledPlugin
            do { installed = try installer.accept(plan) } catch {
                installer.discard(plan)
                console.error(error.description)
                throw ExitCode(1)
            }
            console.output("Installed \(installed.manifest.id).")
            for setting in manifest.settings where setting.required {
                console.output("Set \(setting.key) with `atelier plugins set \(manifest.id) \(setting.key)`.")
            }
            console.output("Run it with `atelier plugins run \(manifest.id)`.")
        }
    }

    /// The fetcher of a platform with no git: refuses every address.
    struct NoFetcher: PluginSourceFetching {
        func fetch(_ remote: GitRemote, into folder: URL) async throws(PluginInstallError) -> GitCheckoutResult {
            throw .checkoutFailed("this platform cannot fetch a git address")
        }
    }
}
