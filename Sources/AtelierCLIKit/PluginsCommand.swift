import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

#if os(macOS)
    import AtelierListing
    import AtelierPluginHost
#endif

/// `atelier plugins`: catalog plugins (decisions 915 to 917 and 960 to 969). A tier-1 plugin is a folder with a
/// `plugin.json` that Drawing Room fetches and translates into the standard catalog format, running nothing the plugin
/// supplies; a tier-2 plugin is a program Drawing Room runs in a sandbox with no network. The commands
/// install one from a folder or an https git address, show and tighten its terms, hold its settings and secrets, run it
/// and remove it with everything it owns.
public struct PluginsCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "plugins",
        abstract: "Install, check, run and remove catalog plugins.",
        subcommands: [List.self, Install.self, Check.self, Run.self, Remove.self, SetValue.self, Tighten.self]
    )

    public init() {}

    /// What fetches a plugin's feed. Unbound by default: the executable binds the live one with `withLiveParts` (on
    /// macOS `URLSessionTransport`), and tests bind a `StandInTransport` (`everyPluginsCommandTestBindsTheStandIns`), so
    /// a test that forgets to bind one fails with "no transport" and reaches no network.
    @TaskLocal public static var transport: (any HTTPTransport)? = nil

    /// Where plugins' secrets are kept: unbound by default, the Keychain on macOS through `withLiveParts`. Tests bind
    /// an `InMemoryPluginSecrets`.
    @TaskLocal public static var secrets: (any PluginSecretStore)? = nil

    /// What checks a git address out: unbound by default, `GitCheckout` on macOS through `withLiveParts`. Tests bind a
    /// `StandInSourceFetcher`.
    @TaskLocal public static var sourceFetcher: (any PluginSourceFetching)? = nil

    /// What starts a tier-2 plugin's program (decisions 960 and 965): unbound by default, `SandboxedProgramHost` on macOS
    /// through `withLiveParts`. Tests bind a `StandInProgramHost`, so no test starts a program or `sandbox-exec`.
    @TaskLocal public static var programHost: (any PluginProgramHosting)? = nil

    /// Runs `body` with the live network, Keychain and git bound: the executable's entry, as `StudioModel`'s services
    /// are bound by the app. Nothing else binds them, so no test reaches a live part by forgetting a stand-in.
    public static func withLiveParts<Result: Sendable>(_ body: @Sendable () async -> Result) async -> Result {
        await $transport.withValue(ListingCommand.liveTransport) {
            await $secrets.withValue(liveSecrets) {
                await $sourceFetcher.withValue(liveFetcher) {
                    await $programHost.withValue(liveProgramHost) { await body() }
                }
            }
        }
    }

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

    static var liveProgramHost: (any PluginProgramHosting)? {
        #if os(macOS)
            SandboxedProgramHost()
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

    /// Ends every program still running at once, for a second interrupt (decision 970).
    static func killPrograms() {
        #if os(macOS)
            ProgramGroups.killAll()
        #endif
    }

    /// Runs `work` so that an interrupt cancels it, which ends a running program through its normal path (`cancel`,
    /// then SIGTERM, then SIGKILL); a second interrupt kills every program group at once (decision 970).
    static func interruptible(_ work: @escaping @Sendable () async throws -> Void) async throws {
        try await Interrupt.cancelingOnSignal(
            onRepeat: {
                killPrograms()
                Interrupt.quit(status: 130)
            }, work)
    }

    /// Parses `arguments` as a plugins subcommand and runs it, writing to `console`: the tests' way in.
    static func execute(_ arguments: [String], console: Console) async throws {
        let command = try parseAsRoot(arguments)
        switch command {
        case let list as List: try list.execute(console: console)
        case let install as Install: try await install.execute(console: console)
        case let check as Check: try await check.execute(console: console)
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
            console.error("No plugin secret store is available (none on this platform, or none bound).")
            throw ExitCode(1)
        }
        return secrets
    }

    /// The plugin `id`, verified: its copy must still equal what the owner accepted. An exit 1 names the problem.
    static func installedPlugin(_ id: String, store: PluginStore, console: Console) throws -> InstalledPlugin {
        do { return try store.verify(id) } catch {
            if case .notInstalled = error {
                console.error("No plugin \(id) is installed.")
            } else {
                console.error(error.description)
            }
            throw ExitCode(1)
        }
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

    /// What a program may read and run beyond its own folder, for the install and check prompts (decision 970): the
    /// system's folders and its interpreter's Homebrew folder, and where a linked interpreter really is.
    static func programReach(_ program: PluginProgram) -> [String] {
        let real = program.interpreter.map { ProgramFiles.realPath(of: URL(fileURLWithPath: $0)).path }
        let prefix = real.flatMap(ProgramSandboxProfile.interpreterPrefix(for:))
        var lines = [
            "  it may also read: "
                + ProgramSandboxProfile.readableSummary(interpreterPrefix: prefix).joined(separator: ", ")
        ]
        if let real, real != program.interpreter { lines.append("  its interpreter is really \(real)") }
        return lines
    }

    /// A terms line for a person: the effective terms in words, with the version.
    static func termsLine(_ terms: SuggestionSourceTerms) -> String {
        terms.words + (terms.termsVersion.map { "; terms version \($0)" } ?? "")
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
