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
            for line in PluginInstallSummary.lines(plan) { console.output(line) }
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
            if manifest.tier == 1, manifest.feed?.pages?.from == .user {
                let host = manifest.feed.flatMap { URL(string: $0.url)?.host() } ?? "its site"
                console.output(
                    "It fetches nothing: send it a product page from \(host) with Send to Drawing Room in Safari.")
            } else {
                console.output("Run it with `atelier plugins run \(manifest.id)`.")
            }
        }
    }

    /// The fetcher of a platform with no git: refuses every address.
    struct NoFetcher: PluginSourceFetching {
        func fetch(_ remote: GitRemote, into folder: URL) async throws(PluginInstallError) -> GitCheckoutResult {
            throw .checkoutFailed("this platform cannot fetch a git address")
        }
    }
}
