import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

#if os(macOS)
    import AtelierListing
#endif

/// `atelier plugins`: catalog plugins (decisions 915 to 917). A plugin is a folder with a `plugin.json` that Drawing Room
/// fetches and translates into the standard catalog format; it never runs anything the plugin supplies. The commands
/// install one from a folder or an https git address, show and tighten its terms, hold its settings and secrets, run it
/// and remove it with everything it owns.
public struct PluginsCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "plugins",
        abstract: "Install, check, run and remove catalog plugins.",
        subcommands: [List.self, Install.self, Check.self, Run.self, Remove.self, SetValue.self, Tighten.self]
    )

    public init() {}

    /// What fetches a plugin's feed: `URLSessionTransport` on macOS. Tests bind a `StandInTransport`
    /// (`everyPluginsCommandTestBindsTheStandIns`).
    @TaskLocal public static var transport: (any HTTPTransport)? = ListingCommand.liveTransport

    /// Where plugins' secrets are kept: the Keychain on macOS. Tests bind an `InMemoryPluginSecrets`.
    @TaskLocal public static var secrets: (any PluginSecretStore)? = PluginsCommand.liveSecrets

    /// What checks a git address out: `GitCheckout` on macOS. Tests bind a `StandInSourceFetcher`.
    @TaskLocal public static var sourceFetcher: (any PluginSourceFetching)? = PluginsCommand.liveFetcher

    /// Asks a yes-or-no question; `nil` when there is no terminal to ask on.
    @TaskLocal public static var confirm: @Sendable (String) -> Bool? = ListingCommand.askOnTerminal

    /// One line of a secret from standard input, not echoed on a terminal; `nil` at the end of input.
    @TaskLocal public static var secretLine: @Sendable () -> String? = PluginsCommand.readSecretLine

    /// The time the commands take as now; tests bind a fixed one, and `nil` is the clock's.
    @TaskLocal public static var now: Date?

    /// How a run waits between requests; tests bind one that returns at once.
    @TaskLocal public static var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    static var clock: @Sendable () -> Date {
        guard let fixed = now else { return { Date() } }
        return { fixed }
    }

    static var liveSecrets: (any PluginSecretStore)? {
        #if os(macOS)
            KeychainPluginSecrets()
        #else
            nil
        #endif
    }

    static var liveFetcher: (any PluginSourceFetching)? {
        #if os(macOS)
            GitCheckout()
        #else
            nil
        #endif
    }

    @Sendable static func readSecretLine() -> String? {
        let tty = isatty(STDIN_FILENO) != 0
        var original = termios()
        if tty {
            FileHandle.standardError.write(Data("Value (not shown): ".utf8))
            tcgetattr(STDIN_FILENO, &original)
            var quiet = original
            quiet.c_lflag &= ~tcflag_t(ECHO)
            tcsetattr(STDIN_FILENO, TCSANOW, &quiet)
        }
        defer {
            if tty {
                tcsetattr(STDIN_FILENO, TCSANOW, &original)
                FileHandle.standardError.write(Data("\n".utf8))
            }
        }
        return readLine()
    }

    /// Parses `arguments` as a plugins subcommand and runs it, writing to `console`: the tests' way in.
    static func execute(_ arguments: [String], console: Console) async throws {
        let command = try parseAsRoot(arguments)
        switch command {
        case let list as List: try list.execute(console: console)
        case let install as Install: try await install.execute(console: console)
        case let check as Check: try check.execute(console: console)
        case let run as Run: try await run.execute(console: console)
        case let remove as Remove: try remove.execute(console: console)
        case let set as SetValue: try set.execute(console: console)
        case let tighten as Tighten: try tighten.execute(console: console)
        default: throw ArgumentParser.ValidationError("Name a plugins command.")
        }
    }

    // MARK: Shared

    static var dataDirectory: URL { DataDirectory.url(environment: CommandEnvironment.current.variables) }
    static var pluginStore: PluginStore { PluginStore(dataDirectory: dataDirectory) }
    static var suggestionStore: SuggestionStore { SuggestionStore(dataDirectory: dataDirectory) }

    /// The secret store, or an exit 1 that says there is none on this platform.
    static func requireSecrets(console: Console) throws -> any PluginSecretStore {
        guard let secrets else {
            console.error("This platform keeps no plugin secrets.")
            throw ExitCode(1)
        }
        return secrets
    }

    /// The plugin `id`'s installed record, or an exit 1 naming the problem.
    static func installedPlugin(_ id: String, store: PluginStore, console: Console) throws -> InstalledPlugin {
        let all: [InstalledPlugin]
        do { all = try store.installed() } catch {
            console.error(error.description)
            throw ExitCode(1)
        }
        guard let plugin = all.first(where: { $0.manifest.id == id }) else {
            console.error("No plugin \(id) is installed.")
            throw ExitCode(1)
        }
        return plugin
    }

    /// The settings of `plugin` that are required and have no value.
    static func missingSettings(of plugin: InstalledPlugin, store: PluginStore, secrets: (any PluginSecretStore)?)
        -> [String]
    {
        let plain = ((try? store.readSettings())?.values[plugin.manifest.id]) ?? [:]
        return plugin.manifest.settings.filter(\.required).filter { setting in
            if setting.secret { return !(secrets?.hasSecret(plugin: plugin.manifest.id, key: setting.key) ?? false) }
            return (plain[setting.key] ?? "").isEmpty
        }.map(\.key)
    }

    /// A terms line for a person: the effective terms in words, with the version.
    static func termsLine(_ terms: SuggestionSourceTerms) -> String {
        terms.words + (terms.termsVersion.map { "; terms version \($0)" } ?? "")
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
