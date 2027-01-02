#if os(macOS)
    import AtelierCore
    import AtelierDevModels
    import AtelierListing
    import AtelierObjectCapture
    import AtelierStudio
    import AtelierStudioUI
    import DrawingRoomLink
    import Foundation

    /// The app's `StudioServices` in one call, so its one source stays small (decision 376).
    public enum StudioAppSupport {
        /// The piece extraction, the designer and the critic over the one launch budget, the budget's tally, the
        /// child processes ended on quit, a shared house's iCloud downloads, file coordination and folder watcher
        /// (decisions 753 to 755), the app's own iCloud Drive folder (decision 810), and Vision reading a Nix reading's
        /// image (decision 859), the Catalogs pane's network, Keychain and git (decisions 950 and 955), and the style
        /// judge over the launch budget (decision 1063), the Claude account Settings shows (decision 1181), the owner's
        /// taste log (decision 1246), and the designer conversation's parser over the launch budget (decision 1212).
        public static func services() -> StudioServices {
            StudioServices(
                pieceExtractor: StudioPieceExtractor(budget: .shared), designer: StudioDesigner(),
                critic: StudioCritic(), calls: StudioCallBudget.shared, endChildProcesses: endChildProcesses,
                killChildProcesses: { ProcessGroups.killEveryGroup() },
                captureProcessor: PhotogrammetryCaptureProcessor(), listing: listingServices(),
                secrets: KeychainSecretStore(), listingInbox: LiveListingInbox.url(),
                makeAnchoredViewer: { anchoredViewer() }, cloudFiles: SystemCloudFiles(),
                fileCoordinator: SystemFileCoordinator(), makeHouseWatcher: { SystemHouseWatcher(house: $0) },
                appCloudContainer: SystemAppCloudContainer(), scanText: VisionScanTextReader(),
                plugins: PluginServices(
                    transport: URLSessionTransport(), secrets: KeychainPluginSecrets(), fetcher: GitCheckout(),
                    pacers: PluginPacers()),
                pieceStyleJudge: StudioPieceStyleJudge(budget: .shared), claudeAccount: LiveClaudeAccountReader(),
                taste: TasteLog.live(), editParser: StudioEditParser(budget: .shared),
                lookMatcher: StudioLookMatcher(budget: .shared),
                interviewer: StudioInterviewer(budget: .shared))
        }

        /// The anchored viewer over the live link (decision 526): Bonjour, TLS over the local network and the login
        /// keychain (decision 531), this Mac named as the system names it, under an ID kept in the app's defaults.
        @MainActor
        static func anchoredViewer(defaults: UserDefaults = .standard) -> any AnchoredViewerSending {
            let macID: UUID
            if let kept = defaults.string(forKey: "AnchoredMacID").flatMap(UUID.init(uuidString:)) {
                macID = kept
            } else {
                macID = UUID()
                defaults.set(macID.uuidString, forKey: "AnchoredMacID")
            }
            let work = FileManager.default.temporaryDirectory.appending(path: "drawing-room-link")
            try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            return AnchoredViewer(
                browser: NetworkLinkBrowser(), transport: NetworkLinkTransport(), keys: KeychainLinkKeyStore.mac,
                macID: macID, macName: Host.current().localizedName ?? "Mac", workFolder: work)
        }

        /// Add from Product Page's live services (decision 448): the offscreen page loader, the network, the catalog
        /// under the data directory, the model preparer, Tripo generating, retexturing and editing photos with the key
        /// read from the Keychain at each call (decisions 447, 569 and 1340), the ledger's spending and the photo
        /// sampler, with the piece extraction over the launch budget.
        public static func listingServices(
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> ListingServices {
            let transport = URLSessionTransport()
            // One client generates, retextures (Retexture with Tripo…; decision 569) and edits a photo (decision 1340).
            let tripo = TripoClient.live()
            return ListingServices(
                pageLoader: OffscreenPageLoader.live, transport: transport,
                catalog: LocalProductCatalog(url: LocalProductCatalog.standardURL(environment: environment)),
                preparer: ListingModelPreparer(transport: transport),
                generator: tripo,
                spending: LedgerGenerationSpending.live(environment: environment), photos: PhotoSampler(),
                extractor: StudioPieceExtractor(budget: .shared),
                datasets: LocalDatasetLookup(dataDirectory: DataDirectory.url(environment: environment)),
                photoContent: VisionPhotoChecker(), finisher: ListingModelFinisher(), retexturer: tripo,
                subjects: VisionSubjectIsolator(), instructor: StudioPhotoInstructor(budget: .shared), editor: tripo)
        }

        /// Ends every CLI of every scope and waits until none is left: SIGTERM, up to 2 s, then SIGKILL. The quit path
        /// calls it after waiting for the run's calls, which end their own CLIs first.
        public static let endChildProcesses: @Sendable () async -> Void = {
            await ProcessGroups.terminateEveryGroup(grace: .seconds(2))
        }
    }
#endif
