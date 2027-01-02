#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import OSLog
    import Observation

    /// The studio window's state over the house: the rooms, the selected room's variants with their scores, and one
    /// `EditSession` per variant opened, kept for the window's life so each variant keeps its undo (decision 255).
    ///
    /// - Sessions are keyed `slug/variant`, so selecting another room keeps the sessions of rooms already opened.
    /// - A variant's session is opened, and its layout evaluated in full, when it is selected. The variant list is
    ///   evaluated with `.scores` off the main actor once per room selection, for the strip's badges, and an entry is
    ///   updated from the session's report after each commit.
    /// - `apply`, `undo` and `redo` commit off the main actor (decision 250), one at a time in the order called. They
    ///   never throw: a refusal, an invalid result or a store error becomes `notice`.
    @MainActor @Observable
    final class StudioModel {
        struct RoomEntry: Identifiable, Equatable, Sendable {
            /// The room's slug.
            var id: String
            var name: String
            /// What the room still needs from a person (`Room.annotationGaps`); 0 when the room cannot be read.
            var gapCount: Int
            /// The room's type; `nil` when the room cannot be read.
            var roomType: RoomType?
            /// Why the room cannot be opened, in plain words, when it cannot.
            var problem: String?
            /// The error's own words, when `problem` leaves something of them out (decision 1853).
            var problemDetail: String? = nil
            /// Whether the room came from a MagicPlan plan, which says what rooms adjoin it (decision 1323).
            var isMagicPlan = false
        }

        struct VariantEntry: Identifiable, Equatable, Sendable {
            /// The variant's name.
            var id: String
            /// The soft score under the layout's profile, with its deferrals.
            var softScore: Double
            /// The soft score without a profile's deferrals, which sets layouts of different styles on one scale; the
            /// soft score itself when no profile applies.
            var plainScore: Double
            var isValid: Bool
            /// The profile the layout's provenance names, if any.
            var profileID: String?
            /// Why the variant cannot be read, when it cannot; it then reads as invalid with a score of 0.
            var problem: String?
            /// Its findings by kind, for the strip's score ring (decision 412); none when it cannot be read.
            var counts = FindingCounts(passing: 0, soft: 0, hard: 0)
        }

        enum Mode: Equatable, Sendable {
            case edit
            case compareAll
            /// Rooms found in an import, or a house room's checklist, beside its plan (decision 363).
            case importing
            /// The active layout's product plan beside its plan (`StudioModel+Products`, decision 1231).
            case products
        }

        /// A message for the person; `offersReload` when the variant changed on disk (`EditSessionError.changedOnDisk`)
        /// or an edit's save could not be confirmed, so reading the variant again is the way on.
        struct Notice: Equatable, Sendable {
            var message: String
            var offersReload: Bool
            /// The layout Open Again reads when `offersReload`: the one whose edit failed, which an undo of a room-type
            /// step may have left for the layout that made the step (decision 1537); `nil` for the one shown.
            var reloads: CommitTarget?
            /// A file the notice offers to show in Finder: an export's (decision 402).
            var revealedFile: URL?
            /// The layout deletion its Undo takes back (decision 2095).
            var undoes: LayoutDeletion?
            /// An error's own words, which `message` leaves out: the notice's tooltip (decision 1853).
            var detail: String?

            /// A file that could not be read, in plain words after `opening`; the error's own are the detail and are
            /// logged.
            init(_ opening: String = "", unread error: any Error) {
                let problem = HouseFileProblem(error)
                self.init(message: opening + problem.words)
                detail = problem.detail
                if let detail { Self.log.error("\(detail, privacy: .public)") }
            }

            /// Why a save failed, for the sheet that asked for it; the error's own words go to the log (decision 1864).
            static func words(saving error: any Error) -> String {
                let problem = HouseFileProblem(saving: error)
                if let detail = problem.detail { log.error("\(detail, privacy: .public)") }
                return problem.words
            }

            private static var log: Logger { Logger(subsystem: "com.buffaloak.Atelier", category: "files") }

            init(
                message: String, offersReload: Bool = false, reloads: CommitTarget? = nil, revealedFile: URL? = nil
            ) {
                self.message = message
                self.offersReload = offersReload
                self.reloads = reloads
                self.revealedFile = revealedFile
            }
        }

        private(set) var rooms: [RoomEntry] = []
        /// The house's rooms grouped by import floor; empty when no room has a known floor (decision 900).
        var floorGroups: [SidebarGroups.FloorGroup] = []
        /// Whether each floor group in the sidebar is expanded, keyed by floor title, in memory only.
        var floorGroupExpanded: [String: Bool] = [:]
        /// Whether each piece kind group in the sidebar is expanded, keyed by kind, in memory only.
        var kindGroupExpanded: [FurnitureKind: Bool] = [:]
        /// Rooms in the house folder that `house.json` does not list, offered for Add Back (decision 726).
        var unlistedRooms: [HouseRoom] = []
        private(set) var selectedRoom: String?
        /// The selected room's variants in the project's order, once evaluated; empty until then.
        private(set) var variants: [VariantEntry] = []
        private(set) var activeVariant: String? {
            didSet {
                guard activeVariant != oldValue else { return }
                historyLimit = LayoutHistory.pageSize
                refreshHistory()
            }
        }
        /// The variant drawn beside the active one; its session is opened when it is set.
        var referenceVariant: String? {
            didSet {
                // A reference chosen, or cleared with the room, takes the proposal's place (decision 1214).
                if shownProposal != nil { shownProposal = nil }
                guard let referenceVariant, referenceVariant != oldValue else { return }
                openReference(referenceVariant)
            }
        }
        /// Each variant's plan for the strip, built at `PlanCanvas.Detail.thumbnail`'s options off the main actor with
        /// the room's variants, and again after a commit changes that variant's layout.
        private(set) var thumbnails: [String: PlanScene] = [:]
        var mode: Mode = .edit {
            // The 3D view belongs to the edit mode: Compare All and the import mode put the plan back (decision 834).
            didSet {
                if mode != .edit, showsRoom3D { hideRoom3D() }
                // Products' state lives exactly as long as its mode (decision 1231).
                if mode != .products { dropProducts() }
                // Products stands where a proposal is drawn; its card stays, to show again (decision 1214).
                if mode == .products { shownProposal = nil }
            }
        }
        /// The items selected on the edited plan, in the order selected (decision 620).
        var selection = ItemSelection()
        /// The one selected item, which the inspector shows and the single-item commands act on; `nil` when nothing
        /// or several items are selected, so those commands are off for a multi-selection. Setting it selects only
        /// that item, or clears the selection with `nil` (decision 620).
        var selectedItemID: String? {
            get { selection.single }
            set { selection.select(only: newValue) }
        }
        /// The latest live check during a drag; `nil` outside one.
        var liveCheck: LiveChecker.Check?
        /// The item grabbed by the drag; `nil` outside a drag.
        var draggedItemID: String? {
            didSet {
                if draggedItemID == nil {
                    stripHeldProducts = nil
                } else if oldValue == nil {
                    stripHeldProducts = showsCardProducts
                }
            }
        }
        /// Whether the strip was taller for its cards' products when the drag under way began (`stripHoldsProducts`).
        private(set) var stripHeldProducts: Bool?
        /// The items the drag moves (decision 621); empty outside a drag.
        var draggedItemIDs: [String] = []
        /// The drag's last accepted preview, drawn in place of the session's layout until the drag's commit lands.
        var dragPreview: Layout?
        /// The scene last rebuilt during a drag, with a live check's overlays (decision 256).
        var dragScene: PlanScene?
        /// The repair last proposed for the active variant, shown in the repair sheet until accepted or dismissed.
        private(set) var repairProposal: RepairResult?
        /// Whether a repair is running.
        private(set) var isRepairing = false
        /// How many items of the layout repaired were locked, which repair never moves.
        private(set) var repairLockedCount = 0
        /// The improvement last proposed for the active variant, shown in the improve sheet until accepted or dismissed.
        private(set) var improvementProposal: Improvement?
        /// Whether Improve's search is running.
        private(set) var isImproving = false
        /// How many items of the layout improved were locked, which Improve never moves.
        private(set) var improvementLockedCount = 0
        /// Whether the window shows the sidebar of rooms; the toolbar and the View menu collapse and expand it.
        var showsSidebar = true
        /// Whether a text field of the inspector has focus, so the Edit menu's Undo and Redo go to its text.
        var isEditingText = false
        /// Whether the designer conversation's field has the focus, as the view last said; its own flag, since the
        /// inspector's fields clear `isEditingText` as they go (decision 1214).
        var requestFieldHasFocus = false
        /// Whether typing goes to the request's field: it has the focus and takes words now. Counted by
        /// `isTyping`. The field is off while a request is read, so the keys are the plan's then, whenever SwiftUI reports the
        /// lost focus.
        var isEditingRequest: Bool { requestFieldHasFocus && canAsk }
        /// Whether the studio's window sends what is typed to a text field, any of them, which `KeyWindowObserver` keeps
        /// from the window itself (decision 1702).
        var textHasFocus = false
        /// Whether any text field beside the plan has focus: the inspector's, the request's, Products' room budget or
        /// any other in the window, such as the piece search's.
        var isTyping: Bool {
            isEditingText || isEditingRequest || isEditingNote || products?.isEditingBudget == true || textHasFocus
        }
        /// Whether the inspector scrolls to the selected item's section when it appears: `--show-selected`, for a
        /// screenshot of its fields (decision 1398).
        var inspectorShowsSelection = false
        /// The part of the inspector a screenshot launch scrolls to, when it asks for one (decision 1415).
        var inspectorScrollTarget: InspectorSection?
        /// Whether the studio's window is the key window, which `KeyWindowObserver` keeps; a sheet or Settings being
        /// key makes it false, so the Edit menu leaves the layout alone (decision 670).
        var studioWindowIsKey = true
        /// The house's name, for the window's title; Rename House changes it (decision 417).
        var houseName: String
        /// The rename sheet's starting name while it is up; `nil` otherwise (decision 417).
        var houseRename: String?
        /// The New Layout sheet; `nil` while it is down (decision 1863).
        var newLayout: NewLayoutSheetState?
        /// The layout files in the open room's folder that the room does not list (decision 2094).
        var unlistedLayouts = UnlistedLayouts()
        @ObservationIgnored var unlistedLayoutsTask: Task<Void, Never>?
        /// The Restore a Deleted Layout sheet; `nil` while it is down.
        var layoutRestore: LayoutRestoreState?
        /// Whether a notice's Undo of a deletion is under way.
        var isUndoingLayoutDeletion = false
        /// The About This Room sheet; `nil` while it is down (decision 2152).
        var roomAbout: RoomAboutState?
        var isWritingRoomAbout = false
        /// The Rename Layout sheet; `nil` while it is down (decision 1865).
        var layoutRename: LayoutRenameState?
        /// The names given to the open room's renamed layouts, by the name each is kept under (decision 1865).
        var layoutTitles: [String: String] = [:]
        /// The finish sheet's target while it is up; `nil` otherwise (decision 767).
        var finishSheet: FinishSheetState?
        /// Whether a room's finishes are being written to `room.json` (decision 767).
        var isWritingFinishes = false
        /// The covering sheet's target while it is up; `nil` otherwise (decision 888).
        var coveringSheet: CoveringSheetState?
        /// Whether a room's coverings or door glass are being written to `room.json` (decision 888).
        var isWritingCoverings = false
        /// This Mac's house project window-board folder, set by the app for a plain launch only (decision 897).
        @ObservationIgnored var houseBoardLocation: HouseBoardLocation?
        /// `--house-board`'s folder, which a launch from the command line reads in place of any chosen one.
        @ObservationIgnored var houseBoardFolderOverride: URL?
        /// The data directory a layout's covering export is written under; `nil` in tests unless set, so tests never
        /// write the owner's (decision 898).
        @ObservationIgnored var coveringsExportDirectory: URL?
        /// The window board as last read for the room being annotated (decision 897).
        var houseBoardRead: HouseBoardRead?
        /// Where the studio reads the owner's covering catalogs from; `nil` in tests unless set, so tests never read
        /// the owner's data folder (decision 886).
        @ObservationIgnored var coveringCatalogSource: (any CoveringCatalogSource)?
        /// The catalogs' swatches, decoded for the browser (decision 2132).
        @ObservationIgnored let coveringSwatches = CoveringSwatches()
        /// The covering catalogs and per-file problems last read from `coveringCatalogSource`.
        var coveringCatalogScan = CoveringCatalogScan(catalogs: [], problems: [])
        /// The background read of `coveringCatalogSource`, which `--screenshot` and tests can await.
        @ObservationIgnored var coveringCatalogTask: Task<Void, Never>?
        /// Whether a new name is being written to `house.json`; Add to House waits for it (decision 418).
        var isRenamingHouse = false
        /// Why the last rename was refused, shown in the rename sheet itself (decision 417).
        var houseRenameError: String?
        /// The layout whose Delete Layout… confirmation is up, held here so Rename House can see it (the review's M3).
        var pendingVariantDeletion: String?
        /// The last edit's change, for the inspector's "0.81 → 0.77" and findings sorted by change.
        private(set) var lastDelta: ReportDelta?
        /// The finding whose Ignore… popover is up (decision 1413).
        var ignoreRequest: IgnoreRequest?
        /// Whether the inspector's Ignored group is open.
        var showsIgnoredFindings = false
        /// Whether the inspector's History group is open; its history is read only while it is (decision 1527).
        var showsHistory = false {
            didSet { if showsHistory != oldValue { refreshHistory() } }
        }
        /// The history last read, of whichever layout; the group shows `shownHistory`.
        var historyReading: HistoryReading?
        /// How many steps the History group reads: `LayoutHistory.pageSize`, and more after Show Earlier Steps.
        @ObservationIgnored var historyLimit = LayoutHistory.pageSize
        @ObservationIgnored var historyTask: Task<Void, Never>?
        /// A message for the person: a refusal, a store error, a changed-on-disk offer.
        var notice: Notice?
        /// Compare All's table of every rule against every layout of the room; `nil` outside Compare All and while it
        /// is built.
        private(set) var comparison: ComparisonTable?
        /// The layouts whose plans Compare All draws over its table, at most three; `enterCompareAll` pins the active
        /// layout and the two others with the best plain scores, valid ones first.
        var pinnedVariants: [String] = [] {
            didSet {
                if pinnedVariants.count > StudioModel.maximumPinned {
                    pinnedVariants = Array(pinnedVariants.suffix(StudioModel.maximumPinned))
                }
            }
        }
        /// The rule whose zones every pinned plan draws, and whose findings the inspector lists.
        var selectedRule: RuleID?
        /// Whether the table lists hard rules first and then the rules on which the layouts differ most.
        var sortsByDifference = false
        /// Whether the inspector's style fit section is open (decision 286).
        var showsStyleFit = true
        /// The profile the style fit section measures a layout with no style against, chosen there; a layout with a
        /// style is measured against its own.
        var fitProfileID: String?
        /// The last fit measured, with what it was measured from, so the inspector measures once per layout and
        /// profile.
        @ObservationIgnored var fitCache: (layout: Layout, profile: DesignProfile, fit: ProfileFit)?
        /// Whether the style gallery is up (decision 289).
        var showsStyleGallery = false
        /// The style photos, read when the gallery opens; `nil` before, or when the index cannot be read.
        var photoLibrary: StylePhotoLibrary?
        /// Why the style photos' index cannot be read, when it cannot.
        var photoLibraryError: String?
        /// The active layout's fit to each style, measured off the main actor when the gallery opens.
        var galleryFits: GalleryFits?
        /// The style photos' folder: `StylePhotoLibrary.standardURL()`, a made-up one in tests.
        @ObservationIgnored var photoLibraryURL = StylePhotoLibrary.standardURL()
        /// The gallery's measuring and thumbnail loading, which a screenshot waits for.
        @ObservationIgnored var galleryTask: Task<Void, Never>?
        /// The style photos' thumbnails and larger images, cached for the window's life.
        let photoImages = StylePhotoImages()

        // MARK: The shared house (`StudioModel+SharedHouse`, decision 754)

        /// What tells the window of changes in the house's folder; `nil` until the app sets the live one, so no test
        /// watches a real folder.
        @ObservationIgnored var houseWatcher: (any HouseChangeWatching)?
        /// Changes noticed while a drag, a commit or a run was under way, applied once none is, in the order noticed.
        @ObservationIgnored var pendingHouseChanges: [HouseChange] = []
        /// Waits for the window to be idle, then applies `pendingHouseChanges`.
        @ObservationIgnored var houseChangeTask: Task<Void, Never>?
        /// Takes "Updated from another Mac." down after a moment.
        @ObservationIgnored var houseUpdateNoticeTask: Task<Void, Never>?
        /// Each room's iCloud conflict copies (decision 752), by slug; a room with none is not listed.
        var conflictCopies: [String: [URL]] = [:]
        /// The house's own conflict copies, such as `house 2.json`, and the piece catalog's (decision 757).
        var houseConflictCopies: [URL] = []
        var pieceConflictCopies: [URL] = []
        /// Where this Mac keeps the house (decision 751); `nil` until the app sets its defaults', so a test never
        /// writes the app's setting.
        @ObservationIgnored var houseLocation: HouseLocation?
        /// What downloads a house folder before Open House Folder… reads it (decision 753); one that does nothing until
        /// the app sets the live one.
        @ObservationIgnored var houseCloud: any CloudFiles = StandInCloudFiles()
        /// What turns an entered image upright, reduces and re-encodes it before it is stored (decisions 822 and 823).
        @ObservationIgnored var surfaceImagePreparer: any SurfaceImagePreparing = SurfaceImagePreparer()
        /// The house's images, `<house>/images/` (decision 822).
        var surfaceImageLibrary: SurfaceImageLibrary { SurfaceImageLibrary(house: house) }
        /// The house's images decoded for the sheets and the canvas (decisions 826 and 828).
        @ObservationIgnored let surfaceImageCache = SurfaceImageCache()
        /// The sidebar's piece thumbnails (decision 1395).
        @ObservationIgnored let pieceThumbnails = PieceThumbnails()
        /// The seats read from pieces' models, kept so that each arrow key does not open the model again.
        @ObservationIgnored let seatReadings = SeatReadings()
        /// Why the selected rug's image could not be set (decision 827).
        var rugImageProblem: String?
        /// The images iCloud Drive was asked for once this launch, by file name, and the asks under way (decision 828).
        @ObservationIgnored var imagesAskedFor: Set<String> = []
        @ObservationIgnored var imageDownloads: [Task<Void, Never>] = []
        /// Drawing Room's own iCloud Drive folder, where Move House to Folder… opens (decision 810); none until the app
        /// sets the live one.
        @ObservationIgnored var appCloudContainer: any AppCloudContainer = StandInAppCloudContainer()
        /// Opens the window over another house, after Move House to Folder… or Open House Folder… (decision 755); the
        /// app sets it, and with none the house is not switched.
        @ObservationIgnored var switchHouse: (@MainActor (House) -> Void)?
        /// Whether the house is being moved or another house folder opened (decision 755).
        var isMovingHouse = false
        /// The house folders opened on this Mac (decision 812); `nil` until the app sets its defaults', so a test never
        /// writes the app's list.
        @ObservationIgnored var recentHouses: RecentHouses?
        /// What File > Open Recent House lists, read from `recentHouses`.
        var recentHouseEntries: [RecentHouse] = []
        /// What the window that opens over a moved house says first, set as this one lets go (decision 1939).
        @ObservationIgnored var nextWindowNotice: Notice?
        /// Why pins or budgets did not follow the house being moved, until the move ends (decision 1937).
        @ObservationIgnored var choicesNotMoved: String?
        /// The house on this Mac, `House.standardURL()`, which File > Open Recent House's "The House Kept Only on This
        /// Mac" opens and the list never holds; `nil` until the app sets it, so a test never opens the owner's.
        @ObservationIgnored var thisMacsHouseURL: URL?
        /// The app's notification observers for this window, removed when the window is let go for another house.
        @ObservationIgnored var launchObservers: [any NSObjectProtocol] = []

        /// The active variant's session.
        var session: EditSession? {
            guard let selectedRoom, let activeVariant else { return nil }
            return sessions[StudioModel.key(selectedRoom, activeVariant)]
        }

        let house: House
        /// Set again by `reloadPlaybook()` alone (decision 1250).
        var playbook: Playbook?
        /// Reads the playbook again for `reloadPlaybook()`; `nil`, until the app's launch sets it, reads nothing.
        @ObservationIgnored var playbookLoader: (@Sendable () -> Result<Playbook, PlaybookError>?)?
        /// The last reading of the playbook asked for; the next waits for it.
        @ObservationIgnored var playbookReload: Task<Void, Never>?
        /// Every session opened in this window, by `slug/variant`.
        var sessions: [String: EditSession] = [:] {
            // A proposal drawn over a layout that has changed would compare it with one no longer there.
            didSet {
                hideStaleProposal()
                // Every edit, undo, redo, answer and reload sets a session, once its history lines are written.
                refreshHistory()
            }
        }
        /// Bumped when a variant's session is replaced by reading it again, or deleted. A commit reads it when it
        /// starts to run, after the commits queued before it, and drops its result when it changed meanwhile: so a
        /// commit already running on the old session is dropped rather than written over the new one, while one still
        /// queued runs on the new session.
        private var sessionGenerations: [String: Int] = [:]
        /// The variant last active in each room opened, by slug.
        private var lastVariant: [String: String] = [:]
        var openRoom: OpenRoom? {
            // A room opened again may have changed on disk, so its regions are measured again.
            didSet {
                roomRegions.removeAll()
                layoutRegions.removeAll()
                baseRegionMeasure?.task.cancel()
                baseRegionMeasure = nil
            }
        }
        private var variantsTask: Task<Void, Never>?

        // MARK: The active layout (`StudioModel+ActiveLayout`, decision 1641)

        /// Whether the layout shown is recorded at all: off until the app says the launch is the owner's own, so no
        /// screenshot or scripted launch writes the house (`StudioServices.recordsActiveLayout`).
        @ObservationIgnored var recordsActiveLayout = false
        /// The layout last shown.
        @ObservationIgnored var chosenLayout: CommitTarget?
        /// The layout shown and not yet recorded as its room's active one.
        @ObservationIgnored var unrecordedLayout: CommitTarget?
        @ObservationIgnored var layoutBeingRecorded: CommitTarget?
        @ObservationIgnored var activeLayoutTimer: Task<Void, Never>?
        @ObservationIgnored var activeLayoutRecord: Task<Void, Never>?
        /// `StudioModel.activeLayoutDelay`; a test shortens it.
        @ObservationIgnored var activeLayoutDelay = StudioModel.activeLayoutDelay

        /// The last commit queued; the next waits for it.
        private(set) var commits: Task<Void, Never>?
        /// The commits queued and not yet landed.
        @ObservationIgnored private(set) var queuedCommitCount = 0
        /// The last undo or redo queued behind other commits, planned when its turn comes (decision 330).
        @ObservationIgnored private var lastStepPress: StepPress?
        /// How many edits wait their turn for each layout, by key: a room-type undo ahead of them keeps the view where
        /// they land (decision 1537).
        @ObservationIgnored private var waitingEdits: [String: Int] = [:]
        /// The notice of a room-type undo that kept the view for edits waiting behind it, and how many of those edits
        /// have still to land: an edit applied clears the notice shown, but not this one (decision 1537).
        @ObservationIgnored private var heldNotice: HeldNotice?
        /// The drag in progress.
        @ObservationIgnored var drag: DragState?
        /// The layout `dragScene` was built from.
        @ObservationIgnored var dragSceneLayout: Layout?
        /// The scene's bounds when the drag began, kept for every rebuild during it, so the plan cannot rescale under
        /// the pointer.
        @ObservationIgnored var dragBounds: PlanScene.Size?
        /// The hard report of the released layout when the last live check was of an earlier one, shown until the
        /// drag's commit lands.
        var releaseReport: RuleReport?
        @ObservationIgnored var rebuildSchedule = SceneRebuildSchedule()
        /// The drags released whose commits have not landed, oldest first. When a drag ends without a move, or a
        /// release lands while a later one is still landing, the drawing falls back to the latest of these rather than
        /// to the session's layout (decision 262).
        @ObservationIgnored var pendingReleases: [PendingRelease] = []
        /// The token the next drag takes.
        @ObservationIgnored var nextDragToken = 0
        @ObservationIgnored var waitingRebuild: Task<Void, Never>?
        /// The canvas's drag gesture, identified by where it began in view points.
        @ObservationIgnored var canvasGesture = CanvasGestureState<Vec2>()
        /// Tests awaiting a drag's state (`waitForLiveCheck`, `waitForDragScene`), resumed when it holds.
        @ObservationIgnored var stateWaiters: [StateWaiter] = []

        struct StateWaiter {
            var id: UUID
            var condition: @MainActor (StudioModel) -> Bool
            var continuation: CheckedContinuation<Void, Never>
        }

        /// A drag: where it began, the last move the applier accepted or refused, and its live checker.
        struct DragState {
            /// Which drag this is, so its release, landing late, touches only its own drawing.
            var token: Int
            var key: String
            /// The item grabbed.
            var itemID: String
            /// The items the drag moves, each by the pointer's offset from `grab`: the grabbed item, or with several
            /// selected, `GroupMove.movers` of the selection (decision 621).
            var movers: [String]
            /// The layout the drag moves the items in: the one drawn when it began, which holds the last drag's move
            /// while that one's commit is still landing.
            var base: Layout
            /// The room point where the pointer went down.
            var grab: Vec2
            var checker: LiveChecker
            var listener: Task<Void, Never>
            var preview: Layout?
            /// The edits that made `preview` of `base`, which the release commits.
            var operations: [EditOperation] = []
            /// Whether Option is held: the item stands on the piece under the pointer (decision 1834).
            var standing = false
            /// The refusal of the last move tried, when it was refused.
            var refusal: RefusedEdit?
            var generation = 0
            /// The oldest generation whose check is shown: a commit landing mid-drag moves the drag onto a new base,
            /// and checks of the old one are refused.
            var minimumGeneration = 0
            /// The room point the pointer last moved to, so the drag can be moved again on a new base.
            var pointer: Vec2?

            init(
                token: Int, key: String, itemID: String, movers: [String], base: Layout, grab: Vec2,
                checker: LiveChecker, listener: Task<Void, Never>
            ) {
                self.token = token
                self.key = key
                self.itemID = itemID
                self.movers = movers
                self.base = base
                self.grab = grab
                self.checker = checker
                self.listener = listener
            }
        }

        /// A released drag whose commit has not landed: what it moved, and the drawing and hard report shown for it.
        struct PendingRelease {
            var token: Int
            var key: String
            /// One `move` per item the drag moved, to where it was released.
            var operations: [EditOperation]
            var layout: Layout
            var report: RuleReport
            var scene: PlanScene
        }

        var isDragging: Bool { draggedItemID != nil }

        /// The layouts Compare All's table was built from, by variant.
        @ObservationIgnored private(set) var comparisonLayouts: [String: Layout] = [:]
        /// The layouts a run saved while the table was being built, added to it once it is (decision 1648).
        @ObservationIgnored private var comparisonArrivals: [String] = []
        /// The pinned plans, by variant, with the rule each was drawn for.
        @ObservationIgnored private var pinnedScenes:
            [String: (rule: RuleID?, drawing: PlanPieces.Drawing, scene: PlanScene)] = [:]
        /// Bumped by each `enterCompareAll`, so a table built for an earlier entry is dropped.
        @ObservationIgnored private var comparisonGeneration = 0
        /// The table being built, canceled when the person leaves Compare All or chooses another room.
        @ObservationIgnored private var comparisonTask:
            Task<(table: ComparisonTable, layouts: [String: Layout]), Never>?

        /// The variant and layout the improvement was proposed for.
        @ObservationIgnored private var improvementBasis: (key: String, layout: Layout)?
        /// The search under way, canceled when the room, the variant or its layout changes.
        @ObservationIgnored private var improveTask: Task<Improvement?, Never>?
        /// The search Improve runs: `LayoutImprover.improve` with `ImproveOptions.standard`, about a second on
        /// `living-rect` in the app's release build. Tests put a stand-in here, so they exercise the model without a
        /// search, which a debug build runs far slower.
        typealias Improver = @Sendable (PreparedRoom, Layout, DesignProfile?) -> Improvement?
        @ObservationIgnored var improver: Improver = { room, layout, profile in
            LayoutImprover.improve(prepared: room, layout: layout, profile: profile, options: .standard)
        }
        /// The repair Repair… runs: `LayoutRepairer.repair`. Asynchronous, so a test's stand-in can hold it until an edit
        /// has landed without blocking a thread (decision 1506).
        typealias Repairer = @Sendable (PreparedRoom, Layout, DesignProfile?, RepairOptions) async -> RepairResult
        /// Reads where each piece stands in the house, by piece ID, called off the main actor; a test may watch it.
        @ObservationIgnored var placementReader: @Sendable (House) -> [String: [PiecePlacement]] = {
            PiecePlacements.read(house: $0).byPiece
        }
        @ObservationIgnored var repairer: Repairer = { room, layout, profile, options in
            LayoutRepairer.repair(layout, in: room, options: options, profile: profile)
        }
        /// The variant and layout the repair proposal was made for.
        @ObservationIgnored private var repairBasis: (key: String, layout: Layout)?

        /// The text scale the canvas's plans, edited and reference, are built at, from the canvas's fitted scale, so
        /// their text keeps about one size on screen (decision 420); 1 until the canvas is first measured.
        var canvasTextScale = PlanTextScale()
        /// The canvas's newest fitted scale while a choice for it waits: on the resize's debounce, under way, or for a
        /// drag to end.
        @ObservationIgnored var pendingCanvasScale: Double?
        /// The choice of text scale for `pendingCanvasScale`, debounced after the first.
        @ObservationIgnored var canvasTextScaleTask: Task<Void, Never>?
        /// Counts the choices started, so a choice clears `canvasTextScaleTask` only while it is still the newest.
        @ObservationIgnored var canvasTextScaleGeneration = 0
        /// The room and variants shown when the text scale was chosen (`shownPlanKeys`); it is chosen again for others.
        @ObservationIgnored var canvasTextScaleKeys: [String] = []
        /// How many text scales were adopted, for tests.
        @ObservationIgnored var canvasTextScaleAdoptions = 0
        /// Set by a screenshot's wait (`waitForFirstCanvasTextScale`) when a resize waits on the launch's drag, which
        /// never ends: the text scale is then chosen during the drag (decision 474). Never set by a person's drag.
        @ObservationIgnored var choosesCanvasTextScaleDuringDrag = false
        /// For tests: awaited after a choice is computed and before it is adopted.
        @ObservationIgnored var beforeAdoptingCanvasTextScale: (@MainActor () async -> Void)?

        /// The plans drawn on the canvas, by `slug/variant`, with the layout and report each was built from.
        @ObservationIgnored private var scenes: [String: CachedScene] = [:]
        /// The open room's own fitted regions, by room and options, and the regions grown for the layouts shown, by
        /// pane and with the layouts they were measured for (`fittedRegion(options:key:layouts:scenes:)`).
        @ObservationIgnored private var roomRegions: [String: (region: PlanScene.Rect, canvas: PlanScene.Rect)] = [:]
        @ObservationIgnored private var layoutRegions: [String: (layouts: [Layout], region: PlanScene.Rect)] = [:]
        /// The measure of `baseCanvasRegion` under way off the main actor, with the variants and layouts it is for.
        @ObservationIgnored private var baseRegionMeasure: (key: String, layouts: [Layout], task: Task<Void, Never>)?
        /// Counts the base regions measured off the main actor, so the canvas reads `baseCanvasRegion` again when one
        /// lands (decision 475).
        private(set) var baseCanvasRegionVersion = 0

        struct CachedScene {
            var layout: Layout
            var report: RuleReport
            var scene: PlanScene
            /// The piece outlines and names it was drawn with (decisions 426 and 1886).
            var drawing: PlanPieces.Drawing
        }

        /// The window's title (ruling 11, decision 413): the selected room's name, or the house's with no room or in the
        /// import mode.
        var windowTitle: String {
            guard mode != .importing, let slug = selectedRoom, let entry = rooms.first(where: { $0.id == slug }) else {
                return houseName
            }
            return entry.name
        }

        /// The window's subtitle: the house and the room's size, when the title is the room.
        var windowSubtitle: String? {
            guard mode != .importing, let open = openRoom, open.slug == selectedRoom else { return nil }
            return WindowSubtitle.text(house: houseName, room: open.room.room)
        }

        struct OpenRoom {
            var slug: String
            var store: ProjectStore
            var room: PreparedRoom
        }

        // MARK: Import (`StudioModel+Import`)

        /// The house's import records, newest first.
        var imports: [ImportRecord] = []
        /// A line for each import record that could not be read.
        var importProblems: [HouseFileProblem] = []
        /// The record shown in the import mode, with its selected room; `nil` when a house room is annotated.
        var importReview: ImportReview?
        /// The import the FILL IN list shown was reached from, which Back to Import opens again (decision 2061).
        var importReturn: ImportReturn?
        /// The furniture of the MagicPlan import shown, as owned pieces (decision 577).
        var importFurniture: ImportFurniture?
        /// The furniture read `openImport` started (decision 582).
        @ObservationIgnored var importFurnitureRead: Task<Void, Never>?
        /// The automatic matches of the import shown to house rooms it can update (decision 1041).
        var updateMatches: [RoomUpdateMatch] = []
        /// The house's rooms imported from MagicPlan, which "Update a Room…" offers (decision 1041).
        var updatableRooms: [UpdatableRoom] = []
        /// What the import shown says of closets, and which are checked (decision 1325).
        var foundClosets = FoundClosets()
        /// The Add as New Room… sheet's fields as it opens; `nil` when the sheet is down.
        var addRoomForm: AddRoomForm?
        /// Attach as a Closet to…'s question about the built-ins in a found closet's plan (decision 1815); `nil` when its sheet is
        /// down.
        var foundClosetRequest: FoundClosetRequest?
        /// Attach to a Room as a Closet…'s question (decision 1323); `nil` when its sheet is down.
        var closetAttachRequest: ClosetAttachRequest?
        /// Add a Closet… or Change…, over the open room or the checklist's (decision 1440); `nil` when its sheet is down.
        var closetSheet: ClosetSheetState?
        /// Add a Built-In… or a built-in's Change… (decision 1733); `nil` when its sheet is down.
        var builtInSheet: BuiltInSheetState?
        /// The room update under review, its sheet up (decision 1048).
        var roomUpdate: RoomUpdateSheetState?
        /// Why each room has no stored plan to find built-ins in, by its slug (decision 1376), as last read.
        var builtInsProblems: [String: String] = [:]
        /// The rooms `builtInsProblems` was read for: one that is not here yet has no answer.
        var builtInsAnswered: Set<String> = []
        /// The reading of `builtInsProblems` under way off the main actor, which a later one replaces.
        @ObservationIgnored var builtInsTask: Task<Void, Never>?
        /// Counts those readings, so what an earlier one found is dropped.
        @ObservationIgnored var builtInsReading = 0
        /// The review being read off the main actor, which a newer choice cancels.
        @ObservationIgnored var roomUpdateTask: Task<Void, Never>?
        /// The house room whose checklist the import mode shows.
        var annotation: AnnotationState?
        /// Whether an import is being read.
        var isReadingImport = false
        /// Whether an answer is being written; the editors are off meanwhile, so a second answer is never built on the
        /// room the first is replacing (the review's I5).
        var isAnswering = false
        /// Runs after an answer is written and before the checklist is read again: tests change the mode or the room
        /// here, to show the stale result is dropped.
        @ObservationIgnored var afterAnswerWritten: (@MainActor () async -> Void)?
        /// The room selected when the import mode was entered, which `endImport` returns to when no room was annotated.
        @ObservationIgnored var importEntryRoom: String?

        // MARK: Pieces (`StudioModel+Pieces`)

        /// The kind waiting for a click on the plan, after Add Item chose a mounted kind (decision 314); Escape, a
        /// drag, Compare All, a sheet or another room or layout clears it.
        var pendingMountedKind: FurnitureKind?

        /// How many times every room was read again, which the tests read.
        @ObservationIgnored var roomsReloadCount = 0
        /// The house's catalog, read when the house opens and after each change.
        var pieces: [Piece] = []
        /// Where each piece is placed, by piece ID: read off the main actor when the house opens; after a `setPiece`
        /// only the room edited is read again.
        var piecePlacements: [String: [PiecePlacement]] = [:]
        var piecesFilter: PiecesFilter = .all
        /// What is typed in the search field over the pieces; blank shows them all (decision 1416).
        var pieceSearch = ""
        /// The piece sheet; `nil` when it is down.
        var pieceSheet: PieceSheetState?
        /// The piece whose deletion the confirmation asks about; `nil` when it is down (decision 660).
        var pendingPieceDeletion: String?
        /// Whether this Mac's product catalog has the model of the piece asked about (decision 2013).
        var pieceDeletionHasSavedModel = false
        /// Whether a piece is being deleted: its layouts cleared, then its entry and models removed.
        var isDeletingPiece = false
        /// The room Delete Room… asked about, with its confirmation's words (decision 722); `nil` when none is.
        var pendingRoomDeletion: RoomDeletionRequest?
        /// A room is being taken out of the house (decision 720).
        var isDeletingRoom = false
        /// Moves a deleted room's package to the Trash. `nil` refuses every deletion until the app sets the live
        /// `SystemTrash`; tests set a `StandInTrash` (decision 720).
        @ObservationIgnored var roomTrash: (any Trashing)?
        /// Each piece's model check, run off the main actor when the house opens and after each attach.
        var modelChecks: [String: Result<PieceModelCheck, PieceModelError>] = [:]
        /// The piece extraction the app gave, or `nil` (tests, and no models linked).
        @ObservationIgnored let pieceExtractor: (any PieceExtracting)?
        @ObservationIgnored var modelCheckCache: [String: ModelCheckEntry] = [:]
        @ObservationIgnored var placementsTask: Task<Void, Never>?
        /// The rooms whose placements wait to be read again, so several changes to one room read it once (decision 2036).
        @ObservationIgnored var roomsAwaitingPlacements: Set<String> = []
        @ObservationIgnored var modelChecksTask: Task<Void, Never>?
        /// The Read Description call running for the piece sheet, which closing the sheet cancels.
        @ObservationIgnored var extractionTask: Task<Result<PieceFormProposal, PieceExtractionError>, Never>?
        /// Each piece's plan outline and name, by piece ID, which the canvas, Compare All and the strip draw in the
        /// blueprint look (decisions 426 and 1886); read with the catalog.
        var pieceDrawing = PlanPieces.Drawing()

        // MARK: The designer conversation (`StudioModel+Conversation`, decision 1214)

        /// What reads a request; `nil` (tests, a launch from the command line with no `--conversation-script`) leaves the
        /// window without the pane.
        @ObservationIgnored var editParser: (any EditParsing)?
        /// The model the owner chose in Settings, in the app's defaults on a plain launch; none otherwise.
        @ObservationIgnored var editParserSetting = EditParserSetting.none
        /// The transcript, for this launch and house (decision 1213).
        var conversation = Conversation()
        /// The field's text, sent only by Return or Send.
        var requestDraft = ""
        /// Bumped by Designer > Ask the Designer, on which the field takes the focus.
        var requestFocusCount = 0
        /// Raised to give the edited plan the keyboard (`StudioModel+Accessibility`, decision 1702).
        var canvasFocusCount = 0
        /// Whether the last raise followed a click or a drop on the plan, which needs no ring (decision 1702).
        var canvasFocusIsByPointer = false
        /// Whether Products has the plan's place in a narrow window (decision 2125); the canvas sets it.
        var isPlanHidden = false
        /// The last camera move asked of the 3D view (`Room3DCameraControl`, decision 1710).
        var room3DCameraRequest: Room3DCameraRequest?
        /// Whether the field had the focus when the request being read was sent, so it gets it back with the answer.
        @ObservationIgnored var requestHadFocus = false
        /// The request being read, as typed, and its task.
        var askingWords: String?
        var askTask: Task<Void, Never>?
        /// Whether the transcript is drawn above the field; a new answer turns it back on.
        var showsTranscript = true
        /// The room and layout each turn was asked about, by the turn's ID.
        var conversationTargets: [UUID: CommitTarget] = [:]
        /// The room as it was when each turn's proposals were made, by the turn's ID.
        var conversationRooms: [UUID: Room] = [:]
        /// The proposals kept, discarded, being imported or whose layout was deleted, by ID.
        var settledProposals: [UUID: ProposalState] = [:]
        /// The proposal drawn in the reference's place. `referenceVariant` keeps its value meanwhile, so it is back once
        /// this is `nil`.
        var shownProposal: EditProposal?
        @ObservationIgnored private var proposalSceneCache: (id: UUID, scene: CachedScene)?

        // MARK: Pieces' styles (`StudioModel+PieceStyles`, decisions 1060 to 1069)

        /// What judges a piece's style; `nil` (tests, screenshots, a launch from the command line) judges nothing.
        @ObservationIgnored var pieceStyleJudge: (any PieceStyleJudging)?
        /// The model the owner chose for the judge, in the app's defaults on a plain launch; none otherwise, so nothing
        /// judges on its own (decisions 1069 and 1076).
        @ObservationIgnored var pieceStyleJudgeSetting = PieceStyleJudgeSetting.none
        /// The judge's chosen model, read again when the setting changes here, so the views redraw.
        var chosenStyleJudgeModel: String?
        /// The pieces being judged now, by ID.
        var judgingPieceIDs: Set<String> = []
        /// The last judging's words for a piece, by ID: a failure or a refusal; cleared when it is judged.
        var pieceStyleNotes: [String: String] = [:]
        /// The judging calls running, which waiting for in tests and screenshots ends.
        @ObservationIgnored var styleJudgingTasks: [Task<Void, Never>] = []
        /// Draws a model-only piece for the judge: `ModelPreview`'s picture; tests set a made-up file.
        @ObservationIgnored var styleRenderer: PieceStyleJudgingPass.Renderer = { piece, model in
            await StudioModel.renderForJudging(piece, model: model)
        }
        /// Judge Styles of All Pieces…'s question, which shows while it is set (`StudioModel+JudgeAllStyles`, decision
        /// 1396).
        var judgeAllStylesQuestion: JudgeAllStylesQuestion?
        /// Its run, shown under PIECES while it runs and as a summary after, until dismissed.
        var judgeAllStyles: JudgeAllStylesRun?
        @ObservationIgnored var judgeAllStylesTask: Task<Void, Never>?
        /// The room's style from its pieces, cached by layout and catalog.
        @ObservationIgnored var piecesStyleCache:
            (layout: Layout, pieces: [Piece], profiles: [String: Int], blend: PieceStyleBlend)?

        // MARK: Placing pieces (`StudioModel+PlacePieces`, decisions 490 to 494)

        /// The piece a drag from the sidebar carries, set when the drag begins; the canvas reads it while the pointer
        /// is over the plan, since a drag's data cannot be read until the drop.
        var draggedPieceID: String?
        /// What the canvas shows for the piece dragged over it, at the room point under the pointer.
        var pieceDropHover: PieceDropHover?
        /// What the drag under way with Option held stands its item on, or why it cannot (decision 1834).
        var standingHover: StandingHover?
        /// The rectangle a drag from empty floor is drawing, and the layout it selects in (decision 1862).
        var selectionRectangle: SelectionRectangle?
        @ObservationIgnored var selectionRectangleKey: String?
        /// Add to Room's search under way, which the canvas shows with Cancel; `nil` when none is (decision 496).
        var findingRoom: FindingRoom?
        @ObservationIgnored var findRoomTask: Task<PiecePlacing.Found, Never>?
        /// Raised by each search and each cancel, so a search's result lands only for the search still under way.
        @ObservationIgnored var findRoomGeneration = 0
        /// Runs after Add to Room's search returns and before its result is applied: tests make an edit or choose
        /// another room here, to show the result is judged against what the window then holds.
        @ObservationIgnored var afterRoomFound: (@MainActor () async -> Void)?

        // MARK: Capture import (`StudioModel+Capture`)

        /// The capture sheet; `nil` when it is down (decision 427).
        var captureSheet: CaptureSheetState?
        /// What builds models from photos: `nil` until the app's launch sets the live one or `--capture-processor`'s
        /// stand-in, so no test runs photogrammetry by forgetting to set one (decision 428).
        @ObservationIgnored var captureProcessor: (any CaptureProcessing)?
        /// The processing under way, which Cancel, the window's close and the quit cancel; one at a time.
        @ObservationIgnored var captureTask: Task<Result<CaptureOutputs, CaptureProcessingError>, Never>?
        /// What takes the processing's result and moves the sheet on; `captureTask` is cleared when it ends.
        @ObservationIgnored var captureWatcher: Task<Void, Never>?
        @ObservationIgnored var capturePlacingTask: Task<Void, Never>?
        @ObservationIgnored var capturePreviewTask: Task<Void, Never>?
        /// The working model loaded for the preview.
        @ObservationIgnored var capturePreview: ModelPreview?
        /// A listing's model before its finishes, drawn small beside the finished one (decision 547).
        @ObservationIgnored var captureBeforePreview: ModelPreview?
        /// The piece sheet's drawing of its model, the pending one or the piece's (decision 682).
        var pieceSheetPreview: PieceSheetPreview?
        @ObservationIgnored var pieceSheetPreviewTask: Task<Void, Never>?
        /// The wall art crop's photos drawn for the piece sheet, off the main actor (decision 1198).
        var pieceSheetArtImages: ArtImages?
        @ObservationIgnored var pieceSheetArtImagesTask: Task<Void, Never>?
        /// A photo read again for the piece sheet after a capture set it aside (decision 1199).
        @ObservationIgnored var artResumeTask: Task<Void, Never>?
        /// Retexture with Tripo…, shown in place of the placing step or a piece's sheet (decision 568).
        var retexture: RetextureState?
        @ObservationIgnored var retextureTask: Task<Void, Never>?
        @ObservationIgnored var retextureJob: RetextureJob?
        /// Retextures dismissed while a step ran, by their state's ID: each ends, then removes its work folder
        /// (decision 1610).
        @ObservationIgnored var endingRetextures: [UUID: Task<Void, Never>] = [:]
        /// A pending model being attached to the piece just saved.
        @ObservationIgnored var pendingAttach: Task<Void, Never>?
        @ObservationIgnored var savedModelLookup: Task<Void, Never>?
        /// Why a piece's model was not attached, or attached without its full-detail model, by piece ID: shown in the
        /// piece's sheet until a model is attached again (decision 835).
        var attachProblems: [String: String] = [:]
        /// A captured model that did not attach, or not whole, by piece, kept in its work folder for Try Again (decision
        /// 1852).
        var attachRetries: [String: PendingModel] = [:]

        // MARK: Add from Product Page (`StudioModel+Listing`)

        /// Every import from a product page under way or stopped, newest first (decision 610).
        var listingRows: [ListingRow] = []
        /// The row whose sheet is up; `nil` when none is.
        var openListingRowID: UUID?
        /// The address sheet; `nil` when it is down.
        var listingAddress: ListingAddressState?
        /// New Piece from a Photo…'s sheet; `nil` when it is down (decision 2103).
        var photoPiece: PhotoPieceState?
        /// A rug's photo being stored for its piece sheet, for tests and screenshots to wait for.
        @ObservationIgnored var rugPhotoTask: Task<Void, Never>?
        /// The import row highlighted once its sheet has shrunk into it (decision 700); `nil` when none is.
        var highlightedImportRowID: UUID?
        /// Draws a sheet shrinking into its row: set by the window, `nil` in tests, where the row is highlighted at once.
        @ObservationIgnored var importSheetShrinker: (any ImportSheetShrinking)?
        @ObservationIgnored var importHighlightTask: Task<Void, Never>?
        /// The services a listing uses: `nil` until the app's launch sets the live ones or `--listing-script`'s
        /// scripted ones, so no test reaches a real page, download or generation by forgetting to set them.
        @ObservationIgnored var listingServices: ListingServices?
        /// The loader the finish sheet reads a paint color's page with when it is not the listing services' own:
        /// `--paint-page`'s saved page (decision 838).
        @ObservationIgnored var paintPageLoader: (any ProductPageLoading)?
        /// What downloads a surface page's swatch candidates when it is not the listing services' own transport:
        /// `nil` until the app or a test sets one, so no test reaches the network (decision 1189).
        @ObservationIgnored var swatchTransport: (any HTTPTransport)?
        /// What decodes a swatch and encodes a tile's unit: ImageIO in the app, the stand-in coder in tests.
        @ObservationIgnored var swatchCoder: any SwatchImageCoding = SwatchImageCoder()
        /// The folder the current surface read's candidates are kept in, removed when the read is discarded or
        /// replaced (`discardSurfaceRead()`); `nil` when no read keeps one.
        @ObservationIgnored var surfaceReadFolder: URL?
        /// A launch's read of a surface page into the finish sheet's tile area, while the screenshot waits for it
        /// (`--surface-page`, `--use-sent-page`; decision 1192); `nil` for every other launch and in the app.
        @ObservationIgnored var launchTileRead: LaunchTileRead?
        /// What reads a Nix reading's image for the finish sheet (decision 859): Vision in the app, `--nix-reading`'s
        /// stand-in in a scripted launch, `nil` in tests unless one sets it, when the image's swatch is sampled.
        @ObservationIgnored var scanTextReader: (any ScanTextReading)?
        /// Each row's job, services and step under way, which Cancel, the window's close and the quit cancel.
        @ObservationIgnored var listingJobs: [UUID: ListingJob] = [:]
        @ObservationIgnored var listingRowServices: [UUID: ListingServices] = [:]
        @ObservationIgnored var listingTasks: [UUID: Task<Void, Never>] = [:]
        @ObservationIgnored var listingTaskSerials: [UUID: Int] = [:]
        @ObservationIgnored var listingTaskSerial = 0
        /// The latest reading of the month's spend and cap for an opened offer (decision 1820).
        @ObservationIgnored var listingMonthTask: Task<Void, Never>?
        /// The owner's consent to each confirmed generation, kept while it waits in line (decision 611).
        @ObservationIgnored var listingConsents: [UUID: GenerationConsent] = [:]
        @ObservationIgnored var generationLine = GenerationLine<UUID>()
        /// The line paid photo edits wait in, by import: one at a time, since Tripo refuses a second (decision 1341).
        @ObservationIgnored var photoEditLine = GenerationLine<UUID>(limit: 1)
        /// The tasks of the paid edits being downloaded, so two imports never download one at once (decision 1791).
        @ObservationIgnored var fetchingEdits: Set<String> = []
        /// The pages Import All reads, at most three at a time, the rest waiting their turn (decision 1231).
        @ObservationIgnored var pageReadLine = GenerationLine<UUID>(limit: GenerationLine<UUID>.pageLimit)
        /// Rows stopped while a generation or retexture runs, which end when the cancel reaches their task.
        @ObservationIgnored var listingStopping: Set<UUID> = []

        // MARK: Instructions for a generation's photo (`StudioModel+GenerationPrompt`, decision 1335)

        /// Each row's words for its photos, and the chosen photo's preparation.
        var listingPrompts: [UUID: ListingPrompt] = [:]
        /// The last notice of an import's charge, which another charge of the same import adds to (decision 1339).
        var listingChargeNotice: (row: UUID, message: String)?
        @ObservationIgnored var listingPromptWork: [UUID: ListingPromptWork] = [:]
        @ObservationIgnored var listingPreparationSerial = 0
        /// How long a photo stays chosen before a model is asked about it; tests wait for nothing.
        @ObservationIgnored let listingSuggestionDelay: Duration
        /// How long a prepared image is in view before Generate can send it; tests wait for nothing.
        @ObservationIgnored let listingSeenDelay: Duration
        @ObservationIgnored var listingPromptTaskSerial = 0
        /// The model that reads photo instructions, in the app's defaults on a plain launch; none otherwise, so no test
        /// or scripted launch asks a model on its own (decision 1333).
        @ObservationIgnored var photoInstructionSetting = PhotoInstructionSetting.none

        // MARK: Send to Drawing Room's waiting list (`StudioModel+WaitingListings`)

        /// The pages Send to Drawing Room captured, newest first (decision 506), as summaries (decision 509).
        var waitingListings: [WaitingListing] = []
        /// How many waiting files did not read and were set aside (decision 510).
        var unreadableWaitingCount = 0
        /// The store they are read through, off the main actor; `nil` until the launch starts it, so no test reads an
        /// inbox by accident.
        @ObservationIgnored var waitingStore: WaitingListingStore?
        /// The waiting list's work in order: refreshes and removals, each awaiting the one before (decision 509).
        @ObservationIgnored var waitingWork: Task<Void, Never>?
        /// Whether a refresh is queued and not yet started, so further requests join it.
        @ObservationIgnored var waitingRefreshQueued = false
        /// Waiting products removed whose removal has not finished, kept out of any refresh published meanwhile.
        @ObservationIgnored var waitingRemovals: Set<UUID> = []
        /// The watcher on the queue's inbox while the app runs (decision 502).
        @ObservationIgnored var inboxWatcher: ListingInboxWatcher?
        /// The clock the waiting list's "Sent …" reads: `--now`'s under a launch that gives it.
        @ObservationIgnored var waitingListingsClock: @Sendable () -> Date = { Date() }

        /// The piece picker; `nil` when it is down (`StudioModel+PiecePicker`).
        var piecePicker: PiecePickerState?
        /// The checks the picker runs: `PieceFit.check` with its standard options; tests pass a stand-in.
        @ObservationIgnored var pieceFitChecker: PieceFitChecker = { piece, layout, variant, room, profile, preferred in
            PieceFit.check(
                piece, in: layout, variant: variant, room: room, profile: profile, preferring: preferred)
        }
        @ObservationIgnored var pickerTask: Task<Void, Never>?
        @ObservationIgnored var pickerGeneration = 0
        @ObservationIgnored var pieceFitCache: [String: CachedCell] = [:]

        // MARK: Suggestions (`StudioModel+Suggestions`, decisions 872 and 873)

        /// The suggestion index's store; `nil` until the app sets it, so no test reads the owner's index.
        @ObservationIgnored var suggestionStore: SuggestionStore?
        /// The Suggest… sheet; `nil` when it is down.
        var suggestionSheet: SuggestionSheetState?
        @ObservationIgnored var suggestionTask: Task<Void, Never>?
        @ObservationIgnored var suggestionGeneration = 0
        // MARK: Products (`StudioModel+Products`, decision 1231)

        /// Products' state; non-nil exactly while `mode == .products`.
        var products: ProductsState?
        @ObservationIgnored var productsTask: Task<Void, Never>?
        @ObservationIgnored var productsGeneration = 0
        /// The owner's choices in Suggest… and Products not written yet, oldest first, and the last one's write
        /// (`StudioModel+ProductChoices`, decision 1761).
        @ObservationIgnored var pendingChoices: [PendingChoice] = []
        @ObservationIgnored var choicesTask: Task<Void, Never>?
        @ObservationIgnored var lastChoiceID = 0
        /// The index's products as last decoded, for Products' builds and the cards' alike; dropped once Products is
        /// closed and no card waits.
        @ObservationIgnored let productCache = SuggestionProductCache()
        /// How a build waits `productsEditDelay`; tests bind a `GatedClock`'s.
        @ObservationIgnored var productsEditSleep: @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        }

        /// Pieces saved from a suggestion's import, waiting for Use for….
        var savedSuggestions: [SavedSuggestion] = []
        /// Read Size from Page's reads under way or failed, by product ID (decision 982).
        var sizeReads: [String: SuggestionSizeRead] = [:]
        @ObservationIgnored var sizeReadTasks: [String: Task<Void, Never>] = [:]
        /// The latest read of each product, by serial, so one canceled earlier leaves the newer one's state alone.
        @ObservationIgnored var sizeReadSerials: [String: Int] = [:]
        @ObservationIgnored var sizeReadSerial = 0
        /// The products whose size read failed this launch, by ID, which a read on its own skips (decision 1130).
        @ObservationIgnored var sizeReadFailures: Set<String> = []
        /// Whether Suggest… and Products read sizes from pages on their own (decisions 1130 and 1232): off until a
        /// plain launch reads the owner's setting, so no test or command-line launch reads a page it was not told to.
        var autoReadsSizes = false
        /// Where the setting is kept: the app's defaults on a plain launch, `nil` otherwise.
        @ObservationIgnored var autoSizeReadSetting: SuggestionAutoSizeReadSetting?
        /// Whether a run of reads on its own is under way over the open sheet or Products, for the sheet's line and
        /// Products' rows (decision 1232).
        var isAutoReadingSizes = false
        /// The open sheet's or Products' run, its read under way and what this opening has considered
        /// (`StudioModel+AutoSizeRead`).
        @ObservationIgnored var autoSizeRead = AutoSizeReadState()
        /// Each host's `robots.txt`, kept for the launch (decision 1131).
        @ObservationIgnored let sizeReadRobots = SuggestionRobotsCache()
        /// The pause between pages; tests bind a `GatedClock`'s.
        @ObservationIgnored var autoSizeReadSleep: @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        }
        /// What each Suggest… sheet's thumbnails load through (decisions 1012 and 1021): over `PluginServices`' network in
        /// the app, a stand-in drawing made-up images under `--suggestion-script`; `nil` loads none, as in tests.
        @ObservationIgnored var thumbnailBinding: SuggestionThumbnailBinding?
        /// The thumbnails decoded this session, in memory only (decision 1013).
        @ObservationIgnored let suggestionThumbnails = SuggestionThumbnailCache()
        /// The thumbnails of PIECES' saved-suggestion rows, in memory only, apart from Suggest…'s so closing the sheet
        /// does not cancel theirs (decision 1032).
        @ObservationIgnored let savedSuggestionThumbnails = SuggestionThumbnailCache()

        // MARK: Taste (`StudioModel+Taste`, decision 1246)

        /// Where the owner's choices are recorded; `nil`, until the app's launch sets it, records nothing.
        @ObservationIgnored var taste: (any TasteRecording)?
        /// Why the last write that failed did.
        var tasteProblem: String?
        @ObservationIgnored var tasteState = TasteState()
        /// Each layout's rating as shown (decision 1247): read when the house opens and after every change, and holding
        /// a change being written meanwhile.
        var ratings = TasteRatings()
        /// The thumbs given to pieces in the headset (decision 2121).
        var thumbs = TasteThumbs()
        /// Whether the rating's note has focus. It is apart from `isEditingText`, which the selected item's fields
        /// clear as focus leaves them, so moving between the two never reads as no text being edited.
        var isEditingNote = false
        /// The rating note typed and not yet saved, with the layout it is for, so a quit can save it (decision 1482).
        @ObservationIgnored var ratingNoteDraft: (layout: String, text: String)?

        // MARK: Designer runs (`StudioModel+Designer`)

        /// The services' designer, critic and ledger tally, or `nil` (tests, and no models linked; decision 376).
        @ObservationIgnored let designer: (any DesignCalling)?
        @ObservationIgnored let critic: (any CritiqueCalling)?
        @ObservationIgnored let calls: (any CallLedgerReading)?
        /// The designer or critique run, under way or finished, whose cards the strip shows.
        var designRun: DesignRunState? {
            didSet {
                // Products still being summed up for a run dismissed or replaced are dropped (decision 1234).
                if oldValue?.id != designRun?.id { dropCardProducts() }
            }
        }
        /// Builds the saved cards' products one after another; `nil` when none is waiting (decision 1234).
        @ObservationIgnored var cardProductsTask: Task<Void, Never>?
        /// The saved cards whose products are still to be built, in the order saved.
        @ObservationIgnored var cardProductsQueue: [(cardID: Int, variant: String)] = []
        /// The card whose products are being built; `nil` once a change to its layout or its deletion made that build
        /// out of date.
        @ObservationIgnored var cardProductsBuilding: Int?
        /// The layout and the room that card's products are being built from, once read.
        @ObservationIgnored var cardProductsSource: ProductsSource?
        /// Where the sheets' Consider box is remembered: the app's defaults, but `nil` in a test and under
        /// `--screenshot`, and then the box opens on and nothing is written (decision 1272).
        @ObservationIgnored var appearanceDefaults: UserDefaults?
        /// Where the window's small settings are kept, such as the piece sheet's unit: the launch's (decision 1780).
        @ObservationIgnored var settings: UserDefaults = .standard
        var designerSheet: DesignerSheetState?
        /// The brief last written in the Designer sheet for each room, by slug, until the app quits (decision 1649).
        @ObservationIgnored var designBriefs: [String: String] = [:]
        /// The brief written in the Critique sheet for each room and not yet in a run's record, until the app quits
        /// (decision 1824).
        @ObservationIgnored var critiqueBriefs: [String: String] = [:]
        /// Each room's interview, by slug, until its brief is used or the app quits (decision 2153).
        var interviews: [String: InterviewState] = [:]
        /// The models' interviewer; `nil` offers no interview.
        @ObservationIgnored var interviewer: (any InterviewAsking)?
        /// The photos the interview's questions about looks show, in memory only (decision 2155).
        @ObservationIgnored let interviewThumbnails = SuggestionThumbnailCache(capacity: 60, pixelSize: 320)
        var critiqueSheet: CritiqueSheetState?
        var showsCritiqueResult = false
        var showsModelCalls = false
        /// Settings' Generation pane shown as a sheet, for `--generation-settings`.
        var showsGenerationSettings = false
        /// Settings' Accounts pane shown as a sheet, for `--account-settings` (decision 1181).
        var showsAccountSettings = false
        /// Settings' Taste tab shown as a sheet, for `--taste-pane` (decision 1251).
        var showsTaste = false
        /// The Taste tab's state, the one Settings shows; `nil` until the app sets it.
        @ObservationIgnored var tasteProvider: (@MainActor () -> TasteModel)?
        /// Settings' Catalogs pane shown as a sheet, for `--catalogs-pane` (decision 954).
        var showsCatalogs = false
        /// Makes the Catalogs pane's state over this launch's data directory and live parts, once, when first needed
        /// (decision 958); `nil` until the app sets it.
        @ObservationIgnored var catalogsProvider: (@MainActor () -> CatalogsModel)?
        /// The pane's state once made.
        @ObservationIgnored private(set) var catalogsModel: CatalogsModel?
        /// The installed sources as last read, so a view never reads them from disk (decision 958); `nil` until asked
        /// for or after the plugins changed.
        @ObservationIgnored private var sourceRegistryCache: SourceRegistry?
        /// Counts the times the plugins changed, so a view that words a source's credit reads again.
        private(set) var sourceRegistryVersion = 0

        /// The Catalogs pane's state, made on first use.
        func catalogs() -> CatalogsModel? {
            if let catalogsModel { return catalogsModel }
            guard let made = catalogsProvider?() else { return nil }
            made.onChange = { [weak self] in self?.invalidateSourceRegistry() }
            catalogsModel = made
            return made
        }

        /// The installed sources, read from disk once until the plugins change.
        func sourceRegistry() -> SourceRegistry {
            if let sourceRegistryCache { return sourceRegistryCache }
            let loaded = suggestionStore.map { SourceRegistry.loadInstalled(store: $0) } ?? SourceRegistry(sources: [])
            sourceRegistryCache = loaded
            return loaded
        }

        func invalidateSourceRegistry() {
            sourceRegistryCache = nil
            sourceRegistryVersion += 1
            productsCatalogsChanged()
            // A larger photo on screen is asked for again, under the terms as they now are (decision 1540).
            suggestionThumbnails.enlarged?.askAgain()
            savedSuggestionThumbnails.enlarged?.askAgain()
        }
        /// The ledger's tally as last read, or why it could not be read; `nil` before the first read.
        var callTally: Result<CallTally, CallTallyError>?
        /// The run's job, which `stopRun` cancels, and the task applying its events, which a stop leaves to drain.
        @ObservationIgnored var runJob: Task<DesignRunRecord, Never>?
        @ObservationIgnored var runTask: Task<Void, Never>?
        /// The clock and time zone a run names its layouts by; `--now` and tests set the clock.
        @ObservationIgnored var designClock: @Sendable () -> Date = { Date() }
        /// The clock an import record is dated by: `--now` pins it, so a screenshot's review title stays the same
        /// (decision 1048).
        @ObservationIgnored var importClock: @Sendable () -> Date = { Date() }
        @ObservationIgnored var designTimeZone: TimeZone = .current
        /// Where a confirmed quit stands, so the question is asked once (decision 381).
        @ObservationIgnored var quitStop = QuitStop.none
        /// Whether a quit has begun: no paid work and no model call starts from then on. Only one that gave up waiting
        /// for a write into the house is taken back (`finishHouseWrites(bound:clock:)`).
        var isStoppingToQuit: Bool { quitStop != .none }
        /// A quit gave up waiting for a write into the house that is still under way, so the next one does not wait
        /// (decision 1565).
        @ObservationIgnored var quitsWithoutWaiting = false
        /// The models being copied into the house for a piece.
        /// Observed, so the menu items it turns off come back on (decision 1935).
        var attachesUnderWay = 0
        /// The newest of them for each piece, which ends after the piece's earlier ones (decision 2012).
        var attaches: [String: (token: UUID, task: Task<Void, Never>)] = [:]
        /// The images being stored for a rug on the plan, up to the piece that takes each.
        var rugImagesUnderWay = 0
        /// The house is being copied into another folder (`moveHouse(to:)`).
        @ObservationIgnored var isCopyingHouse = false

        // MARK: Sending to Vision Pro (`StudioModel+Vision`)

        /// The Send sheet; `nil` when it is down.
        var sendState: SendState?
        /// Whether the system's device picker is up, from the Send sheet's Choose Vision Pro….
        var showsDevicePicker = false
        /// The file Quick Look shows on the Mac; `nil` when its panel is down.
        var quickLookURL: URL?
        /// Where the Send sheet's toggles are remembered: memory alone unless the app's launch hands it the app's
        /// defaults (decision 399).
        @ObservationIgnored var sendOptions = SendOptionMemory()
        /// Makes the sender on the first send: a stand-in that refuses every send, unless the app's launch sets
        /// `LiveSpatialPreview` or `--spatial-preview`'s stand-in, so no test reaches a headset by forgetting to set one
        /// (decisions 393 and 399).
        @ObservationIgnored var makeSpatialSender: @MainActor () -> any SpatialPreviewSending = {
            StandInSpatialPreview(.failing)
        }
        /// Whether Choose Vision Pro… presents the system's picker: set when the sender is made, and observed, so the
        /// Send sheet hosts the picker as soon as the live sender exists, whatever else changes after.
        var usesSystemPicker = false
        /// The sender, once the first send has made it.
        @ObservationIgnored var spatialSenderIfMade: (any SpatialPreviewSending)?
        /// The last file written for a send, which Choose Vision Pro… sends again.
        @ObservationIgnored var lastSendPayload: SendPayload?
        /// The Vision Pro the app remembers, which Layout > Forget Vision Pro forgets; `nil` in tests unless set and
        /// under `--spatial-preview` (decision 401).
        @ObservationIgnored var rememberedVisionPro: RememberedVisionPro? {
            didSet { refreshRememberedVisionPro() }
        }
        /// Whether a Vision Pro is remembered, which enables Forget Vision Pro.
        var remembersVisionPro = false

        // MARK: The anchored session (`StudioModel+Anchored`, decision 526)

        /// The anchored session on, which the toolbar names; `nil` when none is.
        var anchoredSession: AnchoredSessionInfo?
        /// Makes the anchored viewer on first use: a stand-in that refuses, unless the app's launch sets the live one or
        /// `--anchored-viewer`'s stand-in, so no test reaches a headset by forgetting to set one.
        @ObservationIgnored var makeAnchoredViewer: @MainActor () -> any AnchoredViewerSending = {
            StandInAnchoredViewer(.failing)
        }
        /// The changes asked for in the headset (`StudioModel+SpokenChanges`, decision 2113).
        var spoken = SpokenChanges()
        @ObservationIgnored var spokenSceneCache: CachedScene?
        /// What is said of them goes in order.
        @ObservationIgnored var spokenSaying: Task<Void, Never>?
        /// Compares products' looks with the owner's words; nil matches on text alone.
        @ObservationIgnored var lookMatcher: (any LookMatching)?
        /// How long a headset whose connection dropped is looked for, and how often.
        @ObservationIgnored var spokenSearchLimit: Duration = .seconds(600)
        @ObservationIgnored var spokenSearchPause: Duration = .seconds(5)
        /// How often the headset hears again that a change is being worked out; it gives one up after 20 silent seconds.
        @ObservationIgnored var spokenRepeat: Duration = .seconds(6)
        /// The anchored viewer, once made.
        @ObservationIgnored var anchoredViewerIfMade: (any AnchoredViewerSending)?
        /// The session's sends: one in flight, the latest waiting.
        @ObservationIgnored var anchoredSender: SendCoalescer<AnchoredPayload>?
        /// Bumped with each anchored session, so a late failure of an older session's send ends nothing now.
        @ObservationIgnored var anchoredSessionNumber = 0
        /// The connection to the headset asked for last, which one canceled meanwhile finds is not its own.
        @ObservationIgnored var anchoredConnectNumber = 0
        /// The last payload submitted, so an unchanged layout is not sent again.
        @ObservationIgnored var lastAnchoredPayload: AnchoredPayload?
        /// The image names iCloud Drive was last asked for during this session, so a send waits for a download only when
        /// the set changes (decision 846).
        @ObservationIgnored var anchoredImagesAsked: Set<String>?
        /// "This Vision Pro's Drawing Room is older…" after a send with something to paint that the headset did not
        /// draw; nil otherwise (decision 846).
        var anchoredFinishesNote: String?
        /// The pairing or connection under way, which Cancel ends.
        @ObservationIgnored var anchoredTask: Task<Result<String, AnchoredViewerError>, Never>?
        /// The send under way, which Cancel and the window's close cancel (decision 397).
        @ObservationIgnored var sendTask: Task<SendState.Phase, Never>?
        /// Bumped by each export and send, so a result that lands after a newer one started is dropped.
        @ObservationIgnored var sendGeneration = 0

        // MARK: See the Room with These (`StudioModel+ProductPreview`, decision 1891)

        /// The products being looked up or shown in the room in 3D; `nil` with no preview.
        var productPreview: ProductPreview?
        /// The room with them in it, as last worked out.
        var previewRoom: ProductPreviewRoom?
        /// The row whose model is being turned.
        var turningPreviewRow: String?
        /// Each product's photo in Products, which the preview's lists show too.
        @ObservationIgnored var previewThumbnails: [String: SuggestionThumbnailRequest] = [:]
        @ObservationIgnored var previewServices: ListingServices?
        /// The temporary folder its pages' files, models and pictures go in.
        @ObservationIgnored var previewFolder: URL?
        /// The job behind each offer, by row.
        @ObservationIgnored var previewJobs: [String: ListingJob] = [:]
        /// The catalog entries whose models it draws, by ID.
        @ObservationIgnored var previewEntries: [String: CatalogEntry] = [:]
        @ObservationIgnored var previewFindTask: Task<Void, Never>?
        @ObservationIgnored var previewRoomTask: Task<Void, Never>?
        @ObservationIgnored var previewRoomKey: PreviewRoomKey?
        /// The generations it started, each by its place in `generationLine`; they outlive it (decision 1895).
        @ObservationIgnored var previewGenerations: [UUID: PreviewGeneration] = [:]
        @ObservationIgnored var previewTasks: [UUID: Task<Void, Never>] = [:]
        /// The rows waiting for a model another job is making, each with the task that looks again (decision 1900).
        @ObservationIgnored var previewWaits: [String: Task<Void, Never>] = [:]

        // MARK: The room in 3D (`StudioModel+Room3D`, decision 834)

        /// Whether the canvas shows the room in 3D in place of the plan: window state, never saved to the house. Set it
        /// through `showRoom3D()` and `hideRoom3D()`, which start and stop its exports.
        var showsRoom3D = false
        /// The 3D view's scene, its export under way and why the last one failed.
        var room3D = Room3DState()
        /// The debounced export under way, which a newer change cancels.
        @ObservationIgnored var room3DTask: Task<Void, Never>?
        /// Bumped by each export asked for and by hiding the view, so a result that lands late is dropped.
        @ObservationIgnored var room3DGeneration = 0
        /// Bumped when the view hides, so a change watched before then asks for nothing.
        @ObservationIgnored var room3DWatch = 0
        /// The export being written, which the next one waits for (decision 2038).
        @ObservationIgnored var room3DExport: Task<Room3DExport, Never>?
        /// How many exports the 3D view has started, which the tests read.
        @ObservationIgnored var room3DExportCount = 0
        /// How long a change waits for the next before the 3D view exports again.
        @ObservationIgnored var room3DDebounce: Duration = .milliseconds(350)
        /// The temporary folder the 3D view's exports and its models' copies go in, never the house's `exports/`. Hiding
        /// the view keeps the copies in it (decision 2040).
        @ObservationIgnored var room3DFolder: URL?
        /// Bumped when an image the scene drew in its color arrives in the house's `images/`, which exports it again.
        var room3DImageArrivals = 0
        /// Looks every `room3DRecheckInterval` for the images the scene drew in their colors.
        @ObservationIgnored var room3DImageRecheck: Task<Void, Never>?
        @ObservationIgnored var room3DRecheckInterval: Duration = .seconds(5)
        /// Writes an export: `StudioModel.write`, which a test may replace with a failing one.
        @ObservationIgnored var room3DWriter:
            @Sendable (Room, Layout, URL, USDExportOptions) -> Result<[String], WriteFailure> = {
                room, layout, url, options in
                StudioModel.write(room: room, layout: layout, to: url, options: options)
            }
        /// The file the view is loading, which is never removed under it.
        @ObservationIgnored var room3DLoadingFile: URL?
        /// The input the scene shown was exported from.
        @ObservationIgnored var lastRoom3DInput: Room3DInput?
        /// The file the 3D view has drawn, which the view sets once SceneKit has loaded it.
        var room3DDrawnFile: URL?

        /// A quit or close the person confirmed: `.stopping` while `stopEverything` runs, `.stopped` once it has.
        enum QuitStop: Sendable {
            case none
            case stopping
            case stopped
        }

        init(
            house: House, playbook: Playbook?, pieceExtractor: (any PieceExtracting)? = nil,
            designer: (any DesignCalling)? = nil, critic: (any CritiqueCalling)? = nil,
            calls: (any CallLedgerReading)? = nil, listingSuggestionDelay: Duration = StudioModel.suggestionDelay,
            listingSeenDelay: Duration = StudioModel.preparedPhotoPause
        ) {
            self.house = house
            self.listingSuggestionDelay = listingSuggestionDelay
            self.listingSeenDelay = listingSeenDelay
            houseName = (try? house.manifest().name) ?? "Drawing Room"
            self.playbook = playbook
            self.pieceExtractor = pieceExtractor
            self.designer = designer
            self.critic = critic
            self.calls = calls
            reloadRooms()
            reloadPieces()
            reloadImports()
        }

        // MARK: Rooms and variants

        func reloadRooms() {
            roomsReloadCount += 1
            do {
                rooms = try house.rooms().map(StudioModel.entry)
            } catch {
                rooms = []
                notice = Notice(unread: error)
            }
            unlistedRooms = house.unlistedRooms()
            refreshConflictCopies()
            refreshFloorGroups()
            refreshBuiltInsProblems()
        }

        /// The sidebar's row of the room `slug` read again, the others kept: two files, where `reloadRooms()` reads every
        /// room's (decision 2035). A room the sidebar does not list reads them all.
        func reloadRoom(_ slug: String) {
            guard let index = rooms.firstIndex(where: { $0.id == slug }) else {
                reloadRooms()
                return
            }
            let read = StudioModel.entry(house.room(listedAs: slug))
            if read != rooms[index] { rooms[index] = read }
            refreshBuiltInsProblems()
        }

        private static func entry(_ room: HouseRoom) -> RoomEntry {
            guard room.problem == nil else {
                return RoomEntry(
                    id: room.slug, name: room.name, gapCount: 0, roomType: nil, problem: room.problem,
                    problemDetail: room.problemDetail)
            }
            do {
                let read = try ProjectStore(url: room.url).room()
                return RoomEntry(
                    id: room.slug, name: room.name, gapCount: read.annotationGaps.count, roomType: read.roomType,
                    problem: nil, isMagicPlan: read.provenance.source == .magicPlan)
            } catch {
                let problem = HouseFileProblem(error)
                return RoomEntry(
                    id: room.slug, name: room.name, gapCount: 0, roomType: nil, problem: problem.words,
                    problemDetail: problem.detail)
            }
        }

        func selectRoom(_ slug: String) {
            let store: ProjectStore
            let prepared: PreparedRoom
            let manifest: ProjectManifest
            do {
                store = try house.store(forRoom: slug)
                prepared = try PreparedRoom(try store.room())
                manifest = try store.manifest()
            } catch {
                notice = Notice("Room '\(slug)' cannot be opened: ", unread: error)
                return
            }
            recordActiveLayout()
            variantsTask?.cancel()
            // Choosing a room in the sidebar leaves the import mode for it.
            if mode == .importing {
                mode = .edit
                importReview = nil
                addRoomForm = nil
                annotation = nil
                importEntryRoom = nil
            }
            closePiecePicker()
            cancelDrag()
            cancelAdding()
            dismissRepair()
            cancelImprovement()
            dismissImprovement()
            cancelFindingRoom()
            closeFinishSheet()
            closeCoveringSheet()
            closeClosetSheet()
            closeBuiltInSheet()
            // Compare All follows the room: its table is built again for the room selected.
            let comparing = mode == .compareAll
            if comparing { leaveCompareAll() }
            if mode == .products { leaveProducts() }
            openRoom = OpenRoom(slug: slug, store: store, room: prepared)
            selectedRoom = slug
            variants = []
            layoutTitles = manifest.titles
            unlistedLayouts = UnlistedLayouts()
            refreshUnlistedLayouts()
            thumbnails = [:]
            referenceVariant = nil
            selectedItemID = nil
            liveCheck = nil
            lastDelta = nil
            notice = nil
            activeVariant = nil
            let names = manifest.variants.map(\.name)
            let remembered = lastVariant[slug].flatMap { names.contains($0) ? $0 : nil }
            selectVariant(remembered ?? manifest.activeVariant)
            if activeVariant == nil {
                openAnotherLayout(than: remembered ?? manifest.activeVariant, of: manifest)
            } else if activeVariant == manifest.activeVariant {
                forgetUnrecordedLayout()
            }
            evaluateVariants(names, store: store, room: prepared, slug: slug)
            if comparing { Task { await enterCompareAll() } }
        }

        /// Shows the room's first layout that opens, its active one before the rest, in place of `name`, which does not,
        /// and says so after why (decision 1958). It was not chosen, so it is not recorded as the room's active layout
        /// unless it is then clicked, and the room next opens on its active one. With none that opens, the room shows none,
        /// and why `name` does not open.
        private func openAnotherLayout(than name: String, of manifest: ProjectManifest) {
            guard let openRoom else { return }
            let why = notice
            let others = [manifest.activeVariant] + manifest.variants.map(\.name)
            for other in others where other != name {
                selectVariant(other)
                if activeVariant != nil { break }
            }
            notice = why
            guard let shown = activeVariant else { return }
            notice?.message += " “\(layoutName(shown))” is shown instead."
            lastVariant[openRoom.slug] = nil
            forgetUnrecordedLayout()
            chosenLayout = nil
        }

        /// Shows no room, as an empty house does: after the last room is deleted (decision 723).
        func clearRoomSelection() {
            recordActiveLayout()
            variantsTask?.cancel()
            closePiecePicker()
            cancelDrag()
            cancelAdding()
            dismissRepair()
            cancelImprovement()
            dismissImprovement()
            cancelFindingRoom()
            closeFinishSheet()
            closeCoveringSheet()
            closeClosetSheet()
            closeBuiltInSheet()
            if mode == .compareAll { leaveCompareAll() }
            if mode == .products { leaveProducts() }
            openRoom = nil
            selectedRoom = nil
            variants = []
            thumbnails = [:]
            referenceVariant = nil
            selectedItemID = nil
            liveCheck = nil
            lastDelta = nil
            activeVariant = nil
            layoutShown()
            anchoredSelectionChanged()
        }

        /// Drops everything the window holds of the room `slug`, which the house no longer lists: its sessions, their
        /// drawings and releases, and the variant last active in it. A commit to one of its sessions still running is
        /// dropped when it lands, as after a variant is deleted (decision 723).
        func forgetRoom(_ slug: String) {
            for key in Array(sessions.keys) + Array(scenes.keys) where key.hasPrefix("\(slug)/") {
                sessions[key] = nil
                scenes[key] = nil
                sessionGenerations[key, default: 0] += 1
            }
            pendingReleases.removeAll { $0.key.hasPrefix("\(slug)/") }
            lastVariant[slug] = nil
        }

        /// Drops the window's sessions of the room `slug`, as `forgetRoom` does, but keeps the variant last active in
        /// it, so the room read again opens on the same layout (decision 754).
        func forgetSessions(ofRoom slug: String) {
            let remembered = lastVariant[slug]
            forgetRoom(slug)
            lastVariant[slug] = remembered
            cardLayoutChanged(room: slug)
        }

        /// Drops the session `key` and any commit of it still running, so the variant is read again when next opened.
        func forgetSession(_ key: String) {
            sessions[key] = nil
            scenes[key] = nil
            sessionGenerations[key, default: 0] += 1
        }

        func selectVariant(_ name: String) {
            // The style gallery speaks of the layout it opened over (decision 289).
            guard let openRoom, !showsStyleGallery else { return }
            closePiecePicker()
            cancelDrag()
            cancelAdding()
            dismissRepair()
            cancelImprovement()
            dismissImprovement()
            cancelFindingRoom()
            // The finish sheet's forms belong to the layout it opened over (decision 768).
            closeFinishSheet()
            closeCoveringSheet()
            let key = StudioModel.key(openRoom.slug, name)
            if sessions[key] == nil {
                do {
                    sessions[key] = try openSession(name, in: openRoom)
                } catch {
                    notice = Notice("The layout “\(layoutName(name))” cannot be opened: ", unread: error)
                    return
                }
            }
            activeVariant = name
            shownProposal = nil
            lastVariant[openRoom.slug] = name
            selectedItemID = nil
            lastDelta = nil
            showLatestRelease()
            layoutShown()
            activeLayoutShown()
            anchoredSelectionChanged()
            // Products follows the layout shown (decision 1231).
            productsLayoutChanged()
        }

        /// Edits the layout `offset` places after the active one in the strip's order, wrapping around: the Layout
        /// menu's Next Layout (1) and Previous Layout (-1). Nothing while the room's layouts are being evaluated, with
        /// fewer than two, or while the layouts may not be chosen (`canChooseLayout`).
        func selectAdjacentVariant(_ offset: Int) {
            guard variants.count > 1, canChooseLayout else { return }
            let names = variants.map(\.id)
            guard let active = activeVariant, let index = names.firstIndex(of: active) else {
                selectVariant(names[0])
                return
            }
            let count = names.count
            selectVariant(names[((index + offset) % count + count) % count])
        }

        /// Collapses the sidebar when it shows, and expands it when it does not.
        func toggleSidebar() {
            showsSidebar.toggle()
        }

        /// The notice's Open Again: reads again the layout whose edit failed, showing it first when an undo had left it
        /// for the layout that made a room-type step (decision 1537). Nothing when it can't be shown.
        func openAgain(_ notice: Notice) {
            if let target = notice.reloads, target != activeTarget {
                guard target.room == selectedRoom else { return }
                selectVariant(target.variant)
                guard activeTarget == target else { return }
            }
            reloadActiveVariant()
        }

        /// Rereads the active variant from disk, dropping its own undo steps (after a `changedOnDisk` notice); the
        /// room's room-type steps come back from another open session of the room (decision 291). `false` when it could
        /// not be read.
        @discardableResult
        func reloadActiveVariant() -> Bool {
            guard let openRoom, let activeVariant else { return false }
            let key = StudioModel.key(openRoom.slug, activeVariant)
            do {
                sessions[key] = try openSession(activeVariant, in: openRoom)
            } catch {
                notice = Notice("The layout “\(layoutName(activeVariant))” cannot be opened: ", unread: error)
                return false
            }
            sessionGenerations[key, default: 0] += 1
            anchoredLayoutChanged(room: openRoom.slug, variant: activeVariant)
            // The releases still landing go with the session replaced: their drawing is dropped here. Of their
            // commits, one already running is dropped too; one still queued applies its move to the session read again.
            pendingReleases.removeAll { $0.key == key }
            cancelDrag()
            showLatestRelease()
            // The file read again may lack items that were selected (decision 627).
            if let session = sessions[key] { selection.keep(in: session.layout) }
            lastDelta = nil
            notice = nil
            if let session = sessions[key] { updateEntry(from: session, room: openRoom.slug) }
            cardLayoutChanged(room: openRoom.slug, variant: activeVariant)
            // Products' plan is of the layout read, not of the one it replaced (decision 1231).
            productsLayoutChanged()
            return true
        }

        /// Opens the reference's session, so its plan can be drawn; clears the reference when it cannot be opened.
        private func openReference(_ name: String) {
            guard let openRoom else { return }
            let key = StudioModel.key(openRoom.slug, name)
            guard sessions[key] == nil else { return }
            do {
                sessions[key] = try openSession(name, in: openRoom)
            } catch {
                notice = Notice("The layout “\(layoutName(name))” cannot be opened: ", unread: error)
                referenceVariant = nil
            }
        }

        /// The session of a variant of the selected room already opened (the active one or the reference).
        func openedSession(_ variant: String) -> EditSession? {
            guard let selectedRoom else { return nil }
            return sessions[StudioModel.key(selectedRoom, variant)]
        }

        /// The reference while its plan is drawn: not in Products, which stands in its place (decision 1233).
        var visibleReferenceVariant: String? { products == nil ? referenceVariant : nil }

        /// The plans the canvas compares: the edited layout, then the proposal shown or else the reference.
        var shownPlans: [(room: Room, layout: Layout, report: RuleReport)] {
            var plans = [activeVariant, shownProposal == nil ? visibleReferenceVariant : nil].compactMap { $0 }
                .compactMap(openedSession).map { (room: $0.room.room, layout: $0.layout, report: $0.report) }
            if let shownProposal, let session {
                plans.append((session.room.room, shownProposal.layout, shownProposal.report))
            }
            return plans
        }

        /// The names the plans' regions are kept under. Every proposal shares one, since a region is measured again when
        /// its layouts differ; no variant's name holds a `~`.
        private var shownPlanNames: [String] {
            [activeVariant, shownProposal == nil ? visibleReferenceVariant : "~proposal"].compactMap { $0 }
        }

        /// The part of the plans the canvas and the reference pane fit to their panes (decisions 298 and 303): the
        /// room's own drawing (walls, openings and their labels, dimensions), grown to hold every item and every hard
        /// failure of the edited and reference layouts as saved, with `fitMargin` around it. Measured once per room and
        /// layouts, so a commit that moves only a tag or label never rescales the panes, and a drag's preview does not
        /// count; `nil` with no room open.
        ///
        /// Measured at the canvas's text scale (decision 420), so the room's wall and opening labels, drawn larger than
        /// usual beside a small room, stay in the panes.
        var canvasRegion: PlanScene.Rect? {
            let shown = shownPlanNames
            return fittedRegion(
                options: canvasPlanOptions,
                key: "canvas|\(canvasTextScale.current)|" + shown.joined(separator: "|"),
                layouts: shownPlans.map(\.layout),
                scenes: { [self.activeVariant.flatMap(self.planScene(for:)), self.referenceScene].compactMap { $0 } })
        }

        /// Forgets the fitted regions measured at `textScale`, once the canvas no longer draws at it, so the caches hold
        /// the regions at a text scale of 1 and at the current one only (decision 420).
        func dropRegions(atTextScale textScale: Double) {
            guard textScale != 1, textScale != canvasTextScale.current else { return }
            layoutRegions = layoutRegions.filter { !$0.key.hasPrefix("canvas|\(textScale)|") }
            roomRegions = roomRegions.filter { !$0.key.hasSuffix("|\(textScale)") }
        }

        /// `canvasRegion` at a text scale of 1: the region the canvas's fitted scale is measured over when it chooses
        /// its text scale (decision 420). Measuring over `canvasRegion` itself would feed back: larger text, a larger
        /// region, a smaller scale, larger text again.
        ///
        /// While the text scale is not 1, the canvas reads this in its body after every commit, and measuring it builds
        /// a plan per layout shown at a text scale of 1. Those builds run off the main actor (the text-size review's M2;
        /// decision 475): until they land, this is the region last measured for the same variants, which the next
        /// commit's builds replace, and `baseCanvasRegionVersion` then tells the canvas to read it again. Only when no
        /// region was ever measured for them, once per room opened at a text scale other than 1, is it built here.
        var baseCanvasRegion: PlanScene.Rect? {
            guard canvasTextScale.current != 1 else { return canvasRegion }
            _ = baseCanvasRegionVersion
            let plans = shownPlans
            let key = "canvas|base|" + shownPlanNames.joined(separator: "|")
            let layouts = plans.map(\.layout)
            guard let room = roomRegion(options: StudioModel.planOptions) else { return nil }
            if let cached = layoutRegions[key] {
                if cached.layouts != layouts { measureBaseCanvasRegion(key: key, layouts: layouts, room: room) }
                return cached.region
            }
            let scenes = plans.map { plan in
                PlanSceneBuilder.build(
                    room: plan.room, layout: plan.layout, report: plan.report, options: StudioModel.planOptions)
            }
            let region = StudioModel.grownRegion(
                room: room, scenes: scenes, pixelsPerMeter: StudioModel.planOptions.pixelsPerMeter)
            layoutRegions[key] = (layouts, region)
            return region
        }

        /// Measures `baseCanvasRegion` for `layouts` off the main actor, unless that measure is under way, and keeps it
        /// under `key` when it lands while those are still the layouts shown (decision 475).
        private func measureBaseCanvasRegion(
            key: String, layouts: [Layout], room: (region: PlanScene.Rect, canvas: PlanScene.Rect)
        ) {
            if let measuring = baseRegionMeasure, measuring.key == key, measuring.layouts == layouts { return }
            baseRegionMeasure?.task.cancel()
            let plans = shownPlans
            let work = Task.detached(priority: .userInitiated) { () -> PlanScene.Rect? in
                var scenes: [PlanScene] = []
                for plan in plans {
                    if Task.isCancelled { return nil }
                    scenes.append(
                        PlanSceneBuilder.build(
                            room: plan.room, layout: plan.layout, report: plan.report, options: StudioModel.planOptions)
                    )
                }
                return StudioModel.grownRegion(
                    room: room, scenes: scenes, pixelsPerMeter: StudioModel.planOptions.pixelsPerMeter)
            }
            let task = Task { [weak self] in
                let region = await withTaskCancellationHandler {
                    await work.value
                } onCancel: {
                    work.cancel()
                }
                guard let self, !Task.isCancelled, let region else { return }
                guard self.baseRegionMeasure?.key == key, self.baseRegionMeasure?.layouts == layouts else { return }
                self.baseRegionMeasure = nil
                self.layoutRegions[key] = (layouts, region)
                self.baseCanvasRegionVersion += 1
            }
            baseRegionMeasure = (key, layouts, task)
        }

        /// Returns once no measure of `baseCanvasRegion` is under way: a test awaits it.
        func waitForBaseCanvasRegion() async {
            while let measuring = baseRegionMeasure {
                await measuring.task.value
                if let next = baseRegionMeasure, next.task == measuring.task { break }
            }
        }

        /// The styles a fitted region holds besides the room's drawing: the items, and the hard failures with their
        /// tags, so nothing failing is ever cut off at a pane's edge (decision 303).
        nonisolated static let regionStyles: Set<PlanScene.StyleClass> = [
            .item, .raisedItem, .rug, .violation, .violationTag, .softViolationTag,
        ]

        /// The open room's drawing with `options` grown to hold the `regionStyles` of `scenes`, kept under `key` while
        /// the layouts are `layouts`; the room's own region is kept per room and options. Both are cleared when a room
        /// is opened (`openRoom`), so a room changed on disk and opened again is measured again.
        func fittedRegion(
            options: PlanOptions, key: String, layouts: [Layout], scenes: () -> [PlanScene]
        ) -> PlanScene.Rect? {
            guard let room = roomRegion(options: options) else { return nil }
            if let cached = layoutRegions[key], cached.layouts == layouts { return cached.region }
            let region = StudioModel.grownRegion(room: room, scenes: scenes(), pixelsPerMeter: options.pixelsPerMeter)
            layoutRegions[key] = (layouts, region)
            return region
        }

        /// The room's own region grown to hold the `regionStyles` of `scenes`, each with `fitMargin` around it, kept
        /// inside the room's canvas.
        nonisolated static func grownRegion(
            room: (region: PlanScene.Rect, canvas: PlanScene.Rect), scenes: [PlanScene], pixelsPerMeter: Double
        ) -> PlanScene.Rect {
            let leftOut = Set(PlanScene.StyleClass.allCases).subtracting(StudioModel.regionStyles)
            let grow = StudioModel.fitMargin * pixelsPerMeter
            var region = room.region
            for scene in scenes {
                if let extent = scene.contentBounds(leavingOut: leftOut) {
                    region = region.union(extent.expanded(by: grow))
                }
            }
            return PlanScene.Rect(
                minX: max(region.minX, room.canvas.minX), minY: max(region.minY, room.canvas.minY),
                maxX: min(region.maxX, room.canvas.maxX), maxY: min(region.maxY, room.canvas.maxY))
        }

        /// The open room's own fitted region with `options`, from its plan with no layout, and that plan's canvas. Text
        /// larger than usual (`PlanOptions.textScale` above 1) can reach past the canvas's margin, so then the region is
        /// not kept on the canvas, and the canvas returned holds it with room to grow (decision 420).
        private func roomRegion(options: PlanOptions) -> (region: PlanScene.Rect, canvas: PlanScene.Rect)? {
            guard let openRoom else { return nil }
            let key = "\(openRoom.slug)|\(options.pixelsPerMeter)|\(options.margin)|\(options.textScale)"
            if let cached = roomRegions[key] { return cached }
            let scene = PlanSceneBuilder.build(room: openRoom.room.room, layout: nil, report: nil, options: options)
            var canvas = PlanScene.Rect(minX: 0, minY: 0, maxX: scene.bounds.width, maxY: scene.bounds.height)
            let kept = options.textScale <= 1
            guard
                let region = StudioModel.fittedRegion(
                    of: [scene], pixelsPerMeter: options.pixelsPerMeter, keptOnCanvas: kept)
            else {
                return nil
            }
            if !kept {
                // Room for any item or tag beyond the room's labels; `fittedRegion` keeps the grown region inside it.
                canvas = canvas.union(region).expanded(by: canvas.maxX + canvas.maxY)
            }
            roomRegions[key] = (region, canvas)
            return (region, canvas)
        }

        /// The union of the scenes' drawings, the scale bar and axis marker in the canvas's corners left out, grown by
        /// `fitMargin` and, unless `keptOnCanvas` is false, kept on the canvas; `nil` for none.
        nonisolated static func fittedRegion(
            of scenes: [PlanScene], pixelsPerMeter: Double = planOptions.pixelsPerMeter, keptOnCanvas: Bool = true
        ) -> PlanScene.Rect? {
            guard let first = scenes.first else { return nil }
            let canvas = PlanScene.Rect(minX: 0, minY: 0, maxX: first.bounds.width, maxY: first.bounds.height)
            let union = scenes.compactMap { $0.contentBounds(leavingOut: PlanPainter.cornerStyles) }
                .reduce(nil as PlanScene.Rect?) { $0?.union($1) ?? $1 }
            guard let union else { return nil }
            let grown = union.expanded(by: fitMargin * pixelsPerMeter)
            guard keptOnCanvas else { return grown }
            return PlanScene.Rect(
                minX: max(grown.minX, canvas.minX), minY: max(grown.minY, canvas.minY),
                maxX: min(grown.maxX, canvas.maxX), maxY: min(grown.maxY, canvas.maxY))
        }

        /// The room left around the room's drawing in a fitted plan, in meters: enough for an item's label or a tag
        /// placed just outside a wall.
        nonisolated static let fitMargin = 0.3

        /// The full plan of a variant of the selected room whose session is open, with its report, built once per
        /// layout and report and kept until either changes.
        func planScene(for variant: String) -> PlanScene? {
            guard let selectedRoom, let session = openedSession(variant) else { return nil }
            let key = StudioModel.key(selectedRoom, variant)
            if let cached = scenes[key], cached.layout == session.layout, cached.report == session.report,
                cached.scene.textScale == canvasTextScale.current, cached.drawing == pieceDrawing
            {
                return cached.scene
            }
            let scene = PlanSceneBuilder.build(
                room: session.room.room, layout: session.layout, report: session.report,
                options: canvasPlanOptions)
            scenes[key] = CachedScene(
                layout: session.layout, report: session.report, scene: scene, drawing: pieceDrawing)
            return scene
        }

        /// The plan drawn beside the edited one: the proposal shown, else the reference variant's.
        var referenceScene: PlanScene? {
            if shownProposal != nil { return proposalScene }
            return spokenScene ?? referenceVariant.flatMap(planScene(for:))
        }

        /// The shown proposal's plan with its report, built once per proposal, text scale and the pieces as drawn.
        var proposalScene: PlanScene? {
            guard let proposal = shownProposal, let session else { return nil }
            if let cached = proposalSceneCache, cached.id == proposal.id,
                cached.scene.scene.textScale == canvasTextScale.current, cached.scene.drawing == pieceDrawing
            {
                return cached.scene.scene
            }
            let scene = PlanSceneBuilder.build(
                room: session.room.room, layout: proposal.layout, report: proposal.report, options: canvasPlanOptions)
            proposalSceneCache = (
                proposal.id,
                CachedScene(layout: proposal.layout, report: proposal.report, scene: scene, drawing: pieceDrawing)
            )
            return scene
        }

        /// Deletes a variant of the selected room from its project. Refuses the variant shown on the canvas, and makes
        /// that one the room's active layout when the manifest still names the one deleted (decision 1640). Waits first
        /// for the commits queued, so a save of that variant still landing cannot put it back after the store removed
        /// it (decision 266), and drops its session. The file goes to the Trash, and the notice offers Undo (decisions
        /// 2093 and 2095).
        func deleteVariant(_ name: String) async {
            guard let openRoom else { return }
            let key = StudioModel.key(openRoom.slug, name)
            if activeKey == key {
                notice = Notice(message: ProjectStoreError.activeVariant(name: name).description)
                return
            }
            await waitForQueuedCommits()
            guard !refusesWhileHouseMoves() else { return }
            // The person may have opened it meanwhile.
            if activeKey == key {
                notice = Notice(message: ProjectStoreError.activeVariant(name: name).description)
                return
            }
            guard let trash = roomTrash else {
                notice = Notice(message: StudioModel.noLayoutTrashMessage)
                return
            }
            let deletion = tasteDeletion(of: name, in: openRoom)
            // Another room may have been opened meanwhile; this one opens again on the layout it was left on.
            let successor = selectedRoom == openRoom.slug ? activeVariant : lastVariant[openRoom.slug]
            let removed: RemovedVariant
            do {
                removed = try openRoom.store.removeVariant(named: name, activating: successor, moving: trash.trash)
            } catch {
                notice = Notice(message: error.description)
                refreshUnlistedLayouts()
                return
            }
            recordDeletion(deletion)
            sessions[key] = nil
            scenes[key] = nil
            sessionGenerations[key, default: 0] += 1
            pendingReleases.removeAll { $0.key == key }
            if lastVariant[openRoom.slug] == name { lastVariant[openRoom.slug] = nil }
            cardLayoutDeleted(room: openRoom.slug, variant: name)
            forgetSpokenChanges(ofRoom: openRoom.slug, variant: name)
            settleProposals(ofRoom: openRoom.slug, variant: name)
            if selectedRoom == openRoom.slug {
                variants.removeAll { $0.id == name }
                thumbnails[name] = nil
                if referenceVariant == name { referenceVariant = nil }
            }
            var deleted = Notice(message: LayoutDeletionText.deleted(removed))
            if removed.movedTo != nil || removed.contents != nil {
                deleted.undoes = LayoutDeletion(room: openRoom.slug, removed: removed)
            }
            notice = deleted
            await forgetProductChoices(room: openRoom.slug, variant: name)
        }

        /// Adds a variant a designer or critique run saved in the room `slug` to the strip, evaluated off the main actor
        /// against the room the window holds, when that room is shown and the strip does not list it yet; after the
        /// room's evaluation under way, which may list it already (decision 376).
        func addSavedVariant(_ name: String, room slug: String) async {
            guard selectedRoom == slug else { return }
            await variantsTask?.value
            guard let openRoom, openRoom.slug == slug, selectedRoom == slug,
                !variants.contains(where: { $0.id == name })
            else { return }
            let store = openRoom.store
            let room = openRoom.room
            let drawing = pieceDrawing
            var evaluated: (VariantEntry, PlanScene?)
            var judgedUnder: DesignProfile?
            // Again when the playbook was read again meanwhile and the layout's profile changed (decision 1250).
            repeat {
                let playbook = self.playbook
                evaluated = await Task.detached(priority: .userInitiated) {
                    StudioModel.evaluateVariant(name, store: store, room: room, playbook: playbook, drawing: drawing)
                }.value
                judgedUnder = StudioModel.profile(evaluated.0.profileID, in: playbook)
            } while judgedUnder != StudioModel.profile(evaluated.0.profileID, in: self.playbook)
            guard selectedRoom == slug, !variants.contains(where: { $0.id == name }) else { return }
            variants.append(evaluated.0)
            thumbnails[name] = evaluated.1
        }

        /// The active variant's key, `slug/variant`.
        var activeKey: String? {
            selectedRoom.flatMap { room in activeVariant.map { StudioModel.key(room, $0) } }
        }

        /// Returns once every commit queued so far, and any queued while it waits, has landed.
        func waitForQueuedCommits() async {
            while let pending = commits {
                await pending.value
                if commits == pending { return }
            }
        }

        /// The profile the layout's provenance names, when the playbook holds it; else `nil`.
        func profile(for layout: Layout) -> DesignProfile? {
            StudioModel.profile(for: layout, in: playbook)
        }

        nonisolated static func profile(for layout: Layout, in playbook: Playbook?) -> DesignProfile? {
            profile(layout.provenance.profileID, in: playbook)
        }

        nonisolated static func profile(_ id: String?, in playbook: Playbook?) -> DesignProfile? {
            guard let id, let playbook else { return nil }
            return profiles(in: playbook).first { $0.id == id }
        }

        /// Wait until the room's variants are evaluated; internal, for tests.
        func waitForVariants() async {
            await variantsTask?.value
        }

        /// Opens a variant's session, which takes the room-type steps of a session of the room already open, so Undo
        /// reaches a change of the room's type from every variant (decision 291).
        func openSession(_ variant: String, in room: OpenRoom) throws(EditSessionError) -> EditSession {
            var session = try EditSession.open(
                store: room.store, variant: variant, room: room.room, profiles: StudioModel.profiles(in: playbook))
            // Another session of the room, never the one this replaces.
            let key = StudioModel.key(room.slug, variant)
            if let peer = sessions.first(where: { $0.key != key && $0.key.hasPrefix("\(room.slug)/") })?.value {
                session.seedRoomSteps(peer.roomSteps)
            }
            return session
        }

        /// Every profile a layout may be judged under: the playbook's design profiles and the owner's personal one,
        /// unless a design profile has its ID, which then stands for it here as in `styleChoices` (decision 304).
        nonisolated static func profiles(in playbook: Playbook?) -> [DesignProfile] {
            guard let playbook else { return [] }
            guard let personal = playbook.personal, !playbook.profiles.contains(where: { $0.id == personal.id }) else {
                return playbook.profiles
            }
            return playbook.profiles + [personal]
        }

        /// Evaluates every variant with `.scores` off the main actor and publishes the list when the room is still the
        /// one selected. An entry it was not asked for, such as a designer result saved meanwhile, stays, and a layout
        /// deleted meanwhile does not come back.
        private func evaluateVariants(_ names: [String], store: ProjectStore, room: PreparedRoom, slug: String) {
            let listed = Set(variants.map(\.id))
            let playbook = playbook
            let drawing = pieceDrawing
            variantsTask = Task { [weak self] in
                let scoring = Task.detached(priority: .userInitiated) {
                    // Selecting another room cancels this task and, through the handler below, the scoring: the
                    // variants still queued are skipped.
                    names.compactMap { name -> (VariantEntry, PlanScene?)? in
                        guard !Task.isCancelled else { return nil }
                        return StudioModel.evaluateVariant(
                            name, store: store, room: room, playbook: playbook, drawing: drawing)
                    }
                }
                let evaluated = await withTaskCancellationHandler {
                    await scoring.value
                } onCancel: {
                    scoring.cancel()
                }
                guard let self, !Task.isCancelled, self.selectedRoom == slug else { return }
                for (entry, thumbnail) in evaluated {
                    if let index = self.variants.firstIndex(where: { $0.id == entry.id }) {
                        self.variants[index] = entry
                    } else if !listed.contains(entry.id) {
                        self.variants.append(entry)
                    } else {
                        continue
                    }
                    self.thumbnails[entry.id] = thumbnail
                }
                // A commit may have finished while the list was evaluated; its session's report is newer.
                for name in names {
                    if let session = self.sessions[StudioModel.key(slug, name)] {
                        self.updateEntry(from: session, room: slug)
                    }
                }
                self.queueKeptSweep()
            }
        }

        nonisolated private static func evaluateVariant(
            _ name: String, store: ProjectStore, room: PreparedRoom, playbook: Playbook?,
            drawing: PlanPieces.Drawing = PlanPieces.Drawing()
        ) -> (VariantEntry, PlanScene?) {
            do {
                let layout = try store.layout(variant: name)
                let profile = StudioModel.profile(for: layout, in: playbook)
                let report = RuleCatalog.standard.evaluate(
                    prepared: room, layout: layout, mode: .scores, profile: profile)
                let entry = VariantEntry(
                    id: name, softScore: report.softScore,
                    plainScore: report.softScoreWithoutDeferrals ?? report.softScore, isValid: report.isValid,
                    profileID: layout.provenance.profileID, problem: nil, counts: FindingCounts(report: report))
                return (entry, thumbnail(room: room.room, layout: layout, report: report, drawing: drawing))
            } catch {
                let entry = VariantEntry(
                    id: name, softScore: 0, plainScore: 0, isValid: false, profileID: nil, problem: error.description)
                return (entry, nil)
            }
        }

        /// The options of the canvas's plans (decision 260), at a text scale of 1; the canvas builds its plans at its own
        /// (`canvasPlanOptions`, decision 420): no title or status line and no legend, which the inspector
        /// covers; no rulers; a 1.7 m margin, wide enough at this scale for an opening label such as "WINDOW window-2"
        /// beside its wall, and for the wall and opening labels, the dimensions, the scale bar and the axis marker;
        /// and 65 scene units per meter, chosen when the text was drawn at a fixed size in scene units. The canvas's text
        /// scale now sets the text's size on screen (decision 420), so this scale sets only the lines' weights against
        /// the room.
        nonisolated static let planOptions = PlanOptions.canvas

        /// `planOptions` at the canvas's text scale (decision 420): what every plan the canvas draws is built with, and
        /// what `canvasRegion` is measured at; the text scale itself is chosen over `baseCanvasRegion`.
        var canvasPlanOptions: PlanOptions {
            var options = StudioModel.planOptions
            options.textScale = canvasTextScale.current
            options = pieceDrawing.applied(to: options)
            return options
        }

        /// The canvas's options for a scene drawn during a drag: its labels are placed once (decision 2127).
        var dragPlanOptions: PlanOptions {
            var options = canvasPlanOptions
            options.placesLabelsOnce = true
            return options
        }

        /// The options of Compare All's pinned plans, three to a row: the canvas's, less the wall IDs and dimensions,
        /// which the editing canvas shows, at 45 scene units per meter, so the fixed-size labels read about a third
        /// larger against the room in a pane fitted to the plan (decision 298). The margin, 2.5 m, keeps the opening
        /// labels beside the side walls ("WINDOW window-1") on the canvas at that scale; at 1.7 m they were cut off.
        nonisolated static let compareOptions = PlanOptions(
            showDimensions: false, showWallIDs: false, showCoordinateTicks: false, pixelsPerMeter: 45, margin: 2.5,
            showTitle: false, showLegend: false, look: .blueprint)

        /// The options of a strip thumbnail: no dimensions, wall IDs, rulers or clearances, which it does not draw.
        nonisolated static let thumbnailOptions = PlanOptions(
            showClearances: .none, showDimensions: false, showWallIDs: false, showCoordinateTicks: false,
            look: .blueprint, showTags: false)

        /// A variant's plan for the strip, whose hard failures are drawn in red.
        nonisolated static func thumbnail(
            room: Room, layout: Layout, report: RuleReport, drawing: PlanPieces.Drawing = PlanPieces.Drawing()
        ) -> PlanScene {
            var options = thumbnailOptions
            options = drawing.applied(to: options)
            return PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
        }

        /// Evaluates the selected room's variants again, so the strip's thumbnails draw the pieces' outlines as they now
        /// are (decision 426); open sessions' thumbnails are drawn from their layouts.
        func refreshThumbnails() {
            guard let openRoom, openRoom.slug == selectedRoom, !variants.isEmpty else { return }
            evaluateVariants(variants.map(\.id), store: openRoom.store, room: openRoom.room, slug: openRoom.slug)
        }

        /// Builds a variant's thumbnail again off the main actor after a commit, and keeps it when the variant's
        /// session still holds that layout.
        private func refreshThumbnail(of session: EditSession, room slug: String) {
            let layout = session.layout
            let report = session.report
            let room = session.room.room
            let key = StudioModel.key(slug, session.variant)
            let drawing = pieceDrawing
            Task { [weak self] in
                let scene = await Task.detached(priority: .utility) {
                    StudioModel.thumbnail(room: room, layout: layout, report: report, drawing: drawing)
                }.value
                guard let self, self.selectedRoom == slug, self.sessions[key]?.layout == layout else { return }
                self.thumbnails[session.variant] = scene
            }
        }

        /// Sets a variant's badge from its session's report; nothing when `room` is not the room shown, since
        /// `variants` holds the selected room's alone.
        func updateEntry(from session: EditSession, room: String) {
            guard room == selectedRoom, let index = variants.firstIndex(where: { $0.id == session.variant }) else {
                return
            }
            variants[index].softScore = session.report.softScore
            variants[index].plainScore = session.report.softScoreWithoutDeferrals ?? session.report.softScore
            variants[index].isValid = session.report.isValid
            variants[index].profileID = session.layout.provenance.profileID
            variants[index].problem = nil
            variants[index].counts = FindingCounts(report: session.report)
            refreshThumbnail(of: session, room: room)
        }

        // MARK: Edits

        /// Applies one operation to the active variant through its session, off the main actor. Sets `lastDelta` when
        /// it applies, and `notice` when it is refused, does not validate or cannot be saved.
        @discardableResult
        func apply(_ operation: EditOperation, to target: CommitTarget? = nil) async -> EditOutcome? {
            await commit(to: target) { session throws(EditSessionError) in try session.apply(operation) }
        }

        /// Applies several operations to the active variant as one undoable step named `name`, all or nothing
        /// (`EditSession.apply(_:named:)`, decision 622); as `apply(_:to:)` otherwise.
        @discardableResult
        func apply(_ operations: [EditOperation], named name: String, to target: CommitTarget? = nil) async
            -> EditOutcome?
        {
            await commit(to: target) { session throws(EditSessionError) in try session.apply(operations, named: name) }
        }

        /// Applies the operations `make` builds from the active variant's session as it stands when the commit runs,
        /// as one step under the name it gives; as `apply(computing:)` for one.
        @discardableResult
        func apply(
            computingGroup make: @escaping @Sendable (EditSession) -> (operations: [EditOperation], name: String)?
        ) async -> EditOutcome? {
            await commit { session throws(EditSessionError) in
                guard let group = make(session) else { return nil }
                return try session.apply(group.operations, named: group.name)
            }
        }

        /// A room and one of its variants, which a commit is made to.
        struct CommitTarget: Equatable, Sendable {
            var room: String
            var variant: String
        }

        /// The room and variant shown; `nil` with none open.
        var activeTarget: CommitTarget? {
            guard let selectedRoom, let activeVariant else { return nil }
            return CommitTarget(room: selectedRoom, variant: activeVariant)
        }

        /// Applies the operation `make` builds from the active variant's session as it stands when the commit runs, after
        /// every commit queued before it, so quick nudges and turns each start where the last one left the item; `nil`
        /// from `make` changes nothing.
        @discardableResult
        func apply(
            computing make: @escaping @Sendable (EditSession) -> EditOperation?, to target: CommitTarget? = nil
        ) async -> EditOutcome? {
            await commit(to: target) { session throws(EditSessionError) in
                guard let operation = make(session) else { return nil }
                return try session.apply(operation)
            }
        }

        /// Undoes the active variant's last step; nothing when there is none. A room-type step the room has moved past
        /// is dropped, and the notice says so (decision 287). Returns once the undo has landed.
        func undo() async {
            await requestUndo().value
        }

        /// Redoes the active variant's last undone step; nothing when there is none. Returns once the redo has landed.
        func redo() async {
            await requestRedo().value
        }

        /// Asks for an undo as ⌘Z does, and returns the task that lands it. A room-type step made in another open
        /// layout shows that layout before the undo is queued, so the next press acts on the layout now on screen
        /// (decision 330; `planRoomStep(undo:at:)`).
        @discardableResult
        func requestUndo() -> Task<Void, Never> {
            requestStep(undo: true)
        }

        /// Asks for a redo as ⌘⇧Z does, and returns the task that lands it; as `requestUndo()`.
        @discardableResult
        func requestRedo() -> Task<Void, Never> {
            requestStep(undo: false)
        }

        /// Queues an undo or a redo. With nothing queued, the sessions show what it will undo, so it is planned now:
        /// the layout that made a room-type step is shown at once. With commits queued, it is planned when its turn
        /// comes, on the sessions as they then are. A press made in the layout an earlier press was made in, while that
        /// one still waits, follows it: to the layout it showed, else to the one it undid in (decision 1537). A layout
        /// chosen between two presses is the later one's own.
        private func requestStep(undo: Bool) -> Task<Void, Never> {
            // The piece picker's cells describe the layouts it opened over, so no step is taken under it
            // (decision 316).
            // Nor under the Send sheet, which names the layout it sent (decision 398), nor in Compare All or the import
            // mode, where the layout is not on screen (decision 1642).
            guard !undoIsOff else { return Task {} }
            let resolve: @MainActor () -> (CommitTarget, RoomStepPlan?)?
            if queuedCommitCount == 0 {
                guard let target = activeTarget else { return Task {} }
                let plan = planRoomStep(undo: undo, at: target)
                resolve = { (target, plan) }
            } else {
                guard let pressed = activeTarget else { return Task {} }
                let press = StepPress(pressed: pressed)
                let earlier = lastStepPress.flatMap { $0.next == nil && $0.pressed == pressed ? $0 : nil }
                lastStepPress = press
                resolve = { [weak self] in
                    guard let self else { return nil }
                    let target = earlier?.next ?? pressed
                    let plan = self.planRoomStep(undo: undo, at: target)
                    press.next = target
                    if let plan, plan.reveals { press.next = CommitTarget(room: target.room, variant: plan.origin) }
                    return (target, plan)
                }
            }
            let task = enqueueCommit(
                resolving: resolve, source: undo ? .undo : .redo, showsDroppedStep: true
            ) { session throws(EditSessionError) in
                if undo { try session.undo() } else { try session.redo() }
                return nil
            }
            return Task { _ = await task.value }
        }

        /// An undo or redo waiting its turn: the layout it was asked for in, and once planned, the layout a press
        /// that follows it acts on.
        @MainActor
        private final class StepPress {
            let pressed: CommitTarget
            var next: CommitTarget?

            init(pressed: CommitTarget) {
                self.pressed = pressed
            }
        }

        private struct HeldNotice {
            var notice: Notice
            var key: String
            var edits: Int
        }

        /// The held notice when the edit landing now is one it is held for, counted off.
        private func takeHeldNotice(for key: String) -> Notice? {
            guard var held = heldNotice, held.key == key else { return nil }
            held.edits -= 1
            heldNotice = held.edits > 0 ? held : nil
            return held.notice
        }

        /// What an undo or redo of a room-type step made in another layout does to the view (decision 330).
        struct RoomStepPlan {
            var step: RoomStep
            /// The open layout whose session made the step.
            var origin: String
            /// Whether that layout was shown; otherwise a notice names it.
            var reveals: Bool
        }

        /// Plans an undo or redo of `target`: when the step it will take is a room-type step made in another open
        /// layout of the room, shows that layout, unless the view is busy (a drag, a repair or an improvement under
        /// way or proposed, Compare All or the style gallery) or an edit of `target` waits behind this step, which
        /// would then land off screen (decision 1537); there it stays, and a notice names the layout instead.
        /// `nil` for a layout step, a step made in `target`, or one whose layout is not open.
        private func planRoomStep(undo: Bool, at target: CommitTarget) -> RoomStepPlan? {
            guard let session = sessions[StudioModel.key(target.room, target.variant)],
                let step = undo ? session.nextUndoRoomStep : session.nextRedoRoomStep,
                let origin = step.variant, origin != target.variant,
                sessions[StudioModel.key(target.room, origin)] != nil
            else { return nil }
            let shown = selectedRoom == target.room && activeVariant == target.variant
            let busy =
                mode != .edit || showsStyleGallery || isDragging || isRepairing || repairProposal != nil
                || isImproving || improvementProposal != nil || piecePicker != nil
                || hasWaitingEdit(StudioModel.key(target.room, target.variant))
            let reveals = shown && !busy
            if reveals { selectVariant(origin) }
            return RoomStepPlan(step: step, origin: origin, reveals: reveals)
        }

        /// Whether an edit of the layout waits its turn, or a drag released there has not landed yet.
        private func hasWaitingEdit(_ key: String) -> Bool {
            waitingEdits[key] != nil || pendingReleases.contains { $0.key == key }
        }

        /// The notice of an undo or redo of a room-type step made in the layout `origin`, which was not shown.
        static func roomStepNotice(_ event: RoomEvent, origin: String) -> String? {
            guard case .type(let before, let after) = event.step.change else { return nil }
            return switch event {
            case .undone:
                "Undid the room type change made in “\(origin)”: the room is \(RoomTypeText.name(before)) again."
            case .changed:
                "Redid the room type change made in “\(origin)”: the room is \(RoomTypeText.name(after)) again."
            case .dropped: nil
            }
        }

        // MARK: Repair

        /// Repairs the session's layout off the main actor, with the profile's options (`snapsRugs` false when the
        /// profile `allowsRugsOffDirections`, `extraYaws` when it `allowsAngledFurniture`) and `batchSize` 2, which
        /// keeps a repair to two cores, and shows the result. A result that arrives after the variant or its layout
        /// changed is dropped.
        /// Whether Repair may start: a layout is open, no repair or Improve is running or proposed, no drag is under
        /// way, the window is not in Compare All and no sheet is up (decisions 289 and 1965). Repair and Improve never
        /// run together (decision 271).
        var canRepair: Bool {
            session != nil && !isRepairing && !isImproving && !isDragging && mode == .edit && !isFindingRoom
                && !isSheetUp()
        }

        /// Whether Improve may start, on the same terms as `canRepair`.
        var canImprove: Bool { canRepair }

        func proposeRepair() async {
            guard canRepair, let selectedRoom, let activeVariant, let session else { return }
            let key = StudioModel.key(selectedRoom, activeVariant)
            let layout = session.layout
            let room = session.room
            let profile = session.profile
            let options = RepairOptions(
                batchSize: 2, snapsRugs: profile?.allowsRugsOffDirections != true,
                extraYaws: profile?.allowsAngledFurniture == true)
            isRepairing = true
            repairProposal = nil
            let repairer = self.repairer
            let result = await Task.detached(priority: .userInitiated) {
                await repairer(room, layout, profile, options)
            }.value
            isRepairing = false
            // Compare All, Products and the import mode show no proposal (decision 1968).
            guard StudioModel.key(self.selectedRoom ?? "", self.activeVariant ?? "") == key, mode == .edit else {
                return
            }
            guard !isSheetUp() else {
                notice = Notice(
                    message: "A sheet was open when repair finished, so its result was dropped; repair it again.")
                return
            }
            guard self.session?.layout == layout, self.session?.profile == profile else {
                let changed = self.session?.layout == layout ? "Your taste targets" : "The layout"
                notice = Notice(
                    message: "\(changed) changed while repair ran, so its result was dropped; repair it again.")
                return
            }
            repairBasis = (key, layout)
            repairLockedCount = layout.items.filter(\.locked).count
            repairProposal = result
        }

        /// Replaces the layout with the proposal's as one undoable step named "Repair", actor `.solver`, once the edits
        /// queued before it have landed. A rejection, or a layout changed since the proposal, changes nothing and says
        /// why.
        func acceptRepair() async {
            guard repairProposal != nil else { return }
            // An edit queued before the click lands first; one that changes the layout drops the proposal, with its
            // notice, so the repair cannot overwrite it (decision 266).
            await waitForQueuedCommits()
            guard let proposal = repairProposal else { return }
            guard let basis = repairBasis, let selectedRoom, let activeVariant,
                basis.key == StudioModel.key(selectedRoom, activeVariant), session?.layout == basis.layout
            else {
                notice = Notice(message: "The layout changed since the repair was proposed; repair it again.")
                dismissRepair()
                return
            }
            guard let repaired = proposal.layout else {
                let reason = proposal.rejection.map { ProblemText.namingRules($0.message) }
                notice = Notice(message: reason ?? "Repair found no layout.")
                return
            }
            dismissRepair()
            _ = await commit(source: .other) { session throws(EditSessionError) in
                try session.replace(with: repaired, named: "Repair", actor: .solver)
            }
        }

        func dismissRepair() {
            repairProposal = nil
            repairBasis = nil
        }

        // MARK: Improve

        /// Looks for a layout with a higher soft score by the solver's local search from the session's layout
        /// (`improver`, `LayoutImprover` by default; decision 271), off the main actor, under the session's profile. The
        /// proposal is shown in the improve sheet; a result that arrives after the variant or its layout changed is
        /// dropped, and a search under way is canceled, and stops, when the room, the variant or the mode changes. It
        /// does not start while Repair runs or is proposed, nor while another search runs.
        func proposeImprovement() async {
            guard canImprove, let selectedRoom, let activeVariant, let session else { return }
            let key = StudioModel.key(selectedRoom, activeVariant)
            let layout = session.layout
            let room = session.room
            let profile = session.profile
            isImproving = true
            improvementProposal = nil
            improvementBasis = nil
            let improver = self.improver
            let task = Task.detached(priority: .userInitiated) { () -> Improvement? in
                improver(room, layout, profile)
            }
            improveTask = task
            let result = await task.value
            guard improveTask == task else { return }
            improveTask = nil
            isImproving = false
            guard !task.isCancelled, StudioModel.key(self.selectedRoom ?? "", self.activeVariant ?? "") == key,
                mode == .edit
            else { return }
            guard !isSheetUp() else {
                notice = Notice(
                    message: "A sheet was open when Improve finished, so its result was dropped; improve it again.")
                return
            }
            guard self.session?.layout == layout, self.session?.profile == profile else {
                let changed = self.session?.layout == layout ? "Your taste targets" : "The layout"
                notice = Notice(
                    message: "\(changed) changed while Improve ran, so its result was dropped; improve it again.")
                return
            }
            guard let result else {
                // Improve holds a closet's items, so one that fails a hard rule leaves it nothing to propose.
                let failing = ClosetRegions.failingClosets(in: session.report, of: room.room)
                notice = Notice(
                    message: failing.isEmpty
                        ? "Improve found no nearby layout that scores higher." : ClosetText.improveNeeds(failing))
                return
            }
            improvementBasis = (key, layout)
            improvementLockedCount = layout.items.filter(\.locked).count
            improvementProposal = result
        }

        /// Replaces the layout with the proposal's as one undoable step named "Improve", actor `.solver`, once the edits
        /// queued before it have landed. A layout changed since the proposal changes nothing and says why.
        func acceptImprovement() async {
            guard improvementProposal != nil else { return }
            await waitForQueuedCommits()
            guard let proposal = improvementProposal else { return }
            guard let basis = improvementBasis, let selectedRoom, let activeVariant,
                basis.key == StudioModel.key(selectedRoom, activeVariant), session?.layout == basis.layout
            else {
                notice = Notice(message: "The layout changed since Improve proposed a change; improve it again.")
                dismissImprovement()
                return
            }
            dismissImprovement()
            _ = await commit(source: .other) { session throws(EditSessionError) in
                try session.replace(with: proposal.layout, named: "Improve", actor: .solver)
            }
        }

        func dismissImprovement() {
            improvementProposal = nil
            improvementBasis = nil
        }

        /// Stops an improvement under way: its result is dropped when it arrives.
        func cancelImprovement() {
            improveTask?.cancel()
            improveTask = nil
            isImproving = false
        }

        typealias Work = @Sendable (inout EditSession) throws(EditSessionError) -> EditOutcome?

        /// Runs `work` on a copy of the active session off the main actor, after every commit queued before it, and
        /// keeps the result in that variant's session unless the session was read again meanwhile. It updates that
        /// variant's badge when its room is shown, and sets the notice and the delta only when that variant is still
        /// the one shown.
        /// `target` names the room and variant to commit to, for an edit asked for before the call, such as a drag's
        /// release (decision 302); without it, the active one. `source` says whether it is the person's own edit, for
        /// the taste log (decision 1246).
        @discardableResult
        func commit(
            to target: CommitTarget? = nil, source: CommitSource = .hand, _ work: @escaping Work
        ) async -> EditOutcome? {
            // The variant active when the edit was asked for, whatever is selected by the time it runs.
            guard let target = target ?? activeTarget else { return nil }
            return await enqueueCommit(
                resolving: { (target, nil) }, editing: StudioModel.key(target.room, target.variant), source: source,
                work
            ).value
        }

        /// Queues `work` behind every commit queued before it and returns its task. `resolve`, called when its turn
        /// comes, names the room and variant to commit to and any plan for a room-type step (decision 330); `nil`
        /// commits nothing. `showsDroppedStep` shows a dropped room-type step's notice, for an undo or a redo.
        private func enqueueCommit(
            resolving resolve: @escaping @MainActor () -> (CommitTarget, RoomStepPlan?)?, editing edited: String? = nil,
            source: CommitSource, showsDroppedStep: Bool = false, _ work: @escaping Work
        ) -> Task<EditOutcome?, Never> {
            let previous = commits
            queuedCommitCount += 1
            if let edited { waitingEdits[edited, default: 0] += 1 }
            let task = Task<EditOutcome?, Never> { [weak self] in
                await previous?.value
                var held: Notice?
                if let self, let edited {
                    held = self.takeHeldNotice(for: edited)
                    let left = self.waitingEdits[edited, default: 1] - 1
                    self.waitingEdits[edited] = left > 0 ? left : nil
                }
                defer { self?.queuedCommitCount -= 1 }
                // Nothing is written while the house is moved, so no edit is left behind in its old folder
                // (decision 755). A playbook read again writes nothing, so it is let through.
                guard let self, source == .playbook || !self.isMovingHouse, let resolved = resolve() else {
                    return nil
                }
                let (target, plan) = resolved
                let selectedRoom = target.room
                let activeVariant = target.variant
                let key = StudioModel.key(selectedRoom, activeVariant)
                guard let session = self.sessions[key] else { return nil }
                let generation = self.sessionGenerations[key, default: 0]
                let (updated, result, event) = await Task.detached(priority: .userInitiated) {
                    var copy = session
                    do throws(EditSessionError) {
                        let outcome = try work(&copy)
                        let event = copy.takeRoomEvent()
                        return (copy, Result<EditOutcome?, EditSessionError>.success(outcome), event)
                    } catch {
                        return (copy, .failure(error), nil)
                    }
                }.value
                guard self.sessionGenerations[key, default: 0] == generation else { return nil }
                self.sessions[key] = updated
                if let reversal = self.sessions[key]?.takeProposalReversal() {
                    self.settledProposals[reversal.id] = reversal.undone ? .undone : .kept
                }
                // A design run's card speaks of the layout as it now is (decision 1234).
                if session.layout != updated.layout {
                    self.cardLayoutChanged(room: selectedRoom, variant: activeVariant)
                }
                // The sidebar says where each piece stands, whatever moved it there: an undo, a restore, a removal.
                if PiecePlacements.differ(session.layout, updated.layout) {
                    self.refreshPlacements(ofRoom: selectedRoom)
                }
                self.tasteCommitted(
                    from: session, to: updated, room: selectedRoom, variant: activeVariant, source: source)
                // The selection never names an item the layout shown no longer holds (decision 620).
                if self.selectedRoom == selectedRoom && self.activeVariant == activeVariant {
                    self.selection.keep(in: updated.layout)
                }
                self.anchoredLayoutChanged(room: selectedRoom, variant: activeVariant)
                // A room type changed, undone or redone here is the room's, so every session of the room takes it, with
                // the step on its undo (decision 291).
                if let event {
                    self.roomTypeChanged(event, to: updated.room.room.roomType, slug: selectedRoom, committedBy: key)
                    // Built-ins put back or taken out again are every layout's too, and what was drawn of the room is
                    // drawn again (decision 1911). This is the queue's own turn, so the room is taken here.
                    if case .builtIns = event.step.change, session.room.room != updated.room.room {
                        self.openRoomTakes(updated.room, slug: selectedRoom)
                        await self.adoptRoom(updated.room, slug: selectedRoom)
                    }
                }
                // A drag begun while this edit was queued moves on the layout that includes it (decision 262).
                self.rebaseDrag(for: key, session: updated)
                // The badge belongs to the variant committed, whatever is shown; the notice and the delta speak of
                // what is on screen, so they are set only while that variant, or the layout an undo or redo of a
                // room-type step showed in its place (decision 330), is still the one shown.
                self.updateEntry(from: updated, room: selectedRoom)
                let committerShown = self.selectedRoom == selectedRoom && self.activeVariant == activeVariant
                let originShown =
                    plan?.reveals == true && self.selectedRoom == selectedRoom && self.activeVariant == plan?.origin
                if committerShown || originShown {
                    self.finish(result, before: session, after: updated, target: target, keeping: held)
                    if showsDroppedStep, let message = updated.droppedStepNotice ?? updated.roomStepNotice {
                        self.notice = Notice(message: message)
                    } else if showsDroppedStep, let event, case .builtIns = event.step.change {
                        // The layouts named after the last one may pass again.
                        self.notice = nil
                    }
                }
                if let plan, let event, event.step.id == plan.step.id {
                    // An undo that showed the layout that made the step hands it its redo, so Redo there writes it
                    // again (decision 330).
                    if plan.reveals, case .undone = event,
                        self.sessions[key]?.handOverRedo(of: plan.step) == true
                    {
                        self.sessions[StudioModel.key(selectedRoom, plan.origin)]?.takeRedo(plan.step)
                    }
                    if !plan.reveals, committerShown,
                        let message = StudioModel.roomStepNotice(event, origin: plan.origin)
                    {
                        let shown = Notice(message: message)
                        self.notice = shown
                        self.heldNotice = self.waitingEdits[key].map { HeldNotice(notice: shown, key: key, edits: $0) }
                    }
                }
                // An improvement proposed for, or searching from, the layout this commit changed no longer applies to it.
                if let basis = self.improvementBasis, basis.key == key, basis.layout != updated.layout {
                    self.dismissImprovement()
                    self.notice = Notice(
                        message: "The layout changed, so the change Improve proposed was dropped; improve it again.")
                }
                // A repair proposed for the layout this commit changed no longer applies to it.
                if let basis = self.repairBasis, basis.key == key, basis.layout != updated.layout {
                    self.dismissRepair()
                    self.notice = Notice(
                        message: "The layout changed, so the repair proposed for it was dropped; repair it again.")
                }
                return try? result.get()
            }
            commits = Task { _ = await task.value }
            return task
        }

        /// Everything that holds the room `slug` takes `room` after an answer changed it (decision 363): the open room
        /// when it is `slug`, and every session of it, selected or not, which checks its layout against the room and
        /// rescores it (`EditSession.adoptRoom`) off the main actor; a session whose layout no longer fits is read
        /// again. The style fits, Compare All's table and the repair and improve proposals are dropped, the plans and
        /// thumbnails built again, and the sidebar's rooms read again.
        ///
        /// The sessions take the room in the commit queue, after every edit asked for before this call and before every
        /// one asked for after it, so neither is lost to the other (decision 1563). A caller may wait for the queue
        /// before the call, but must not call this from work the queue runs, which would wait for itself.
        ///
        /// `step`, a change of its built-ins, goes on every session's undo with the room (decision 1911).
        func roomChanged(to room: PreparedRoom, slug: String, step: RoomStep? = nil) async {
            // At once, so a layout opened from here on opens in the new room.
            openRoomTakes(room, slug: slug)
            let previous = commits
            queuedCommitCount += 1
            let adoption = Task { [weak self] in
                await previous?.value
                await self?.adoptRoom(room, slug: slug, step: step)
                self?.queuedCommitCount -= 1
            }
            commits = adoption
            await adoption.value
        }

        private func openRoomTakes(_ room: PreparedRoom, slug: String) {
            if openRoom?.slug == slug { openRoom?.room = room }
        }

        /// `room` with the type `room.json` holds now, when a change of type landed after `room` was read from it.
        private func withLatestType(_ room: PreparedRoom, slug: String) -> PreparedRoom {
            let type = room.room.roomType
            guard sessions.contains(where: { $0.key.hasPrefix("\(slug)/") && $0.value.room.room.roomType != type }),
                let stored = try? house.store(forRoom: slug).room()
            else { return room }
            return room.withRoomType(stored.roomType)
        }

        /// `roomChanged(to:slug:)`'s turn in the commit queue.
        private func adoptRoom(_ read: PreparedRoom, slug: String, step: RoomStep? = nil) async {
            let room = withLatestType(read, slug: slug)
            openRoomTakes(room, slug: slug)
            let keys = sessions.keys.filter { $0.hasPrefix("\(slug)/") }
            for key in keys {
                guard let session = sessions[key] else { continue }
                let generation = sessionGenerations[key, default: 0]
                var adopted = await Task.detached(priority: .userInitiated) {
                    var copy = session
                    do throws(EditSessionError) {
                        try copy.adoptRoom(room)
                        return Optional(copy)
                    } catch {
                        return nil
                    }
                }.value
                // Dropped, or read again from disk in the new room, meanwhile: no commit does that, but Reload may.
                guard sessionGenerations[key, default: 0] == generation else { continue }
                // The playbook may have been read again meanwhile, and the copy still have the profiles before it
                // (decision 1250).
                adopted?.adoptProfiles(StudioModel.profiles(in: playbook))
                if let step {
                    if key == activeKey { adopted?.pushRoomStep(step) } else { adopted?.adopt(.changed(step)) }
                }
                if let adopted {
                    sessions[key] = adopted
                    if adopted.profile != session.profile, key == activeKey { lastDelta = nil }
                    if let variant = key.split(separator: "/").last {
                        anchoredLayoutChanged(room: slug, variant: String(variant))
                    }
                } else {
                    sessions[key] = nil
                }
                sessionGenerations[key, default: 0] += 1
                scenes[key] = nil
                if let adopted, selectedRoom == slug {
                    updateEntry(from: adopted, room: slug)
                    refreshThumbnail(of: adopted, room: slug)
                }
            }
            fitCache = nil
            galleryFits = nil
            // An answer still being written when Compare All opened: its table is built again in the new room, once this
            // turn of the queue is over (decision 1967).
            if mode == .compareAll {
                Task { await rebuildComparison() }
            } else {
                comparison = nil
            }
            dismissRepair()
            dismissImprovement()
            cardLayoutChanged(room: slug)
            if selectedRoom == slug, let openRoom {
                // Variants not open are scored again from disk against the new room.
                let closed = variants.map(\.id).filter { sessions[StudioModel.key(slug, $0)] == nil }
                if !closed.isEmpty { evaluateVariants(closed, store: openRoom.store, room: room, slug: slug) }
                // Products checks its products in the new room (decision 1231).
                productsLayoutChanged()
            }
            reloadRoom(slug)
        }

        /// Whether the layout's edits are off: in Compare All, Products or the import mode, or while the piece picker
        /// or the Send sheet is up (decision 398), or a room is being deleted (decision 724).
        var editsAreOff: Bool {
            mode != .edit || undoIsBlocked
        }

        /// Whether the Edit menu's Undo and Redo are off for the layout: as `editsAreOff`, but on in Products, whose
        /// Resize to Fit It and Use for… are steps to undo (decision 1233).
        var undoIsOff: Bool {
            (mode != .edit && mode != .products) || undoIsBlocked
        }

        private var undoIsBlocked: Bool {
            piecePicker != nil || sendState != nil || isDeletingRoom || isMovingHouse
        }

        /// Gives every other open session of the room `slug` the room-type event of the session `key` (the type it left
        /// and the step on or off its undo), and the open room the type `roomType`, and reads the sidebar's row of the room
        /// again for its type and gap count.
        private func roomTypeChanged(
            _ event: RoomEvent, to roomType: RoomType, slug: String, committedBy key: String
        ) {
            if let current = openRoom, current.slug == slug { openRoom?.room = current.room.withRoomType(roomType) }
            for (other, var session) in sessions where other != key && other.hasPrefix("\(slug)/") {
                session.adopt(event)
                sessions[other] = session
            }
            reloadRoom(slug)
        }

        /// `layout` without its proposed finishes or coverings and, when `reference` is given, with `reference`'s
        /// provenance but its own profile: what an undo or a redo can change that a score reads.
        nonisolated static func scoredPart(of layout: Layout, like reference: Layout? = nil) -> Layout {
            var part = layout.withoutProposals()
            if let reference {
                part.provenance = reference.provenance
                part.provenance.profileID = layout.provenance.profileID
            }
            return part
        }

        /// Says what a commit to `target` did. `held` is a notice an applied edit leaves up (decision 1537).
        func finish(
            _ result: Result<EditOutcome?, EditSessionError>, before: EditSession, after: EditSession,
            target: CommitTarget, keeping held: Notice? = nil
        ) {
            // Products' plan is built again after every edit, undo and redo that changed the layout; a refused one, or
            // a room type, which no check reads, builds nothing (decision 1231).
            if before.layout != after.layout { productsLayoutChanged() }
            switch result {
            case .success(.refused(let refusal)):
                notice = Notice(message: refusal.message)
            case .success(.invalid(let issues)):
                let problems = issues.map(\.problem).joined(separator: "; ")
                notice = Notice(message: "The edit was not applied: the layout would not be valid (\(problems)).")
            case .success(.applied(let delta)):
                lastDelta = delta
                if held == nil || notice != held { notice = nil }
            case .success(nil):
                // An undo or a redo: what changed, when anything did. A proposal of finishes changes no score, so a
                // change of it alone, with the provenance every commit stamps, leaves the last change shown (decision
                // 767).
                guard
                    StudioModel.scoredPart(of: before.layout)
                        != StudioModel.scoredPart(of: after.layout, like: before.layout)
                else {
                    // The playbook read again: the last change was judged under the profile before it (decision 1250).
                    if before.profile != after.profile { lastDelta = nil }
                    return
                }
                lastDelta = ReportDelta(before: before.report, after: after.report)
                notice = nil
            case .failure(let error):
                switch error {
                case .changedOnDisk, .unconfirmedSave:
                    notice = Notice(message: error.description, offersReload: true, reloads: target)
                case .store:
                    notice = Notice(message: error.description)
                }
            }
        }

        // MARK: Compare All

        static let maximumPinned = 3

        /// Switches to Compare All and builds its table off the main actor: every variant of the room, each from its
        /// open session when it has one (else as stored) and judged under its own profile, after every commit queued
        /// before it has landed. A variant that cannot be read is left out. Pins the active layout and the two others
        /// with the best plain scores, valid ones first. `prebuilt` skips the build, for tests that share one table.
        func enterCompareAll() async {
            await enterCompareAll(prebuilt: nil)
        }

        /// Whether Compare All may open: a room is selected, no drag is under way, and the window is not in the import
        /// mode, which only Done leaves, since it settles what changed in the open room meanwhile (decision 1967).
        var canCompareAll: Bool {
            selectedRoom != nil && !isDragging && mode != .importing
        }

        /// Builds Compare All's table again, for a layout, the room or the targets changed under it, keeping the pins
        /// of a table that was up. Nothing outside Compare All.
        func rebuildComparison() async {
            guard mode == .compareAll else { return }
            let pinned = comparison == nil ? nil : pinnedVariants
            await enterCompareAll()
            guard mode == .compareAll, let pinned, let columns = comparison?.columns.map(\.id) else { return }
            pinnedVariants = pinned.filter(columns.contains)
        }

        func enterCompareAll(prebuilt: (table: ComparisonTable, layouts: [String: Layout])?) async {
            guard let openRoom, mode != .importing else { return }
            closePiecePicker()
            cancelDrag()
            cancelAdding()
            dismissRepair()
            cancelImprovement()
            dismissImprovement()
            cancelFindingRoom()
            comparisonTask?.cancel()
            mode = .compareAll
            comparisonGeneration += 1
            let generation = comparisonGeneration
            comparison = nil
            comparisonLayouts = [:]
            comparisonArrivals = []
            pinnedScenes = [:]
            // An edit asked for before Compare All belongs in its table.
            await waitForQueuedCommits()
            guard mode == .compareAll, selectedRoom == openRoom.slug, comparisonGeneration == generation else { return }
            let built: (table: ComparisonTable, layouts: [String: Layout])
            if let prebuilt {
                built = prebuilt
            } else {
                let names: [String]
                do {
                    names = try openRoom.store.manifest().variants.map(\.name)
                } catch {
                    leaveCompareAll()
                    notice = Notice(message: error.description)
                    return
                }
                let opened = Dictionary(
                    uniqueKeysWithValues: names.compactMap { name in
                        sessions[StudioModel.key(openRoom.slug, name)].map { (name, $0.layout) }
                    })
                let store = openRoom.store
                let room = openRoom.room
                let playbook = playbook
                let task = Task.detached(priority: .userInitiated) {
                    var layouts: [String: Layout] = [:]
                    var inputs: [ComparisonInput] = []
                    for name in names {
                        guard !Task.isCancelled else { break }
                        guard let layout = opened[name] ?? (try? store.layout(variant: name)) else { continue }
                        layouts[name] = layout
                        inputs.append(
                            ComparisonInput(
                                variant: name, layout: layout, profile: StudioModel.profile(for: layout, in: playbook)))
                    }
                    return (table: Comparison.build(room: room, inputs: inputs), layouts: layouts)
                }
                comparisonTask = task
                built = await task.value
            }
            // The person may have left, or chosen another room, while the table was built.
            guard mode == .compareAll, selectedRoom == openRoom.slug, comparisonGeneration == generation else { return }
            comparison = built.table
            comparisonLayouts = built.layouts
            // Valid layouts before invalid ones, then the best plain scores (decision 264).
            let others = built.table.columns.filter { $0.id != activeVariant }
                .enumerated()
                .sorted { a, b in
                    (a.element.isValid ? 1 : 0, a.element.plainScore, -a.offset)
                        > (b.element.isValid ? 1 : 0, b.element.plainScore, -b.offset)
                }
                .prefix(StudioModel.maximumPinned - 1)
                .map(\.element.id)
            pinnedVariants = (activeVariant.map { [$0] } ?? []) + others
            if let selectedRule, !built.table.rows.contains(where: { $0.id == selectedRule }) {
                self.selectedRule = nil
            }
            for variant in comparisonArrivals where !built.layouts.keys.contains(variant) {
                await addToComparison(variant, room: openRoom.slug)
            }
        }

        /// Adds the column of a layout a run saved in the room `slug` to Compare All's table, judged as the others are,
        /// the pins and the order as they were (decision 1648). Nothing outside Compare All or in another room.
        func addToComparison(_ variant: String, room slug: String) async {
            guard mode == .compareAll, let openRoom, openRoom.slug == slug, selectedRoom == slug else { return }
            guard comparison != nil else {
                comparisonArrivals.append(variant)
                return
            }
            let generation = comparisonGeneration
            let store = openRoom.store
            let room = openRoom.room
            let playbook = playbook
            let opened = sessions[StudioModel.key(slug, variant)]?.layout
            let added = await Task.detached(priority: .userInitiated) { () -> (ComparisonTable, Layout)? in
                guard let layout = opened ?? (try? store.layout(variant: variant)) else { return nil }
                let input = ComparisonInput(
                    variant: variant, layout: layout, profile: StudioModel.profile(for: layout, in: playbook))
                return (Comparison.build(room: room, inputs: [input]), layout)
            }.value
            guard let (column, layout) = added, comparisonGeneration == generation, mode == .compareAll,
                let table = comparison
            else { return }
            comparison = table.adding(column)
            comparisonLayouts[variant] = layout
        }

        /// Returns to editing the active layout, its undo as it was; a table still being built is canceled.
        func leaveCompareAll() {
            comparisonTask?.cancel()
            comparisonTask = nil
            mode = .edit
            comparison = nil
            comparisonLayouts = [:]
            pinnedScenes = [:]
        }

        /// Leaves Compare All to edit `variant` (a double click on its column).
        func edit(_ variant: String) {
            leaveCompareAll()
            selectVariant(variant)
        }

        /// Pins `variant`, unpinning the earliest pinned when three already are, or unpins it.
        func togglePin(_ variant: String) {
            if let index = pinnedVariants.firstIndex(of: variant) {
                pinnedVariants.remove(at: index)
            } else {
                pinnedVariants.append(variant)
            }
        }

        /// The table's rows in the order shown: catalog order, or by difference.
        var displayedRows: [ComparisonTable.Row] {
            guard let comparison else { return [] }
            return sortsByDifference ? comparison.sortedByDifference().rows : comparison.rows
        }

        /// The table's columns in the order shown, as indices into `comparison.columns` (and each row's cells): the
        /// pinned layouts first in pin order, so the one edited sits under the first plan, then the rest, valid ones
        /// first, by plain score (decision 265). The table itself keeps the project's order.
        var displayedColumns: [Int] {
            guard let columns = comparison?.columns else { return [] }
            let pinned = pinnedVariants.compactMap { variant in columns.firstIndex { $0.id == variant } }
            let rest = columns.indices.filter { !pinned.contains($0) }
                .sorted { a, b in
                    (columns[a].isValid ? 1 : 0, columns[a].plainScore, -a)
                        > (columns[b].isValid ? 1 : 0, columns[b].plainScore, -b)
                }
            return pinned + rest
        }

        /// A column of the table by variant.
        func comparisonColumn(_ variant: String) -> ComparisonTable.Column? {
            comparison?.columns.first { $0.id == variant }
        }

        /// What the items of the layout shown are called, as on its plan (decision 1887).
        var itemNames: PlanItemNames {
            displayedLayout.map { PlanItemNames(layout: $0, pieceNames: pieceDrawing.names) } ?? PlanItemNames()
        }

        /// The same for a layout Compare All shows.
        func comparedItemNames(_ variant: String) -> PlanItemNames {
            comparisonLayouts[variant].map { PlanItemNames(layout: $0, pieceNames: pieceDrawing.names) }
                ?? PlanItemNames()
        }

        /// The part of the pinned plans each pane fits: the room's own drawing at Compare All's options grown to hold
        /// every pinned plan's items and hard failures, as `canvasRegion` (decision 303), so the plans fill their panes
        /// and keep one scale; `nil` with nothing pinned.
        var pinnedRegion: PlanScene.Rect? {
            guard !pinnedVariants.isEmpty else { return nil }
            return fittedRegion(
                options: StudioModel.compareOptions,
                key: "pinned|\(selectedRule?.rawValue ?? "")|" + pinnedVariants.joined(separator: "|"),
                layouts: pinnedVariants.compactMap { comparisonLayouts[$0] },
                scenes: { self.pinnedVariants.compactMap(self.pinnedScene(for:)) })
        }

        /// A layout's plan in Compare All: with a rule selected, that rule's findings alone with every clearance and
        /// walkway drawn, passing or not; otherwise the full report as the canvas draws it. Built once per variant and
        /// rule.
        func pinnedScene(for variant: String) -> PlanScene? {
            guard let comparison, let layout = comparisonLayouts[variant], let room = openRoom?.room.room else {
                return nil
            }
            if let cached = pinnedScenes[variant], cached.rule == selectedRule, cached.drawing == pieceDrawing {
                return cached.scene
            }
            var options = StudioModel.compareOptions
            options = pieceDrawing.applied(to: options)
            let report: RuleReport?
            if let selectedRule {
                report = comparison.report(column: variant, onlyRule: selectedRule)
                options.showClearances = .all
            } else {
                report = comparisonColumn(variant)?.report
            }
            let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
            pinnedScenes[variant] = (selectedRule, pieceDrawing, scene)
            return scene
        }

        static func key(_ slug: String, _ variant: String) -> String {
            "\(slug)/\(variant)"
        }
    }
#endif
