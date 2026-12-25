import Foundation

/// The live parts the studio's Catalogs pane needs (decisions 950 and 955), behind the seams the CLI binds too: the
/// network a run fetches over, where plugins' secrets are kept, and what checks a git address out. `AtelierStudioModels`
/// fills it with the live transport, secret store and git checkout of `AtelierListing`; a scripted launch and the tests
/// fill it with stand-ins, so neither reaches the network, the login keychain or git.
public struct PluginServices: Sendable {
    public var transport: any HTTPTransport
    public var secrets: any PluginSecretStore
    /// `nil` on a platform with no git: a git address is then refused.
    public var fetcher: (any PluginSourceFetching)?
    /// Starts a tier-2 plugin's program; `nil` where none is bound (the app does not yet bind one), which refuses every
    /// program plugin with a plain reason (decision 976).
    public var programs: (any PluginProgramHosting)?
    /// One pacer per plugin, shared by the pane's runs and Suggest…'s photos (decision 1790); `nil` paces each alone.
    public var pacers: PluginPacers?

    public init(
        transport: any HTTPTransport, secrets: any PluginSecretStore, fetcher: (any PluginSourceFetching)? = nil,
        programs: (any PluginProgramHosting)? = nil, pacers: PluginPacers? = nil
    ) {
        self.pacers = pacers
        self.programs = programs
        self.transport = transport
        self.secrets = secrets
        self.fetcher = fetcher
    }
}
