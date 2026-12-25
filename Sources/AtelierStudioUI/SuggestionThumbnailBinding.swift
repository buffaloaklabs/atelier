#if os(macOS)
    import AtelierStudio
    import Foundation

    /// What Suggest…'s thumbnails load through, and whether a source with no manifest may ask (decision 1021). The two
    /// travel together, so a launch cannot open the made-up feed's rows over the live network: only `drawn()`, the
    /// stand-in that draws made-up photos, lets a source with no manifest ask.
    struct SuggestionThumbnailBinding: Sendable {
        /// Makes one loader for a sheet.
        let makeLoader: @Sendable () -> any SuggestionThumbnailLoading
        /// Whether a source with no manifest may ask its loader; only for a loader that reaches no network.
        let scripted: Bool

        /// Private, so `scripted` is only ever written in the factories below, where a guard can see it.
        private init(makeLoader: @escaping @Sendable () -> any SuggestionThumbnailLoading, scripted: Bool) {
            self.makeLoader = makeLoader
            self.scripted = scripted
        }

        /// The app's: `SuggestionThumbnailLoader` over `transport` for the plugins and index under `dataDirectory`,
        /// taking turns with the Catalogs pane's runs through `pacers` (decision 1790).
        static func live(
            transport: any HTTPTransport, dataDirectory: URL, pacers: PluginPacers?
        ) -> SuggestionThumbnailBinding {
            SuggestionThumbnailBinding(
                makeLoader: {
                    SuggestionThumbnailLoader(base: transport, dataDirectory: dataDirectory, pacers: pacers)
                },
                scripted: false)
        }

        /// `--suggestion-script`'s: made-up photos drawn for `example.com` hosts (decision 1014).
        static func drawn() -> SuggestionThumbnailBinding {
            SuggestionThumbnailBinding(
                makeLoader: { StandInThumbnailLoader { SampleThumbnailImages.photo(for: $0) } }, scripted: true)
        }

        /// A test's: `loader` as given, held to the live rule unless the test draws with it.
        static func standIn(_ loader: StandInThumbnailLoader, scripted: Bool) -> SuggestionThumbnailBinding {
            SuggestionThumbnailBinding(makeLoader: { loader }, scripted: scripted)
        }
    }
#endif
