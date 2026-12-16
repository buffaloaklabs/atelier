import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins set`.
    public struct SetValue: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "set",
            abstract: "Give one of a plugin's declared settings its value.",
            discussion: """
                A secret setting is read as one line from standard input, never from an argument, and is kept in the \
                Keychain as plugin.<id>.<key>; it is never shown. Any other setting takes --value and is saved in \
                plugins/settings.json. A secret shorter than \(SecretRedactor.minimumSecretLength) characters is \
                refused. Exit 0, 1 for an undeclared key or a refused value, 2 on a usage error.
                """
        )

        @Argument(help: "The plugin's id.")
        var id: String

        @Argument(help: "The setting's key, as the plugin declares it.")
        var key: String

        @Option(help: "The value of a setting that is not secret.")
        var value: String?

        public init() {}

        public func run() async throws { try execute(console: .standard) }

        func execute(console: Console) throws {
            let store = PluginsCommand.pluginStore
            let plugin = try PluginsCommand.installedPlugin(id, store: store, console: console)
            guard let setting = plugin.manifest.settings.first(where: { $0.key == key }) else {
                let declared = plugin.manifest.settings.map(\.key)
                console.error(
                    "The plugin \(id) declares no setting \(key)"
                        + (declared.isEmpty ? "." : "; it declares \(declared.joined(separator: ", "))."))
                throw ExitCode(1)
            }
            if setting.secret {
                guard value == nil else {
                    console.error("\(key) is a secret: it is read from standard input, never from an argument.")
                    throw ExitCode(1)
                }
                let secrets = try PluginsCommand.requireSecrets(console: console)
                guard let line = PluginsCommand.secretLine() else {
                    console.error("No value was read from standard input.")
                    throw ExitCode(1)
                }
                do { try secrets.save(line, plugin: id, key: key) } catch {
                    console.error(error.description)
                    throw ExitCode(1)
                }
                console.output("Saved the secret \(key) for \(id).")
            } else {
                guard let value, !value.isEmpty else {
                    console.error("\(key) is not a secret: give its value with --value.")
                    throw ExitCode(1)
                }
                let checked: String
                do { checked = try PluginSettingEntry.checkedPlain(value, key: key) } catch {
                    console.error("The value may not hold a line break or a control character.")
                    throw ExitCode(1)
                }
                do { try store.updateSettings { $0.values[id, default: [:]][key] = checked } } catch {
                    console.error(error.description)
                    throw ExitCode(1)
                }
                console.output("Saved \(key) for \(id).")
            }
        }
    }
}
