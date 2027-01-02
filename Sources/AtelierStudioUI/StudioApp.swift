#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI

    /// What the app gives the studio that its views cannot make themselves, each needing a model, from
    /// `AtelierStudioModels`: the piece extraction (decision 310), the designer and the critic, the ledger's tally
    /// (decision 371), and the end of every CLI they started (decision 376). Absent in tests and when no models are
    /// linked.
    public struct StudioServices: Sendable {
        public var pieceExtractor: (any PieceExtracting)?
        public var designer: (any DesignCalling)?
        public var critic: (any CritiqueCalling)?
        public var calls: (any CallLedgerReading)?
        /// Ends every CLI the services started and waits until none is left.
        public var endChildProcesses: @Sendable () async -> Void
        /// Kills every CLI the services started, without waiting: the last resort as the app exits.
        public var killChildProcesses: @Sendable () -> Void
        /// What builds a piece's models from photos: Object Capture, from `AtelierObjectCapture` (decision 424).
        public var captureProcessor: (any CaptureProcessing)?
        /// What Add from Product Page uses: the live page loader, network, catalog, preparer, Tripo and ledger, from
        /// `AtelierListing` (decision 448); `nil` hides the command.
        public var listing: ListingServices?
        /// Where Settings saves the services' keys: the Keychain, from `AtelierListing` (decision 447); `nil` keeps
        /// them in memory for the launch.
        public var secrets: (any SecretStore)?
        /// The app group's `listing-queue/`, where Send to Drawing Room writes the pages it captures (decision 502);
        /// `nil` collects from no inbox.
        public var listingInbox: URL?
        /// Makes the anchored viewer over the link, from `AtelierStudioModels` (decision 526); `nil` leaves the
        /// stand-in that refuses.
        public var makeAnchoredViewer: (@MainActor @Sendable () -> any AnchoredViewerSending)?
        /// A shared house's live parts (decisions 753 to 755): iCloud's downloads, the file coordinator every write into
        /// the house goes through, and the watcher of the house's folder. `nil` downloads nothing, coordinates nothing
        /// and watches nothing.
        public var cloudFiles: (any CloudFiles)?
        public var fileCoordinator: (any FileCoordinating)?
        public var makeHouseWatcher: (@Sendable (House) -> any HouseChangeWatching)?
        /// Drawing Room's own iCloud Drive folder, where Move House to Folder… opens (decision 810); `nil` leaves the
        /// panel where it always started.
        public var appCloudContainer: (any AppCloudContainer)?
        /// What reads a Nix reading's image in the finish sheet: Vision, from `AtelierListing` (decision 859); `nil`
        /// samples the image's swatch alone.
        public var scanText: (any ScanTextReading)?
        /// The Catalogs pane's network, secret store and git (decisions 950 and 955), from `AtelierListing`; `nil` lets
        /// the pane list and tighten plugins but run and install from a git address none.
        public var plugins: PluginServices?
        /// What judges a piece's style (decision 1063): `StyleJudge` over the launch's budget, from
        /// `AtelierStudioModels`; `nil` judges nothing.
        public var pieceStyleJudge: (any PieceStyleJudging)?
        /// What reads the Claude account the app's Claude calls bill to, for Settings' Accounts pane (decision 1181):
        /// `claude auth status --json`, from `AtelierStudioModels`; `nil` says no reader is linked.
        public var claudeAccount: (any ClaudeAccountReading)?
        /// What reads a request to the designer (decision 1212): the on-device model, then the owner's chosen one, over
        /// the launch's budget, from `AtelierStudioModels`; `nil` leaves the window without the conversation's pane.
        public var editParser: (any EditParsing)?
        /// What compares products' photos with the words of a change asked for in the headset (decision 2114): the model
        /// chosen for the conversation, from `AtelierStudioModels`; `nil` matches on text alone.
        public var lookMatcher: (any LookMatching)?
        /// What interviews the owner before a design (decision 2154), from `AtelierStudioModels`; `nil` offers no
        /// interview.
        public var interviewer: (any InterviewAsking)?
        /// Where the owner's choices are recorded (decision 1246): `TasteLog` over the data directory, from
        /// `AtelierStudioModels`; `nil` records nothing.
        public var taste: (any TasteRecording)?
        /// Whether the window records the layout shown as its room's active one (decision 1641): only in a launch that
        /// `StudioApp.recordsTaste(arguments:)` takes for the owner's own, since it writes the house.
        var recordsActiveLayout = false

        public init(
            pieceExtractor: (any PieceExtracting)? = nil, designer: (any DesignCalling)? = nil,
            critic: (any CritiqueCalling)? = nil, calls: (any CallLedgerReading)? = nil,
            endChildProcesses: @escaping @Sendable () async -> Void = {},
            killChildProcesses: @escaping @Sendable () -> Void = {},
            captureProcessor: (any CaptureProcessing)? = nil, listing: ListingServices? = nil,
            secrets: (any SecretStore)? = nil, listingInbox: URL? = nil,
            makeAnchoredViewer: (@MainActor @Sendable () -> any AnchoredViewerSending)? = nil,
            cloudFiles: (any CloudFiles)? = nil, fileCoordinator: (any FileCoordinating)? = nil,
            makeHouseWatcher: (@Sendable (House) -> any HouseChangeWatching)? = nil,
            appCloudContainer: (any AppCloudContainer)? = nil, scanText: (any ScanTextReading)? = nil,
            plugins: PluginServices? = nil, pieceStyleJudge: (any PieceStyleJudging)? = nil,
            claudeAccount: (any ClaudeAccountReading)? = nil, taste: (any TasteRecording)? = nil,
            editParser: (any EditParsing)? = nil, lookMatcher: (any LookMatching)? = nil,
            interviewer: (any InterviewAsking)? = nil
        ) {
            self.interviewer = interviewer
            self.taste = taste
            self.editParser = editParser
            self.lookMatcher = lookMatcher
            self.claudeAccount = claudeAccount
            self.pieceStyleJudge = pieceStyleJudge
            self.plugins = plugins
            self.scanText = scanText
            self.appCloudContainer = appCloudContainer
            self.cloudFiles = cloudFiles
            self.fileCoordinator = fileCoordinator
            self.makeHouseWatcher = makeHouseWatcher
            self.makeAnchoredViewer = makeAnchoredViewer
            self.secrets = secrets
            self.listingInbox = listingInbox
            self.captureProcessor = captureProcessor
            self.listing = listing
            self.pieceExtractor = pieceExtractor
            self.designer = designer
            self.critic = critic
            self.calls = calls
            self.endChildProcesses = endChildProcesses
            self.killChildProcesses = killChildProcesses
        }
    }

    /// The Drawing Room app's scene: one window over the house the command line names (`StudioLaunchOptions`), the
    /// owner's house by default.
    public struct StudioApp: App {
        /// The studio with `services`, which the window's model takes when it opens.
        public init(services: StudioServices) {
            self.init(services: services, arguments: CommandLine.arguments)
        }

        /// The studio for the process's `arguments`. A `--screenshot` launch is bounded from here, before any scene
        /// exists, so a launch that stalls before SwiftUI builds the window is bounded too (decision 380). The launch's
        /// defaults are registered in `defaults`, the standard ones but in tests (decisions 387 and 388).
        init(services: StudioServices, arguments: [String], defaults: UserDefaults = .standard) {
            if StudioLaunch.watchdog == nil {
                StudioLaunch.watchdog = ScreenshotWatchdog.start(forArguments: arguments)
            }
            StudioLaunch.services = StudioApp.servicesForLaunch(services, arguments: arguments)
            StudioApp.registerLaunchDefaults(in: defaults)
        }

        /// The services a launch keeps: under `--listing-script`, secrets in memory with a made-up key in place of the
        /// given store, set before any scene reads them, so a scripted launch never reaches the Keychain (decision 451).
        /// Neither a scripted nor a screenshot launch collects Send to Drawing Room's live inbox, so neither moves the
        /// owner's waiting products into a made-up data directory (decision 502). Only a launch the owner acts in alone
        /// keeps the taste log or records the layout shown in the house (`recordsTaste(arguments:)`).
        static func servicesForLaunch(_ services: StudioServices, arguments: [String]) -> StudioServices {
            var services = services
            if !recordsTaste(arguments: arguments) { services.taste = nil }
            services.recordsActiveLayout = recordsTaste(arguments: arguments)
            // A screenshot launch never reads the owner's Keychain either: Settings shows no key (the review's M11).
            let scripted = arguments.contains("--listing-script") || arguments.contains("--listing-rows")
            guard
                scripted || arguments.contains("--screenshot") || arguments.contains("--listing-inbox")
                    || arguments.contains("--catalogs-demo") || arguments.contains("--suggestion-script")
                    || arguments.contains("--conversation-script")
            else {
                return services
            }
            var replaced = services
            // Neither the network, the keychain nor git (decisions 954 and 955).
            replaced.plugins = PluginServices(
                transport: StandInTransport(), secrets: InMemoryPluginSecrets(), fetcher: StandInSourceFetcher())
            replaced.secrets = scripted ? InMemorySecretStore.withMadeUpKey() : InMemorySecretStore()
            // Never the owner's Claude account: a made-up one (decision 1181).
            replaced.claudeAccount = StandInClaudeAccountReader()
            replaced.listingInbox = nil
            // A made-up inbox in its place, named by `--listing-inbox` (decision 507).
            if let index = arguments.firstIndex(of: "--listing-inbox"), index + 1 < arguments.count {
                replaced.listingInbox = URL(fileURLWithPath: arguments[index + 1])
            }
            return replaced
        }

        /// The options of a launch that records the owner's choices: they say which house, room and layout to open and
        /// how the window looks, and do nothing in the owner's place.
        private nonisolated static let optionsThatRecordTaste: Set<String> = [
            "--house", "--room", "--layout", "--reference", "--hide-sidebar", "--appearance", "--increase-contrast",
            "--reduce-transparency",
        ]

        /// Whether a launch records in the taste log (decision 1246), and the layout shown as its room's active one
        /// (decision 1641): only on the owner's own house, with no option
        /// that takes a screenshot, opens made-up data or edits by itself. An option added later records nothing until
        /// it is listed.
        nonisolated static func recordsTaste(arguments: [String]) -> Bool {
            arguments.dropFirst().filter { $0.hasPrefix("--") }.allSatisfy(optionsThatRecordTaste.contains)
        }

        /// The name of AppKit's default that makes a launch neither read the saved window state nor write over it: the
        /// state stays where it is, and the launch's own goes to a temporary folder.
        static let ignoreStateKey = "ApplePersistenceIgnoreState"

        /// The name of AppKit's default that decides whether a command-line argument it does not pair with an option is
        /// a file for the app to open.
        static let unknownArgumentsKey = "NSTreatUnknownArgumentsAsOpen"

        /// Registers, before AppKit reads them as the app finishes launching, the two defaults that keep a launch from
        /// showing no window, the studio's only one. Registered, not set, so nothing is written to the app's
        /// preferences and the command line can still say otherwise.
        ///
        /// - `ApplePersistenceIgnoreState`, true: every launch ignores saved window state, as
        ///   `-ApplePersistenceIgnoreState YES` would (decision 387). A state saved with no window open left every
        ///   later launch with none, and nothing the window could restore is worth that: its frame is kept apart, under
        ///   "NSWindow Frame studio".
        /// - `NSTreatUnknownArgumentsAsOpen`, false: no argument is a file to open (decision 388). AppKit reads the
        ///   command line as `-key value` pairs, so after a flag that takes no value, such as `--hide-sidebar`,
        ///   `--screenshot` became the flag's value and the screenshot's path a file to open; a launch asked to open a
        ///   file does not open SwiftUI's window. The studio opens no documents, and `StudioLaunchOptions` reads its
        ///   arguments itself.
        static func registerLaunchDefaults(in defaults: UserDefaults = .standard) {
            defaults.register(defaults: [ignoreStateKey: true, unknownArgumentsKey: false])
        }

        public init() {
            self.init(services: StudioServices())
        }

        public var body: some Scene {
            Window("Drawing Room", id: StudioLaunch.windowID(isPlain: StudioLaunch.shared.isPlain)) {
                StudioRoot(launch: StudioLaunch.shared)
                    .defaultAppStorage(StudioLaunch.shared.settings)
            }
            .defaultSize(width: 1440, height: 900)
            .commands { StudioCommands(launch: StudioLaunch.shared) }
            Settings {
                TabView {
                    let instructionSetting = StudioLaunch.shared.photoInstructionSetting
                    let styleJudgeSetting = StudioLaunch.shared.pieceStyleJudgeSetting
                    GenerationSettingsView(
                        dataDirectory: DataDirectory.url(), spending: StudioLaunch.services.listing?.spending,
                        secrets: StudioLaunch.secrets,
                        boardLocation: HouseBoardLocation(defaults: StudioLaunch.shared.settings),
                        // Where no choice would be kept, none is offered.
                        styleJudgeModels: styleJudgeSetting.keepsChoice
                            ? StudioLaunch.services.pieceStyleJudge?.modelNames ?? [] : [],
                        styleJudgeSetting: styleJudgeSetting,
                        instructionModels: instructionSetting.keepsChoice
                            ? StudioLaunch.services.listing?.instructor?.modelNames ?? [] : [],
                        instructionSetting: instructionSetting,
                        // As for the photo instructions: a scripted launch offers and keeps no choice (decision 1218).
                        editParserModels: StudioLaunch.shared.keepsEditParserChoice
                            ? StudioLaunch.services.editParser?.choices ?? [] : [],
                        editParserSetting: StudioLaunch.shared.keepsEditParserChoice
                            ? EditParserSetting(defaults: .standard) : .none
                    )
                    .tabItem { Label("Generation", systemImage: "wand.and.stars") }
                    CatalogsView(model: StudioLaunch.shared.model?.catalogs() ?? StudioLaunch.catalogs())
                        .tabItem { Label("Catalogs", systemImage: "books.vertical") }
                    AccountSettingsView(reader: StudioLaunch.services.claudeAccount)
                        .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
                    TasteSettingsView(model: StudioLaunch.taste(), options: StudioLaunch.shared.options)
                        .tabItem { Label("Taste", systemImage: "star") }
                }
            }
        }
    }

    /// What the app opened at launch: its options and the model over the house, or why it could not open one. One per
    /// process, so the scene can be rebuilt without opening the house again.
    @MainActor @Observable
    final class StudioLaunch {
        static let shared = StudioLaunch(arguments: CommandLine.arguments)
        /// What `StudioApp.init(services:)` was given, set before `shared` is first read.
        static var services = StudioServices()
        /// The Catalogs pane's state: made once, on first use, over the directory the launch reads (`--catalogs-demo`'s
        /// temporary one, else the owner's data directory) and the app's plugin services (decision 958).
        private static var catalogsModel: CatalogsModel?
        private static var catalogsDirectory: URL?
        static func catalogs() -> CatalogsModel {
            if let catalogsModel { return catalogsModel }
            let made = CatalogsModel(
                dataDirectory: catalogsDirectory ?? DataDirectory.url(), services: services.plugins)
            catalogsModel = made
            return made
        }

        static func setCatalogsDirectory(_ url: URL) { catalogsDirectory = url }

        /// The Taste tab's state (decision 1250): made once, on first use, over the store the window records in. A launch
        /// that keeps no taste log has no store, so its tab does not read the owner's data.
        /// Under `--taste-script` the store is the script's (decision 1251).
        private static var tasteModel: TasteModel?
        static func taste() -> TasteModel {
            if let tasteModel { return tasteModel }
            let environment = playbookEnvironment
            let made = TasteModel(
                store: services.taste, loadPlaybook: { StudioPlaybook.load(environment: environment) },
                onChange: { Task { await shared.model?.reloadPlaybook() } },
                settleWrites: { await shared.model?.waitForTasteWrites() },
                inTasteTurn: { work in
                    if let model = shared.model { await model.inTasteTurn(work) } else { await work() }
                },
                onHistoryDeleted: { shared.model?.readRatings() })
            tasteModel = made
            return made
        }

        /// The environment the playbook is read under: the process's, whose data directory holds the owner's override,
        /// profile and accepted targets, or under `--taste-script` one whose data directory is the script's folder.
        private static var playbookEnvironment = ProcessInfo.processInfo.environment

        /// Installs `--taste-script`'s made-up log in a fresh temporary folder and makes it the launch's store, which
        /// `servicesForLaunch` left without one. No launch by hand can so write into the owner's log, whatever its data
        /// directory (decision 1251).
        private static func installTasteScript(_ url: URL, house: House) throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: "atelier-taste-\(UUID().uuidString)")
            playbookEnvironment["ATELIER_DATA_DIR"] = folder.path
            let store = TasteLog(directory: folder.appending(path: "taste"))
            services.taste = store
            try TasteScript.load(url).install(into: store, house: house)
        }

        /// The services' secret store, made once: the given one, else one in memory for the launch.
        static let secrets: any SecretStore = services.secrets ?? InMemorySecretStore()
        /// The bound on a `--screenshot` launch (decision 378), started by `StudioApp.init(services:)` (decision 380).
        static var watchdog: ScreenshotWatchdog?
        /// The scripted listing services of a `--listing-script` launch.
        static var scriptedListing: ScriptedListingServices?
        /// The rows of a `--listing-rows` launch, each over its own scripted services (decision 616).
        static var scriptedRows: [(services: ScriptedListingServices, url: URL, stop: String)] = []

        let options: StudioLaunchOptions
        /// Whether the command line parsed; `options` are the plain launch's when it did not.
        private let isParsed: Bool
        /// Where the launch keeps the window's small settings, such as the piece sheet's unit and model (decision 1780):
        /// the app's defaults on a plain launch, `scriptedSettings()` on any other.
        let settings: UserDefaults
        private(set) var model: StudioModel?
        private(set) var failure: String?
        /// The edit `--move` asked for, until it has committed.
        private var pendingEdit: Task<Void, Never>?

        init(arguments: [String]) {
            do {
                options = try StudioLaunchOptions.parse(arguments)
                isParsed = true
            } catch {
                options = StudioLaunchOptions()
                isParsed = false
                settings = StudioLaunch.scriptedSettings()
                failure = error.description
                return
            }
            settings = StudioLaunch.settings(for: options)
            if options.screenshot != nil {
                StudioLaunch.watchdog?.reached("opening the house, before the window opened")
            }
            let location = HouseLocation(defaults: .standard)
            // The folder chosen before File > Open Recent House existed becomes its first entry (decision 812).
            if options.readsHouseLocation { RecentHouses(defaults: .standard).migrate() }
            let source = options.houseSource(location: location)
            houseLocation = location
            switch source {
            case .chosen(let url):
                // A house in a chosen folder may be in iCloud: downloaded first, the window saying so (decision 755).
                isDownloading = true
                Task { await self.openChosen(url) }
                return
            case .unavailable:
                // Never the house on this Mac in its place, which may be the stale one a move left behind.
                unavailableHouse = StudioLaunch.chosenFolderMissing
                return
            default: break
            }
            do {
                let model = try StudioLaunch.open(options, source: source, settings: settings)
                if let room = model.openRoom?.room.room { try options.checkFeatures(in: room) }
                start(model, location: location)
            } catch let error as StudioLaunchOptions.ParseError {
                failure = error.description
            } catch {
                failure = StudioModel.Notice("The house could not be opened: ", unread: error).message
            }
        }

        /// Whether this is the owner's plain launch, which alone reads and writes what the owner chose.
        var isPlain: Bool { isParsed && options.readsHouseLocation }

        /// The suite of every launch but a plain one.
        static let scriptedSuite = "atelier-scripted-launch"

        /// The app's defaults on a plain launch; on one that names a house or takes a screenshot, defaults of its own, so
        /// it neither shows nor changes what the owner chose (decision 1780).
        static func settings(for options: StudioLaunchOptions, owner: UserDefaults = .standard) -> UserDefaults {
            options.readsHouseLocation ? owner : scriptedSettings()
        }

        /// A suite apart from the app's defaults, emptied as the launch starts, so every such launch starts alike. The
        /// frame its window left goes too: AppKit keeps it in the app's own defaults, under the window's ID.
        static func scriptedSettings() -> UserDefaults {
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(windowID(isPlain: false))")
            // Fails only for the app's own identifier or the global domain, which the suite is neither of.
            let suite = UserDefaults(suiteName: scriptedSuite)!
            suite.removePersistentDomain(forName: scriptedSuite)
            return suite
        }

        /// The window's ID, under which the system keeps its frame and its panes' widths in the app's defaults: another
        /// for a launch that is not plain, so a screenshot's size is neither the owner's nor left to them.
        static func windowID(isPlain: Bool) -> String { isPlain ? "studio" : "studio-scripted" }

        /// Where a launch keeps the model that judges pieces' styles: the owner's choice on a plain launch only
        /// (decisions 1069 and 1780).
        static func pieceStyleJudgeSetting(for options: StudioLaunchOptions) -> PieceStyleJudgeSetting {
            options.readsHouseLocation ? PieceStyleJudgeSetting(defaults: .standard) : .none
        }

        /// This launch's setting, which the Settings window shows and writes: the model's, else what the launch would
        /// give it; none for a command line that does not parse.
        var pieceStyleJudgeSetting: PieceStyleJudgeSetting {
            model?.pieceStyleJudgeSetting ?? (isParsed ? Self.pieceStyleJudgeSetting(for: options) : .none)
        }

        /// Where a launch keeps the Vision Pro last picked: the data directory on a plain launch, else a folder of its
        /// own (decision 1780).
        static func rememberedVisionPro(for options: StudioLaunchOptions) -> RememberedVisionPro {
            guard !options.readsHouseLocation else {
                return RememberedVisionPro(url: RememberedVisionPro.standardURL())
            }
            return RememberedVisionPro(
                url: FileManager.default.temporaryDirectory
                    .appending(path: "atelier-scripted-\(UUID().uuidString)/endpoint.json"))
        }

        /// Where a launch keeps the model that reads photo instructions: the owner's choice on a plain launch only, so
        /// no launch from the command line reads or writes it (decisions 1335 and 1336).
        static func photoInstructionSetting(for options: StudioLaunchOptions) -> PhotoInstructionSetting {
            options.readsHouseLocation ? PhotoInstructionSetting(defaults: .standard) : .none
        }

        /// This launch's setting, which the Settings window shows and writes: the model's, a listing script's in-memory
        /// one included, and before a house is open what the launch would give it; none for a command line that does
        /// not parse.
        var photoInstructionSetting: PhotoInstructionSetting {
            model?.photoInstructionSetting ?? (isParsed ? Self.photoInstructionSetting(for: options) : .none)
        }

        /// Whether the Settings window shows and writes the owner's model for the designer conversation: on a plain
        /// launch only, as the model reads it, and never for a command line that does not parse (decision 1218).
        var keepsEditParserChoice: Bool { isPlain }

        /// Whether the house in the chosen folder is being downloaded from iCloud before the window opens over it.
        private(set) var isDownloading = false
        /// Why the house folder chosen on this Mac cannot be opened, shown in place of the window with Try Again,
        /// Choose Folder… and Use the House Kept Only on This Mac; `nil` otherwise (decision 755).
        private(set) var unavailableHouse: String?
        /// This Mac's house-folder setting, read at launch.
        private var houseLocation = HouseLocation(defaults: .standard)

        static let chosenFolderMissing =
            "The house folder chosen on this Mac can't be found. If it is in iCloud Drive, check that iCloud Drive is "
            + "on and the folder is still shared with you."

        /// Opens the house in the folder chosen on this Mac once iCloud has downloaded it (decisions 753 and 755).
        /// When it cannot be opened, says why in place of the window, never opening another house in its place.
        private func openChosen(_ url: URL) async {
            unavailableHouse = nil
            isDownloading = true
            defer { isDownloading = false }
            do {
                let services = StudioLaunch.services
                let house = try await House.open(
                    at: url, cloud: services.cloudFiles ?? StandInCloudFiles(),
                    coordinator: services.fileCoordinator ?? UncoordinatedFiles())
                start(try StudioLaunch.open(options, house: house, settings: settings), location: houseLocation)
            } catch {
                unavailableHouse =
                    StudioModel.Notice("The house in \(url.path) couldn't be opened: ", unread: error).message
            }
        }

        /// Try Again: the chosen folder, read again.
        func retryChosenHouse() async {
            guard let url = houseLocation.chosenURL else {
                unavailableHouse = StudioLaunch.chosenFolderMissing
                return
            }
            await openChosen(url)
        }

        /// Choose Folder…: another house folder, remembered and opened.
        func chooseHouseFolder(_ url: URL) async {
            do {
                try houseLocation.choose(url)
            } catch {
                unavailableHouse = "This Mac couldn't remember \(url.path): \(error.localizedDescription)"
                return
            }
            await openChosen(url)
        }

        /// Use the House Kept Only on This Mac: forgets the chosen folder and opens `House.standardURL()`.
        func useThisMacsHouse() {
            houseLocation.clear()
            unavailableHouse = nil
            do {
                start(
                    try StudioLaunch.open(options, source: .standard(House.standardURL()), settings: settings),
                    location: houseLocation)
            } catch {
                failure = "The house could not be opened: \(error)"
            }
        }

        /// Opens the window over `house` in place of the one it shows, after Move House to Folder… or Open House
        /// Folder… (decision 755): the old window's model stops watching its folder and is let go.
        private func switchHouse(to house: House, location: HouseLocation) {
            model?.tearDownForSwitch()
            let opening = model?.nextWindowNotice
            do {
                var plain = options
                plain.room = nil
                plain.layout = nil
                plain.reference = nil
                start(try StudioLaunch.open(plain, house: house, settings: settings), location: location)
                if let opening { model?.notice = opening }
            } catch {
                model?.notice = .init("The house could not be opened: ", unread: error)
            }
        }

        /// Takes `model` as the window's and does what the command line asked of it at launch. A plain launch's
        /// window watches its house's folder for another Mac's changes and may move or switch the house (decisions
        /// 754 and 755); a launch that names a house or takes a screenshot does neither.
        private func start(_ model: StudioModel, location: HouseLocation) {
            model.continueTaste(from: self.model)
            self.model = model
            if options.readsHouseLocation {
                let services = StudioLaunch.services
                model.houseLocation = location
                model.houseBoardLocation = HouseBoardLocation(defaults: .standard)
                if let cloud = services.cloudFiles { model.houseCloud = cloud }
                if let container = services.appCloudContainer { model.appCloudContainer = container }
                model.switchHouse = { [weak self] house in self?.switchHouse(to: house, location: location) }
                if let make = services.makeHouseWatcher { model.watchHouse(with: make(model.house)) }
                // File > Open Recent House (decision 812): the house opened goes first, and a folder found or lost
                // while the app was in the background shows as it is.
                model.thisMacsHouseURL = House.standardURL()
                model.recentHouses = RecentHouses(defaults: .standard)
                model.rememberRecentHouse()
                model.refreshRecentHouses()
                model.launchObservers.append(
                    NotificationCenter.default.addObserver(
                        forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
                    ) { [weak model] _ in
                        MainActor.assumeIsolated { model?.refreshRecentHouses() }
                    })
            }
            if let itemID = options.selectItem { model.selectedItemID = itemID }
            model.inspectorShowsSelection = options.showSelected
            if let itemIDs = options.selectItems { model.selection = ItemSelection(itemIDs) }
            model.showsIgnoredFindings = options.showIgnored
            // Ignored before `--move`, so a move can bring one back (decision 1415).
            if !options.ignoreFindings.isEmpty {
                pendingEdit = Task { await model.ignoreAtLaunch(options.ignoreFindings, at: options.now ?? Date()) }
            }
            if let move = options.move {
                model.selectedItemID = move.itemID
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.apply(.move(itemID: move.itemID, position: move.position))
                }
            }
            if !options.stands.isEmpty {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    for stand in options.stands { await model.stand(stand.itemID, on: stand.supportID) }
                }
            }
            if let seat = options.addCushion {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.addCushion(on: seat)
                }
            }
            if options.showIgnored {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    // Once the inspector has drawn the group the edits above leave.
                    try? await Task.sleep(for: .milliseconds(500))
                    model.inspectorScrollTarget = .ignored
                }
            }
            if let rule = options.ignorePopover {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    // Once the inspector has its line on screen, which the popover is anchored to.
                    try? await Task.sleep(for: .milliseconds(500))
                    model.inspectorScrollTarget = .findings
                    try? await Task.sleep(for: .milliseconds(500))
                    model.requestIgnoreAtLaunch(ofRule: rule)
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            if options.newLayout || options.renameLayout {
                // Its names are the room's layouts', which are listed once evaluated.
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    if options.newLayout { model.openNewLayout() } else { model.openRenameLayout() }
                }
            }
            if let text = options.aboutRoom {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    model.openRoomAbout(draft: text)
                }
            }
            if let shot = options.deleteLayout {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    await StudioLaunch.deleteLayout(shot, model: model)
                }
            }
            if let rectangle = options.selectRectangle {
                model.gestureMoved(rectangle.a, from: rectangle.a, to: rectangle.b)
            }
            if let drag = options.drag, let item = model.session?.layout.item(drag.itemID) {
                model.beginDrag(itemID: drag.itemID, at: item.position)
                model.drag(to: drag.position, standing: options.holdsOption)
                // Until a live check's scene is drawn, or two seconds pass.
                pendingEdit = Task {
                    for _ in 0..<200 where model.dragScene == nil {
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
            // The made-up readings' pieces on their items, one `setPiece` edit each (decision 1068).
            if let url = options.pieceStyles, let script = try? PieceStyleScript.load(url) {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    for (itemID, pieceID) in script.placements.sorted(by: { $0.key < $1.key }) {
                        guard let piece = model.pieces.first(where: { $0.id == pieceID }),
                            model.session?.layout.item(itemID) != nil
                        else { continue }
                        _ = await model.apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece)))
                    }
                    if let room = model.selectedRoom { model.refreshPlacements(ofRoom: room) }
                    await model.waitForPlacements()
                }
            }
            if let choice = options.setPiece {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.selectedItemID = choice.itemID
                    await model.usePiece(choice.pieceID)
                    await model.waitForPlacements()
                }
            }
            if let text = options.pieceSearch { model.pieceSearch = text }
            if let pieceID = options.pieceModel {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.attachMadeUpTexturedModel(to: pieceID)
                }
            }
            // Judge Styles of All Pieces…'s question or its run over a stand-in judge (decision 1396).
            if let shot = options.judgeAllStyles {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.stageJudgeAllStyles(shot)
                }
            }
            if let itemID = options.suggest {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.selectedItemID = itemID
                    model.openSuggestions()
                    await model.waitForSuggestions()
                    if options.suggestPhoto { model.openFirstSuggestedPhoto() }
                    if let count = options.notInterested { await model.markSuggestionsNotInterested(count) }
                    // Over the listing script's made-up page; the read is not waited for, since a hanging page never
                    // ends (decision 986).
                    if let item = options.suggestReadSize, let sheet = model.suggestionSheet,
                        let product = sheet.sizeUnknown.first(where: {
                            $0.product.sources.contains { $0.itemID == item }
                        })
                    {
                        model.setSizeUnknownShown(true)
                        model.readSuggestionSize(product.product.id)
                    }
                    // Reading sizes on its own over the script's made-up robots.txt and a page that never loads: the
                    // shot waits for the first read to start, never for it to end (decision 1132).
                    if options.suggestAutoRead {
                        model.setSizeUnknownShown(true)
                        model.setAutoReadsSizes(true)
                        await model.waitForAutoSizeReadToStart()
                    }
                }
            }
            if let saved = options.suggestSaved {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    guard let room = model.selectedRoom, let variant = model.activeVariant,
                        let piece = model.pieces.first(where: { $0.id == saved.pieceID })
                    else { return }
                    // With the thumbnail Suggest… would ask for the made-up index's first photo (decision 1032).
                    model.suggestionPieceSaved(
                        piece, target: SuggestionTarget(roomSlug: room, variant: variant, itemID: saved.itemID),
                        thumbnail: model.firstSuggestionThumbnail())
                }
            }
            // Products over the script's index (decision 1235), after `--set-piece` and the other edits.
            if options.products.opens {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    await model.openProducts(for: options.products)
                    if let count = options.notInterested { await model.markProductsNotInterested(count) }
                }
            }
            if let itemID = options.piecePicker {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.selectedItemID = itemID
                    model.openPiecePicker()
                    await model.waitForPiecePicker()
                }
            }
            if let add = options.add {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.beginAdding(add.kind)
                    await model.placePending(at: add.position)
                }
            }
            if let drop = options.dropPiece {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.dropPiece(drop.pieceID, at: drop.position, standing: options.holdsOption)
                    await model.waitForPlacements()
                }
            }
            if let hover = options.hoverPiece {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.beginPieceDrag(hover.pieceID)
                    model.pieceHovered(at: hover.position, standing: options.holdsOption)
                }
            }
            if let pieceID = options.addToRoom {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.addPieceToRoom(pieceID)
                    await model.waitForPlacements()
                }
            }
            if let pieceID = options.deletePiece {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForPlacements()
                    model.requestPieceDeletion(pieceID)
                }
            }
            if let slug = options.deleteRoom {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.requestRoomDeletion(slug)
                }
            }
            if let roomType = options.roomType {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.setRoomType(roomType)
                }
            }
            if options.finishes != nil || options.finishSheet != nil || options.wallImage != nil
                || options.rugImage != nil || !options.tiledFinishes.isEmpty || !options.builtInFinishes.isEmpty
            {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    if let url = options.finishes {
                        do {
                            try await model.applyFinishScript(StudioLaunchOptions.FinishScript.read(from: url))
                        } catch {
                            model.notice = .init(message: "The finishes could not be read: \(error)")
                        }
                    }
                    // The made-up images, after the finishes and before the sheets that show them (decision 829).
                    if options.wallImage != nil || options.rugImage != nil {
                        await model.applyLaunchImages(wall: options.wallImage, rug: options.rugImage)
                        if let id = options.editPiece, model.pieceSheet == nil { model.openPiece(id) }
                    }
                    // Made-up tiles, stored as the finish sheet stores them (decision 1192).
                    if !options.tiledFinishes.isEmpty { await model.applyLaunchTiles(options.tiledFinishes) }
                    await model.applyLaunchBuiltInFinishes(options.builtInFinishes)
                    if let sheet = options.finishSheet, let featureID = sheet.featureID {
                        model.openLaunchBuiltInSheet(featureID: featureID, reach: sheet.reach)
                    } else if let sheet = options.finishSheet {
                        var pageAddress: String?
                        if let url = options.paintPage {
                            do {
                                let page = try ProductPage.decoded(from: Data(contentsOf: url))
                                model.paintPageLoader = SnapshotPageLoader(page: page)
                                pageAddress = page.finalURL
                            } catch {
                                model.notice = .init(message: "The paint page could not be read: \(error)")
                            }
                        }
                        // A made-up Nix reading through the stand-in reader, so no launch runs Vision on a real
                        // image (decision 859).
                        var nixImage: SurfaceImageSource?
                        if let url = options.nixReading {
                            do {
                                let text = try String(contentsOf: url, encoding: .utf8)
                                model.scanTextReader = StandInScanTextReader(
                                    lines: text.components(separatedBy: .newlines))
                                nixImage = .data(Data(), name: url.lastPathComponent)
                            } catch {
                                model.notice = .init(message: "The Nix reading could not be read: \(error)")
                            }
                        }
                        // A made-up surface page through the stand-in loader, its swatches from the stand-in
                        // transport, so no launch reaches an address (decision 1192).
                        var surfacePageAddress: String?
                        var surfaceProduct: SurfacePageReading.Product?
                        if let url = options.surfacePage {
                            do {
                                let page = try ProductPage.decoded(from: Data(contentsOf: url))
                                model.paintPageLoader = SnapshotPageLoader(page: page)
                                model.swatchTransport = StudioLaunch.scriptedSwatchTransport(for: options)
                                surfacePageAddress = page.finalURL
                                surfaceProduct = SurfacePageReader.read(page, kind: nil).product
                            } catch {
                                model.notice = .init(message: "The surface page could not be read: \(error)")
                            }
                        }
                        model.openFinishSheet(sheet.target, sheet.surface)
                        model.finishSheet?.selectedWallID = sheet.wallID
                        model.finishSheet?.pageAddress = pageAddress
                        model.finishSheet?.nixImage = nixImage
                        if let surfacePageAddress, model.finishSheet != nil {
                            model.finishSheet?.surfacePageAddress = surfacePageAddress
                            model.finishSheet?.sentPageProduct = surfaceProduct
                            model.launchTileRead = LaunchTileRead(opensCorrection: options.tileCorrection)
                            await model.waitForLaunchTileRead()
                        }
                    }
                }
            }
            if let index = options.useSentPage {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await StudioLaunch.useSentPage(index, options: options, model: model)
                }
            }
            if options.coverings != nil || options.coveringSheet != nil {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    if let url = options.coverings {
                        do {
                            try await model.applyCoveringScript(
                                StudioLaunchOptions.CoveringScript.read(from: url))
                        } catch {
                            model.notice = .init(message: "The coverings could not be read: \(error)")
                        }
                    }
                    if let sheet = options.coveringSheet {
                        model.openCoveringSheet(sheet.target, openingID: sheet.openingID)
                        if let words = options.browseCoverings {
                            await model.waitForCoveringCatalogs()
                            model.browseCoverings(isDrapery: false, search: words)
                        }
                    }
                }
            }
            if let save = options.saveSheet {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.launchSheetSave(save)
                }
            }
            if let sheet = options.closetSheet {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    model.openClosetSheet(for: sheet)
                }
            }
            if let sheet = options.builtInSheet {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    model.openBuiltInSheet(for: sheet)
                    // So the picture holds what the sheet says of the layouts.
                    if let state = model.builtInSheet {
                        await model.checkBuiltIns(state.draft?.answer(in: state.room))
                    }
                }
            }
            if options.styleGallery {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.openStyleGallery()
                    await model.waitForGallery()
                }
            }
            if options.improve {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.proposeImprovement()
                }
            }
            if let path = options.importPath {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.importFile(at: path)
                    if let index = options.selectFound {
                        model.selectFoundRoom(index)
                        if options.addSheet { model.openAddRoomForm(index) }
                    }
                    if options.selectFurniture || options.addFurniture { model.selectImportFurniture() }
                    if options.addFurniture { await model.addImportFurniture() }
                    await StudioLaunch.addFound(options, model: model)
                    if let choice = options.attachFound {
                        if model.importReview == nil, let id = model.imports.first?.id { model.openImport(id) }
                        await model.requestAttach(choice.index, toRoom: choice.name)
                    }
                    if let after = options.updateFrom {
                        await StudioLaunch.reviewUpdate(from: after, options, model: model)
                    }
                    if let slug = options.findBuiltIns {
                        await model.waitForBuiltInsProblems()
                        model.findBuiltIns(inRoom: slug)
                        await model.waitForRoomUpdate()
                        await StudioLaunch.checkFeatures(options, model: model)
                    }
                    StudioLaunch.answerRow(options, model: model)
                }
            }
            if let slug = options.attachRoom {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    if model.mode == .importing { model.endImport() }
                    await model.requestClosetAttach(slug)
                }
            }
            if let slug = options.annotate {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.annotateRoom(slug)
                    StudioLaunch.answerRow(options, model: model)
                }
            }
            if options.designerSheet || options.design {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await StudioLaunch.launchDesigner(options, model: model)
                }
            }
            if let variants = options.critique {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await StudioLaunch.launchCritique(options, variants: variants, model: model)
                }
            }
            // Wall art's made-up photo or picture, after `--add` (decision 1200).
            if options.artPhoto != nil || options.artImage != nil {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    await model.applyLaunchArt(photo: options.artPhoto, image: options.artImage)
                }
            }
            if options.showsRoom3D && !options.sendToVisionPro {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    model.showRoom3D()
                    await model.waitForRoom3D()
                }
            }
            if options.sendToVisionPro {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    // The send starts from the 3D view, where its button is (decision 834).
                    model.showRoom3D()
                    await model.waitForRoom3D()
                    await model.sendToVisionPro()
                    await model.waitForAnchoredSends()
                    if options.dismissSend { model.dismissSend() }
                    if !options.saidChanges.isEmpty {
                        // The changes show beside the plan, or in 3D with `--show-3d`.
                        if !options.showsRoom3D { model.hideRoom3D() }
                        await model.sayAtLaunch(options.saidChanges)
                    }
                }
            }
            if let path = options.importCapture {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    model.importCapture(from: path)
                    if options.captureProcessor == .processing {
                        await model.waitForCaptureProgress()
                        return
                    }
                    await model.waitForCapture()
                    if let turn = options.captureTurn {
                        model.turnCapture(by: turn)
                        await model.waitForCapture()
                    }
                    if options.captureContinue { await model.finishCapture() }
                }
            }
            if let url = options.listingURL {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await StudioLaunch.runListing(url, options: options, model: model)
                }
            }
            if let stop = options.photoPiece {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await StudioLaunch.runPhotoPiece(stop, model: model)
                }
            }
            if options.listingRows != nil {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await StudioLaunch.runListingRows(model: model)
                }
            }
            if let index = options.openWaiting {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await StudioLaunch.runListing(nil, options: options, model: model, waiting: index)
                }
            }
            // The designer conversation over the made-up script, after every edit above (decision 1218).
            if options.lock != nil || !options.asks.isEmpty {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.waitForVariants()
                    if let id = options.lock { await model.apply(.lock(itemID: id)) }
                    await model.askAtLaunch(options.asks, keeping: options.keepProposal)
                }
            }
            // The history of every edit above (decision 1528).
            if options.showHistory {
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    if options.undoLast { await model.undo() }
                    model.showsHistory = true
                    await model.waitForHistory()
                    // Once the inspector has drawn the steps.
                    try? await Task.sleep(for: .milliseconds(500))
                    model.inspectorScrollTarget = .history
                }
            }
            if options.compareAll {
                let rule = options.rule.map(RuleID.init(rawValue:))
                let previous = pendingEdit
                pendingEdit = Task {
                    await previous?.value
                    await model.enterCompareAll()
                    if let rule { model.selectedRule = rule }
                }
            }
        }

        /// The waiting list's queue for a launch: the live inbox's, moved into the data directory's `catalog/queue/`,
        /// for a launch that is neither a screenshot nor scripted; none otherwise, so no shot or scripted launch shows
        /// or moves the owner's waiting products (decision 502).
        static func waitingQueue(for options: StudioLaunchOptions, inbox: URL?) -> ListingQueue? {
            // A made-up inbox moves into a work folder, never the data directory's queue (decision 507).
            if let made = options.listingInbox {
                let folder = FileManager.default.temporaryDirectory.appending(
                    path: StudioModel.listingFolderPrefix + "waiting-" + UUID().uuidString)
                return ListingQueue(
                    inbox: made, queue: ListingQueue.queueURL(catalog: folder.appending(path: "catalog")))
            }
            guard options.screenshot == nil, options.listingScript == nil, options.listingRows == nil,
                options.conversationScript == nil
            else {
                return nil
            }
            return ListingQueue(inbox: inbox, queue: ListingQueue.queueURL(catalog: LocalProductCatalog.standardURL()))
        }

        /// A new temporary folder for a scripted launch's suggestion index and plugins, so it neither reads nor writes
        /// the owner's (decisions 873, 954 and 1218); `nil` for every other launch.
        static func temporaryDataFolder(for options: StudioLaunchOptions) -> URL? {
            guard options.suggestionScript != nil || options.catalogsDemo || options.conversationScript != nil else {
                return nil
            }
            return FileManager.default.temporaryDirectory.appending(
                path: "atelier-suggestions-" + UUID().uuidString, directoryHint: .isDirectory)
        }

        /// The made-up swatches a launch that reads a surface page downloads in place of the network
        /// (`--surface-page`, `--use-sent-page`; decision 1192); `nil` for every other launch.
        static func scriptedSwatchTransport(for options: StudioLaunchOptions) -> (any HTTPTransport)? {
            guard options.surfacePage != nil || options.useSentPage != nil else { return nil }
            return SampleSurfaceImages.swatchTransport()
        }

        /// `--use-sent-page`: the made-up inbox's waiting page `index` used as a floor or wall image, as its row's Use
        /// as Floor or Wall Image… does, its swatches the made-up ones (decision 1192).
        @MainActor private static func useSentPage(_ index: Int, options: StudioLaunchOptions, model: StudioModel) async
        {
            await model.waitForVariants()
            await model.waitForWaitingListings()
            guard model.waitingListings.indices.contains(index) else {
                model.notice = .init(message: "There is no waiting page \(index) to use.")
                return
            }
            model.swatchTransport = scriptedSwatchTransport(for: options)
            model.launchTileRead = LaunchTileRead(opensCorrection: false)
            await model.useSentPageAsSurface(model.waitingListings[index].id)
            await model.waitForLaunchTileRead()
        }

        /// `--listing-url` taken to `--listing-stop` over the script's services (decision 451).
        /// With `waiting`, `--open-waiting`'s waiting product opened in place of an address (decision 507).
        @MainActor private static func runListing(
            _ url: URL?, options: StudioLaunchOptions, model: StudioModel, waiting: Int? = nil
        ) async {
            let stop = options.listingStop ?? .review
            var row: UUID?
            if let index = waiting {
                await model.waitForWaitingListings()
                guard model.waitingListings.indices.contains(index) else {
                    model.notice = .init(message: "There is no waiting product \(index) to open.")
                    return
                }
                row = model.openWaitingListing(model.waitingListings[index].id)
            }
            if let url, let scripted = StudioLaunch.scriptedListing {
                let folder = FileManager.default.temporaryDirectory.appending(
                    path: StudioModel.listingFolderPrefix + "prime-" + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: folder) }
                do {
                    try await scripted.primeCatalog(url: url, workFolder: folder)
                } catch {
                    model.notice = .init(message: "The script's catalog could not be primed: \(error)")
                }
            }
            if let url { row = model.startListing(url: url) }
            guard let id = row else { return }
            // The row's sheet over the list, at the step (decision 610). The script's page that never loads
            // (`"pageFailure": "hangs"`) holds the row on "Reading the page…".
            if stop == .reading {
                model.openListingRow(id)
                return
            }
            await model.waitForListing(id)
            if let photo = options.listingPhoto {
                model.openListingRow(id)
                model.selectListingPhoto(photo)
                model.closeListingSheet()
            }
            if options.listingOwnPhoto { await addOwnListingPhoto(row: id, model: model) }
            switch stop {
            case .prepared:
                model.openListingRow(id)
                guard model.showsListingInstructions else {
                    model.notice = .init(message: "The listing script names no parts, so no photo was prepared.")
                    return
                }
                await fillListingBox(row: id, words: options.listingInstruction, model: model)
                guard case .prepare = model.listingOfferButton else {
                    model.notice = .init(message: "The box holds no instructions, so no photo was prepared.")
                    return
                }
                await prepareListingPhoto(model)
            case .edited, .editKept, .editWaiting:
                model.openListingRow(id)
                await fillListingBox(row: id, words: options.listingInstruction, model: model)
                guard model.canEditListingPhoto else {
                    model.notice = .init(message: "The listing script offers no edit of the photo, so none was made.")
                    return
                }
                // The line's one place is taken by an import that is not there, so the edit waits and none is made.
                if stop == .editWaiting { _ = model.photoEditLine.request(UUID()) }
                model.editListingPhoto()
                guard stop != .editWaiting else { break }
                await waitForPreparedListingPhoto(model)
                if stop == .editKept { model.setListingInstruction("Remove the plant.") }
            case .generating:
                model.openListingRow(id)
                await fillListingBox(row: id, words: nil, model: model)
                await prepareListingPhoto(model)
                model.confirmGeneration()
                for _ in 0..<200 {
                    if case .generating(let progress)? = model.listingRow(id)?.phase, progress.fraction > 0 { break }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                model.openListingRow(id)
            case .placing, .retextureOffer, .retextureCompare:
                // From an offer, the made-up generation runs first, as the owner's consent would start it.
                if case .offer? = model.listingRow(id)?.phase {
                    model.openListingRow(id)
                    await fillListingBox(row: id, words: nil, model: model)
                    await prepareListingPhoto(model)
                    model.confirmGeneration()
                    await model.waitForListing(id)
                }
                model.openListingRow(id)
                model.continueToPlacing()
                await model.waitForCapture()
                if let part = options.finishOff {
                    model.toggleFinish(part)
                    await model.waitForCapture()
                }
                guard stop != .placing else { break }
                model.retexturePlacingModel()
                await model.waitForRetexture()
                if stop == .retextureCompare {
                    // The retexture runs on the row in the background, and its comparison opens from the row.
                    model.confirmRetexture()
                    await model.waitForListing(id)
                    await model.waitForRetexture()
                    model.openListingRow(id)
                    await model.waitForCapture()
                }
            case .artCrop:
                // Wall art's Confirm Picture…: the piece sheet over the best photo, its crop proposed (decision 1200).
                model.openListingRow(id)
                model.continueToPlacing()
                await model.waitForPieceSheetArtPreview()
            case .offer:
                model.openListingRow(id)
                await fillListingBox(row: id, words: options.listingInstruction, model: model)
            case .reading, .review, .failed:
                model.openListingRow(id)
            }
        }

        /// The open offer's box filled as far as it fills on its own, then `words` typed over it when given (decision
        /// 1336). Does nothing where there is no box, as in every script without `subjects`.
        @MainActor private static func fillListingBox(row id: UUID, words: String?, model: StudioModel) async {
            guard model.showsListingInstructions else { return }
            await model.waitForListingPrompt(id)
            if let words { model.setListingInstruction(words) }
        }

        /// Prepare Photo pressed when the open offer's box holds words, and waited for until Generate can be pressed:
        /// the sheet has drawn the prepared image and the owner's pause has passed (decision 1335). A preparation that
        /// failed shows its reason in the sheet.
        @MainActor private static func prepareListingPhoto(_ model: StudioModel) async {
            guard case .prepare = model.listingOfferButton else { return }
            model.prepareListingPhoto()
            await waitForPreparedListingPhoto(model)
        }

        /// Waits until the prepared or edited image can be generated from, or its failure shows.
        @MainActor private static func waitForPreparedListingPhoto(_ model: StudioModel) async {
            for _ in 0..<1000 {
                if case .failed = model.listingPreparation { return }
                if case .generate = model.listingOfferButton { return }
                try? await Task.sleep(for: .milliseconds(10))
            }
            model.notice = .init(message: "The sheet did not draw the prepared photo within 10 seconds.")
        }

        /// `--listing-own-photo`: a made-up photo of the owner's, drawn at launch, added to the row's offer as Your
        /// Photo… adds one (decision 1280); the drawing is removed once the job has copied it.
        @MainActor private static func addOwnListingPhoto(row id: UUID, model: StudioModel) async {
            let folder = FileManager.default.temporaryDirectory.appending(
                path: StudioModel.listingFolderPrefix + "own-photo-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                let photo = try ListingScriptAssets.ownPhoto(into: folder)
                model.openListingRow(id)
                model.addOwnListingPhotos([photo])
                await model.waitForListing(id)
                model.closeListingSheet()
            } catch {
                model.notice = .init(message: "The made-up photo could not be drawn: \(error)")
            }
        }

        /// `--listing-rows`: every row started over its own scripted services and taken to its step, no sheet up
        /// (decision 616).
        @MainActor private static func runListingRows(model: StudioModel) async {
            for row in scriptedRows {
                do {
                    let folder = FileManager.default.temporaryDirectory.appending(
                        path: StudioModel.listingFolderPrefix + "prime-" + UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: folder) }
                    try await row.services.primeCatalog(url: row.url, workFolder: folder)
                } catch {
                    model.notice = .init(message: "The script's catalog could not be primed: \(error)")
                }
                guard let id = model.startListing(url: row.url, services: row.services.services) else { continue }
                if row.stop == "reading" { continue }
                await model.waitForListing(id)
                if row.stop == "generating" {
                    model.openListingRowID = id
                    model.confirmGeneration()
                    for _ in 0..<200 {
                        if case .generating(let progress)? = model.listingRow(id)?.phase, progress.fraction > 0 {
                            break
                        }
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
        }

        /// `--designer-sheet` and `--design`: the sheet opened and filled, and with `--design` the run it describes
        /// started and settled; with `--show-designed` the first layout it saved is then selected.
        @MainActor static func launchDesigner(_ options: StudioLaunchOptions, model: StudioModel) async {
            await model.waitForVariants()
            model.openDesigner()
            await model.refreshTally()
            fillDesigner(options, model: model)
            if let step = options.interview { await showInterview(step, model: model) }
            guard options.design else { return }
            await model.startDesign()
            await model.waitForRunToSettle()
            // Each saved card's line over `--suggestion-script`'s index (decision 1234).
            await model.waitForCardProducts()
            if options.showDesigned, let variant = model.designRun?.cards.compactMap(\.variant).first {
                model.selectVariant(variant)
            }
        }

        /// `--interview`: a made-up interview, answered up to the step named, with its photos on screen (decision 2157).
        @MainActor static func showInterview(_ step: StudioLaunchOptions.InterviewShot, model: StudioModel) async {
            model.interviewer = ScriptedInterviewer.madeUp(contrast: nil)
            model.openInterview()
            await model.waitForInterviewComparisons()
            guard let slug = model.designerSheet?.roomSlug, let state = model.interviews[slug] else { return }
            model.interviewer = ScriptedInterviewer.madeUp(contrast: state.arrangements.first?.contrast)
            await model.waitForInterview()
            while let question = model.interviews[slug]?.question, !step.shows(question) {
                let answer: InterviewAnswer =
                    question.form == .open
                    ? InterviewAnswer(words: "The two of us reading, or a few friends over to talk.")
                    : InterviewAnswer(chosen: [0])
                model.interviews[slug]?.draft = answer
                model.answerInterview()
                await model.waitForInterview()
            }
            if case .looks? = model.interviews[slug]?.question?.form { model.interviews[slug]?.draft.chosen = [0] }
            await model.interviewThumbnails.waitForLoads()
        }

        /// `--critique`: the sheet opened with `variants` checked, and the critique it describes run to its end, unless
        /// `--critique-sheet` leaves the sheet open.
        @MainActor static func launchCritique(
            _ options: StudioLaunchOptions, variants: [String], model: StudioModel
        ) async {
            await model.waitForVariants()
            model.openCritique()
            await model.refreshTally()
            if model.critiqueSheet != nil {
                for index in model.critiqueSheet!.candidates.indices {
                    let variant = model.critiqueSheet!.candidates[index].variant
                    model.critiqueSheet!.candidates[index].isChecked = variants.contains(variant)
                }
                if model.critiqueSheet!.brief.isEmpty {
                    model.critiqueSheet!.brief = "A reading corner by the window, and movies at night."
                }
                if let consider = options.considerAppearance { model.critiqueSheet!.considerAppearance = consider }
            }
            guard !options.critiqueSheet else { return }
            await model.startCritique()
            await model.waitForRun()
            if options.critiqueResult { model.showCritiqueResult() }
        }

        /// `--design-brief`, `--design-styles`, `--design-method`, `--consider-appearance` and `--suggest-finishes` set
        /// in the Designer sheet.
        @MainActor private static func fillDesigner(_ options: StudioLaunchOptions, model: StudioModel) {
            guard model.designerSheet != nil else { return }
            if let brief = options.designBrief { model.designerSheet!.brief = brief }
            if let styles = options.designStyles {
                for index in model.designerSheet!.styles.indices {
                    let profileID = model.designerSheet!.styles[index].profileID
                    model.designerSheet!.styles[index].isChecked = styles.contains(profileID)
                }
            }
            if let method = options.designMethod { model.designerSheet!.path = method }
            if let consider = options.considerAppearance { model.designerSheet!.considerAppearance = consider }
            if options.suggestFinishes { model.designerSheet!.suggestFinishes = true }
        }

        /// `--add-found`: each found room added in turn, with its ceiling height as found and no type, without closets
        /// under `--no-closets`, and with the fixed objects MagicPlan places in it under `--accept-features`.
        @MainActor static func addFound(_ options: StudioLaunchOptions, model: StudioModel) async {
            for choice in options.addFound {
                if model.importReview == nil, let id = model.imports.first?.id { model.openImport(id) }
                guard let record = model.importReview?.record, record.rooms.indices.contains(choice.index)
                else { continue }
                var features: Set<String> = []
                if options.acceptFeatures {
                    let reading = model.importLibrary.features(of: choice.index, in: record.id)
                    features = Set(reading.proposals.filter(\.isRecommended).map(\.id))
                    let closets = model.closetRooms(
                        options.noClosets ? [] : model.checkedClosets(forFound: choice.index), forFound: choice.index)
                    for closet in model.importLibrary.closetFeatures(of: choice.index, in: record.id)
                    where closets.contains(closet.foundIndex) {
                        features.formUnion(closet.reading.proposals.filter(\.isRecommended).map(\.id))
                    }
                }
                await model.addFoundRoom(
                    choice.index, name: choice.name, ceilingHeight: record.rooms[choice.index].room.ceilingHeight,
                    roomType: .unspecified, closets: options.noClosets ? [] : nil, features: features)
            }
        }

        /// `--check-feature` (decision 1378): the boxes checked in the review shown, which is read again.
        @MainActor private static func checkFeatures(_ options: StudioLaunchOptions, model: StudioModel) async {
            guard !options.checkFeatures.isEmpty else { return }
            model.setRoomUpdateFeatures(options.checkFeatures, included: true)
            await model.waitForRoomUpdate()
        }

        /// `--update-from` (decision 1048): the made-up sample layouts saved into the room `--add-found` added, the newer
        /// plan imported, and the review of the room it updates opened and read; with `--apply-update`, applied. The
        /// made-up suite takes a closet drawn by hand and its own layouts first (decision 1466).
        @MainActor static func reviewUpdate(from after: URL, _ options: StudioLaunchOptions, model: StudioModel) async {
            guard let slug = model.annotation?.slug, let store = try? model.house.store(forRoom: slug),
                let room = try? store.room()
            else { return }
            let isSuite = room.sourceUID == SyntheticMagicPlanUpdate.closetSuiteUID
            if isSuite { await model.answer(SyntheticMagicPlanUpdate.drawnCloset(in: room)) }
            let layouts =
                isSuite
                ? SyntheticMagicPlanUpdate.closetLayouts(for: room) : SyntheticMagicPlanUpdate.sampleLayouts(for: room)
            for (name, layout) in layouts {
                _ = try? store.addVariant(named: name, layout: layout)
            }
            if options.updateRooms == .named { forgetRoomIDs(model: model) }
            await model.importFile(at: after)
            if let stop = options.updateRooms { return await updateRooms(to: stop, model: model) }
            guard let match = model.updateMatches.first else {
                model.notice = .init(message: "The newer plan matches no room of the house.")
                return
            }
            model.selectFoundRoom(match.foundIndex)
            model.openRoomUpdate(foundRoom: match.foundIndex, slug: match.slug, how: match.how)
            await model.waitForRoomUpdate()
            await checkFeatures(options, model: model)
            if options.applyUpdate { await model.applyRoomUpdate() }
        }

        /// `--delete-layout` (decision 2096).
        @MainActor static func deleteLayout(
            _ shot: StudioLaunchOptions.LayoutDeletionShot, model: StudioModel
        ) async {
            guard shot.stop != .ask else {
                model.pendingVariantDeletion = shot.name
                return
            }
            await model.deleteVariant(shot.name)
            guard shot.stop != .deleted, let removed = model.notice?.undoes?.removed, let file = removed.movedTo,
                let store = model.openRoom?.store
            else { return }
            do {
                try FileManager.default.moveItem(at: file, to: store.url.appending(path: removed.info.file))
            } catch {
                model.notice = .init(message: "The layout was not put back: \(error.localizedDescription)")
                return
            }
            model.notice = nil
            model.refreshUnlistedLayouts()
            await model.waitForUnlistedLayouts()
            if shot.stop == .restore { model.openRestoreLayout() }
        }

        /// `--update-rooms named`: takes MagicPlan's ID off every room an import added to the made-up house but the first.
        @MainActor private static func forgetRoomIDs(model: StudioModel) {
            let slugs = model.imports.flatMap(\.rooms).compactMap(\.status.slug)
            for slug in slugs.dropFirst() {
                guard let store = try? model.house.store(forRoom: slug), var room = try? store.room() else { continue }
                room.sourceUID = nil
                try? ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
            }
        }

        /// `--update-rooms` (decision 2092).
        @MainActor private static func updateRooms(
            to stop: StudioLaunchOptions.UpdateRoomsStop, model: StudioModel
        ) async {
            guard stop != .offered else { return }
            model.openRoomUpdates()
            await model.waitForRoomUpdate()
            guard stop != .first else { return }
            if stop == .named {
                model.skipRoomUpdate()
                return await model.waitForRoomUpdate()
            }
            await model.applyRoomUpdate()
            await model.waitForRoomUpdate()
            guard stop != .second else { return }
            model.skipRoomUpdate()
            await model.waitForRoomUpdate()
            model.stopRoomUpdates()
        }

        /// `--answer-row` and `--preview-swing`: the row selected, and a swing drawn in place of the editor's.
        @MainActor private static func answerRow(_ options: StudioLaunchOptions, model: StudioModel) {
            guard let row = options.answerRow else { return }
            model.selectRow(row)
            if let swing = options.previewSwing, case .door(let id)? = model.annotation?.checklist.row(row)?.editor {
                model.previewAnswer(.door(openingID: id, kind: .door, swing: swing))
            }
        }

        /// Where the Send sheet's toggles are kept: the app's defaults on a plain launch, else memory, so no other
        /// launch reads or changes the owner's Ceiling and See-through walls (decisions 400 and 1780).
        static func sendOptionMemory(for options: StudioLaunchOptions, defaults: UserDefaults = .standard)
            -> SendOptionMemory
        {
            options.readsHouseLocation ? SendOptionMemory(defaults: defaults) : SendOptionMemory()
        }

        /// Where a launch keeps the Designer and Critique sheets' Consider box: the app's defaults on a plain launch, else
        /// nowhere, so any other shows it on, whatever the owner chose, and never writes it (decisions 1272 and 1780).
        static func appearanceDefaults(for options: StudioLaunchOptions, defaults: UserDefaults = .standard)
            -> UserDefaults?
        {
            options.readsHouseLocation ? defaults : nil
        }

        /// What reads a launch's requests to the designer: `--conversation-script`'s made-up parser, which makes no model
        /// call and no ledger entry (decision 1218); the app's own on a plain launch; none on any other launch from the
        /// command line, whose window has no pane (decision 1214).
        static func editParser(for options: StudioLaunchOptions, live: (any EditParsing)?) throws
            -> (any EditParsing)?
        {
            if let url = options.conversationScript {
                return ScriptedEditParser(script: try ConversationScript.load(from: url))
            }
            return options.readsHouseLocation ? live : nil
        }

        /// The model over the house `source` names. A plain launch's house is written through the services' file
        /// coordinator (decision 753).
        private static func open(
            _ options: StudioLaunchOptions, source: StudioLaunchOptions.HouseSource, settings: UserDefaults
        ) throws -> StudioModel {
            let coordinator: any FileCoordinating =
                options.readsHouseLocation ? services.fileCoordinator ?? UncoordinatedFiles() : UncoordinatedFiles()
            let house: House
            switch source {
            case .fixture(let url): house = try FixtureHouse.build(at: url, catalog: try FixtureCatalog())
            case .existing(let url), .chosen(let url): house = try House.open(at: url, coordinator: coordinator)
            case .unavailable: throw HouseError.notAHouse(path: House.standardURL().path)
            case .standard(let url):
                // The first launch makes the owner's house; "My House" is a placeholder the owner can rename later.
                house = try House.openOrCreate(at: url, name: "My House", coordinator: coordinator)
            }
            return try open(options, house: house, settings: settings)
        }

        private static func open(_ options: StudioLaunchOptions, house: House, settings: UserDefaults) throws
            -> StudioModel
        {
            // Before the playbook is read, which takes the script's accepted targets.
            var tasteProblem: String?
            if let script = options.tasteScript {
                do {
                    try installTasteScript(script, house: house)
                } catch {
                    tasteProblem = "The taste script could not be installed: \(error)"
                }
            }
            let environment = playbookEnvironment
            let loaded = StudioPlaybook.load(environment: environment)
            var services = StudioLaunch.services
            if let script = options.designScript {
                // A made-up designer, critic and tally: no model call and no ledger entry (decision 377).
                let scripted = try ScriptedDesignService(scriptAt: script, fixtures: try FixtureCatalog())
                services.designer = scripted
                services.critic = scripted
                services.calls = scripted
                services.pieceExtractor = nil
                services.pieceStyleJudge = nil
                services.editParser = nil
                services.lookMatcher = nil
                services.interviewer = nil
                StudioLaunch.services = services
            }
            // A listing script that names its page's kind reads it through a made-up extraction, under the one model
            // name `stand-in`, so the listing asks for one and no model is called (decision 1200).
            if let url = options.listingScript,
                let kind = (try? ContractCoding.decoder.decode(ListingScript.self, from: Data(contentsOf: url)))?.kind
            {
                services.pieceExtractor = ScriptedKindExtractor(kind: kind)
                StudioLaunch.services = services
            }
            let model = StudioModel(
                house: house, playbook: try? loaded?.get(), pieceExtractor: services.pieceExtractor,
                designer: services.designer, critic: services.critic, calls: services.calls)
            model.settings = settings
            model.taste = services.taste
            model.recordsActiveLayout = services.recordsActiveLayout
            model.tasteProvider = { StudioLaunch.taste() }
            model.playbookLoader = { StudioPlaybook.load(environment: environment) }
            if let now = options.now {
                model.designClock = { now }
                model.waitingListingsClock = { now }
                model.importClock = { now }
            }
            // A made-up headset, so the launch reaches no device (decisions 393 and 527).
            if let mode = options.spatialPreview {
                model.makeSpatialSender = { StandInSpatialPreview(mode) }
            } else if options.anchoredViewer != nil {
                model.makeSpatialSender = { StandInSpatialPreview(.none) }
            } else {
                let remembered = StudioLaunch.rememberedVisionPro(for: options)
                model.makeSpatialSender = { LiveSpatialPreview(remembered: remembered) }
                model.rememberedVisionPro = remembered
            }
            model.sendOptions = StudioLaunch.sendOptionMemory(for: options)
            model.appearanceDefaults = StudioLaunch.appearanceDefaults(for: options)
            if let mode = options.anchoredViewer {
                // The anchored destination over a made-up headset, remembered in memory alone (decision 527).
                let viewer = StandInAnchoredViewer(mode)
                model.makeAnchoredViewer = { viewer }
                model.sendOptions = SendOptionMemory()
                model.sendOptions.set(true, forKey: StudioModel.sendAnchoredKey)
            } else if let make = services.makeAnchoredViewer {
                model.makeAnchoredViewer = make
            }
            // The style judge and the model the owner chose for it, on a plain launch only: a launch from the command line
            // judges nothing and never reads the owner's choice (decisions 1063 and 1069).
            if options.readsHouseLocation {
                model.pieceStyleJudge = services.pieceStyleJudge
                model.pieceStyleJudgeSetting = StudioLaunch.pieceStyleJudgeSetting(for: options)
                // The model that reads a generation's photo instructions, the first that can see until the owner
                // chooses one or Off (decisions 1333 and 1335).
                model.photoInstructionSetting = StudioLaunch.photoInstructionSetting(for: options)
                // The model chosen for the designer conversation, on a plain launch only for the same reason (decision
                // 1214).
                model.editParserSetting = EditParserSetting(defaults: .standard)
                // Reading sizes from pages on its own, on unless the owner turned it off (decision 1130).
                let autoSizeRead = SuggestionAutoSizeReadSetting(defaults: .standard)
                model.autoSizeReadSetting = autoSizeRead
                model.autoReadsSizes = autoSizeRead.isOn
            }
            do {
                model.editParser = try StudioLaunch.editParser(for: options, live: services.editParser)
                model.interviewer = services.interviewer
                model.lookMatcher = options.conversationScript == nil ? services.lookMatcher : nil
                if let url = options.conversationScript {
                    try ConversationScript.load(from: url).addPieces(to: model.pieceCatalog)
                    model.reloadPieces(readingPlacements: false)
                }
            } catch {
                model.notice = .init(message: "The conversation script could not be read: \(error)")
            }
            // Vision reads a Nix reading's image; `--nix-reading` sets a stand-in when the sheet opens (decision 859).
            model.scanTextReader = services.scanText
            // A made-up processor under `--capture-processor`, so the launch runs no photogrammetry (decision 428).
            // Deleted rooms go to the Trash (decision 720); the launch's `--delete-room` only asks.
            model.roomTrash = SystemTrash()
            // `--delete-layout` deletes, into a temporary folder of the launch's own (decision 2096).
            if options.deleteLayout != nil {
                let folder = FileManager.default.temporaryDirectory.appending(
                    path: "atelier-trash-\(UUID().uuidString)")
                model.roomTrash = StandInTrash(folder: folder)
            }
            if let mode = options.captureProcessor {
                model.captureProcessor = StandInCaptureProcessor(mode)
            } else {
                model.captureProcessor = services.captureProcessor
                // Work folders an earlier launch left behind, a crash or a quit mid-run (decision 427).
                Task.detached(priority: .background) { StudioModel.sweepCaptureFolders() }
            }
            // The models' copies a crash left behind (decision 2040).
            Task.detached(priority: .background) { StudioModel.sweepRoom3DFolders() }
            // Scripted listing services under `--listing-script`, so the launch reaches no page or service (decision 451).
            if let script = options.listingScript {
                do {
                    // The made-up files and catalog sit in a work folder, never the owner's catalog.
                    let folder = FileManager.default.temporaryDirectory.appending(
                        path: StudioModel.listingFolderPrefix + "script-" + UUID().uuidString)
                    let assets = try ListingScriptAssets.write(into: folder.appending(path: "assets"))
                    let scriptedListing = try ScriptedListingServices(
                        scriptAt: script, assets: assets, catalogURL: folder.appending(path: "catalog"))
                    StudioLaunch.scriptedListing = scriptedListing
                    let scripted = scriptedListing.services
                    model.listingServices = scripted
                    // A scripted reading's stand-in is the model chosen, never the owner's choice; the registration
                    // domain is never written to disk, and a choice an earlier scripted launch's Settings window left
                    // in this suite is cleared (decision 1336).
                    if scripted.instructor != nil {
                        let suite = "atelier-screenshot-photo-instruction"
                        let defaults = UserDefaults(suiteName: suite)
                        defaults?.removePersistentDomain(forName: suite)
                        defaults?.register(defaults: [
                            PhotoInstructionSetting.key: ScriptedListingServices.modelName
                        ])
                        model.photoInstructionSetting = PhotoInstructionSetting(defaults: defaults)
                    }
                    // Settings reads the script's spending and a made-up key held in memory, never the Keychain.
                    StudioLaunch.services.listing = scripted
                } catch {
                    model.notice = .init(message: "The listing script could not be read: \(error.localizedDescription)")
                }
            } else if let rows = options.listingRows {
                do {
                    let folder = FileManager.default.temporaryDirectory.appending(
                        path: StudioModel.listingFolderPrefix + "rows-" + UUID().uuidString)
                    let assets = try ListingScriptAssets.write(into: folder.appending(path: "assets"))
                    let script = try ContractCoding.decoder.decode(ListingRowsScript.self, from: Data(contentsOf: rows))
                    let scripted = try script.services(
                        fixtures: try FixtureCatalog(), assets: assets, catalogURL: folder.appending(path: "catalog"))
                    StudioLaunch.scriptedRows = scripted
                    model.listingServices = scripted.first?.services.services
                    StudioLaunch.services.listing = model.listingServices
                } catch {
                    model.notice = .init(message: "The listing rows could not be read: \(error.localizedDescription)")
                }
            } else {
                model.listingServices = services.listing
                // Generations paid for and not yet downloaded come back as rows (decision 613), on a plain launch only
                // (decision 645).
                if options.resumesPendingGenerations { model.resumePendingGenerations() }
            }
            // The suggestion index (decisions 872 and 873): under `--suggestion-script` a made-up one in a temporary
            // folder, so no launch from the command line reads or writes the owner's; otherwise the data directory's.
            // `--catalogs-demo` adds two made-up catalog plugins to a temporary folder, the script's when it has one
            // (decision 954). `--conversation-script` alone gets an empty one, since a swap reads the index (decision
            // 1218).
            let dataFolder = StudioLaunch.temporaryDataFolder(for: options)
            if let script = options.suggestionScript, let folder = dataFolder {
                do {
                    let store = SuggestionStore(dataDirectory: folder)
                    try SuggestionScript.read(script).install(
                        into: store, fixturesRoot: try FixtureCatalog().root,
                        profiles: StudioModel.profiles(in: model.playbook))
                    model.suggestionStore = store
                } catch {
                    model.notice = .init(
                        message: "The suggestion script could not be read: \(error.localizedDescription)")
                }
            } else if let folder = dataFolder {
                model.suggestionStore = SuggestionStore(dataDirectory: folder)
            } else {
                let store = SuggestionStore(dataDirectory: DataDirectory.url())
                model.suggestionStore = store
                // A screenshot launch changes nothing in the owner's data.
                if options.screenshot == nil {
                    // A staging folder an install left behind when the app quit is swept once it is an hour old.
                    let plugins = PluginStore(dataDirectory: DataDirectory.url())
                    Task.detached(priority: .utility) { plugins.sweepStaging(olderThan: 3_600) }
                }
            }
            // Suggest…'s thumbnails (decision 1012): made-up photos drawn at launch under `--suggestion-script`, else the
            // plugin services' network, which a screenshot or a demo launch has already swapped for a stand-in.
            if options.suggestionScript != nil {
                model.thumbnailBinding = .drawn()
            } else if let plugins = services.plugins {
                model.thumbnailBinding = .live(
                    transport: plugins.transport, dataDirectory: dataFolder ?? DataDirectory.url(),
                    pacers: plugins.pacers)
            }
            if options.catalogsDemo, let folder = dataFolder, let store = model.suggestionStore {
                do {
                    try CatalogsDemo.install(into: folder, suggestions: store, now: Date())
                } catch {
                    model.notice = .init(message: "The catalogs demo could not be made: \(error)")
                }
            }
            // The Catalogs pane's state is made when the pane or a flag first needs it, over the same data directory the
            // launch reads (stand-in live parts under a screenshot or a demo; decisions 955 and 958).
            StudioLaunch.setCatalogsDirectory(dataFolder ?? DataDirectory.url())
            model.catalogsProvider = { StudioLaunch.catalogs() }
            if options.catalogsPane { model.showsCatalogs = true }
            if let folder = options.catalogsInstall { model.catalogs()?.beginInstall(folder.path) }
            if let id = options.catalogsRemove, let catalogs = model.catalogs() {
                // The plugins are read off the main actor, so the question waits for the rows it names.
                Task {
                    await catalogs.waitForIdle()
                    catalogs.askRemove(id)
                }
            }
            if let id = options.catalogsUpdate, let folder = dataFolder, let catalogs = model.catalogs() {
                // A made-up new version where the demo plugin was installed from, then Update… over it (decision 1033).
                do {
                    try CatalogsDemo.publishUpdate(of: id, in: folder)
                } catch {
                    model.notice = .init(message: "The demo plugin's update could not be written: \(error)")
                }
                catalogs.beginUpdateAfterReading(id)
            }
            model.houseBoardFolderOverride = options.houseBoard
            model.coveringsExportDirectory = DataDirectory.url()
            model.pieceThumbnails.diskFolder = StudioLaunch.pieceThumbnailFolder(for: options)
            if let folder = options.coveringCatalog {
                model.coveringCatalogSource = CoveringCatalogFolder(url: folder)
            } else if options.screenshot == nil {
                model.coveringCatalogSource = CoveringCatalogFolder(url: CoveringCatalogFolder.standardURL())
            }
            // Send to Drawing Room's waiting list (decisions 502 and 506), collected at launch and on activation.
            if let queue = StudioLaunch.waitingQueue(for: options, inbox: StudioLaunch.services.listingInbox) {
                model.startWaitingListings(queue: queue)
                model.launchObservers.append(
                    NotificationCenter.default.addObserver(
                        forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
                    ) { [weak model] _ in
                        MainActor.assumeIsolated { model?.refreshWaitingListings() }
                    })
            }
            // A room put back from the Trash while the app was in the background is offered for Add Back (decision 726).
            model.launchObservers.append(
                NotificationCenter.default.addObserver(
                    forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
                ) { [weak model] _ in
                    MainActor.assumeIsolated {
                        model?.refreshUnlistedRooms()
                        model?.refreshUnlistedLayouts()
                    }
                })
            // Made-up style readings for the screenshots, before any sheet opens (decision 1068).
            if let url = options.pieceStyles {
                do {
                    try PieceStyleScript.load(url).apply(
                        to: model.pieceCatalog, profiles: model.pieceStyleProfiles,
                        date: options.now ?? Date(timeIntervalSince1970: 1_800_000_000))
                    model.reloadPieces(readingPlacements: false)
                } catch {
                    model.notice = .init(message: "The piece styles could not be read: \(error)")
                }
            }
            if let id = options.editPiece { model.openPiece(id) }
            if let proposal = options.pieceProposal {
                do {
                    let decoded = try JSONDecoder().decode(PieceFormProposal.self, from: Data(contentsOf: proposal))
                    model.openNewPiece(proposing: decoded)
                } catch {
                    model.notice = .init(message: "The piece proposal could not be read: \(error.localizedDescription)")
                }
            }
            if let room = options.room ?? model.rooms.first?.id { model.selectRoom(room) }
            if let layout = options.layout { model.selectVariant(layout) }
            if let reference = options.reference { model.referenceVariant = reference }
            if options.hidesSidebar { model.showsSidebar = false }
            if options.renameHouse { model.openRenameHouse() }
            if options.generationSettings { model.showsGenerationSettings = true }
            if options.accountSettings { model.showsAccountSettings = true }
            if options.tastePane { model.showsTaste = true }

            switch loaded {
            case nil:
                model.notice = .init(message: "No design playbook was found, so layouts are judged with no profile.")
            case .failure(let error)?:
                model.notice = .init(
                    message: "The design playbook could not be loaded (\(error.description)), so layouts are judged "
                        + "with no profile.")
            case .success?:
                if let tasteProblem { model.notice = .init(message: tasteProblem) }
            }
            return model
        }

        /// With `--screenshot`: once the model's evaluations are done and the window has drawn them, writes the window
        /// and quits, with status 1 when it cannot.
        func takeScreenshotIfAsked() async {
            guard let url = options.screenshot else { return }
            if let size = options.windowSize {
                StudioLaunch.watchdog?.reached("sizing the window")
                // One turn of the run loop first, so the window exists.
                await withCheckedContinuation { continuation in
                    RunLoop.main.perform { continuation.resume() }
                }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else {
                    FileHandle.standardError.write(Data("No window to size for --window-size.\n".utf8))
                    exit(1)
                }
                window.setContentSize(NSSize(width: size.width, height: size.height))
            }
            StudioLaunch.watchdog?.reached("waiting for the layouts' evaluations")
            await model?.waitForVariants()
            await model?.waitForPlacements()
            await model?.waitForModelChecks()
            StudioLaunch.watchdog?.reached("reading the waiting products")
            await model?.waitForWaitingListings()
            StudioLaunch.watchdog?.reached("waiting for the launch's edit, sheet or run")
            await pendingEdit?.value
            await model?.waitForCoveringCatalogs()
            await model?.coveringSwatches.waitForDecodes()
            StudioLaunch.watchdog?.reached("reading the plugin to install")
            await model?.catalogsModel?.waitForIdle()
            StudioLaunch.watchdog?.reached("reading the taste log")
            await model?.waitForTasteWrites()
            if options.tastePane { await StudioLaunch.taste().refresh() }
            StudioLaunch.watchdog?.reached("drawing the piece sheet's model")
            await model?.waitForPieceSheetPreview()
            await model?.waitForPieceSheetArtPreview()
            StudioLaunch.watchdog?.reached("decoding the walls' and rugs' images")
            await model?.prepareSurfaceImages()
            StudioLaunch.watchdog?.reached("loading the pieces' thumbnails")
            await model?.preparePieceThumbnails()
            StudioLaunch.watchdog?.reached("loading Suggest…'s thumbnails")
            await model?.prepareSuggestionThumbnails()
            await model?.prepareProductThumbnails()
            await model?.prepareSavedSuggestionThumbnails()
            StudioLaunch.watchdog?.reached("drawing the room in 3D")
            await model?.waitForRoom3D()
            await model?.waitForRoom3DDrawn()
            // The window draws its plans once more, at the text scale its canvas was fitted at (decision 420).
            StudioLaunch.watchdog?.reached("choosing the canvas's text scale")
            // No plan is drawn while the 3D view shows, so its text scale is never chosen (decision 834).
            if model?.showsRoom3D != true, let problem = await model?.waitForFirstCanvasTextScale() {
                FileHandle.standardError.write(Data("\(problem)\n".utf8))
            }
            if options.reshowsSidebar, let model {
                // The window draws with the sidebar, loses it and gets it back, each after a drawn frame or two.
                StudioLaunch.watchdog?.reached("hiding and showing the sidebar")
                try? await Task.sleep(for: .milliseconds(500))
                model.toggleSidebar()
                try? await Task.sleep(for: .milliseconds(500))
                model.toggleSidebar()
            }
            StudioLaunch.watchdog?.reached("drawing the window")
            // One more turn of the run loop, so the window draws what the evaluations changed.
            await withCheckedContinuation { continuation in
                RunLoop.main.perform { continuation.resume() }
            }
            // A heuristic, not a guarantee: half a second more for SwiftUI to lay out and draw the list and the detail
            // after the model settles. Nothing tells the app when the window has finished drawing.
            try? await Task.sleep(for: .milliseconds(500))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else {
                FileHandle.standardError.write(Data("No window to screenshot.\n".utf8))
                exit(1)
            }
            do {
                try WindowSnapshot.write(window, to: url)
                StudioLaunch.watchdog?.disarm()
            } catch {
                FileHandle.standardError.write(Data("The screenshot could not be written: \(error)\n".utf8))
                exit(1)
            }
            // A sheet still up holds `terminate` back for good, and a run still under way would ask before quitting;
            // the screenshot is all this run was for.
            model?.removeRoom3DFolder()
            if window.attachedSheet != nil || model?.quitQuestion != nil { exit(0) }
            // A session still open is closed here: `terminate`, called inside this task, blocks the main actor, so the
            // quit's own close could never run and the launch would hang (decision 527).
            if let model, model.hasSendSession { await model.closeSendSession() }
            NSApp.terminate(nil)
        }
    }

    /// The window's root: the studio, or why the house could not be opened.
    struct StudioRoot: View {
        let launch: StudioLaunch
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorScheme) private var colorScheme

        private var appearance: StudioAppearance {
            StudioAppearance.resolve(
                contrast: contrast, reduceTransparency: reduceTransparency, options: launch.options)
        }

        private var colors: StudioColors {
            StudioColors.resolve(colorScheme: colorScheme, appearance: appearance)
        }

        /// The window's height under its toolbar.
        @State private var windowHeight: CGFloat = .infinity

        var body: some View {
            Group {
                if let model = launch.model {
                    StudioWindow(model: model)
                } else if launch.isDownloading {
                    // A house in a chosen folder, still coming from iCloud (decision 755).
                    ProgressView(StudioModel.downloadingFromICloud)
                } else if let reason = launch.unavailableHouse {
                    ContentUnavailableView {
                        Label("The House Isn't Available", systemImage: "icloud.slash")
                    } description: {
                        VStack(spacing: 8) {
                            Text(reason)
                            Text(StudioModel.separateHouse(at: House.standardURL()))
                        }
                    } actions: {
                        Button("Try Again") { Task { await launch.retryChosenHouse() } }
                        Button("Choose Folder…") {
                            if let url = HouseFolderPanel.chooseHouse() { Task { await launch.chooseHouseFolder(url) } }
                        }
                        Button("Use the House Kept Only on This Mac") { launch.useThisMacsHouse() }
                    }
                } else {
                    ContentUnavailableView(
                        "The House Could Not Be Opened", systemImage: "house",
                        description: Text(launch.failure ?? ""))
                }
            }
            .frame(minWidth: StudioWindow.minimumSize.width, minHeight: StudioWindow.minimumSize.height)
            // So no sheet is taller than the window and hides its buttons (decision 1889).
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                windowHeight = $0
            }
            .environment(\.sheetRoom, windowHeight)
            .environment(\.studioAppearance, appearance)
            .environment(\.studioColors, colors)
            .environment(\.launchQuestion, launch.options.launchQuestion)
            // The tint is the selection color, never the accent: SwiftUI draws white on it (decision 406).
            .tint(colors.tint)
            .task { await launch.takeScreenshotIfAsked() }
        }
    }
#endif
