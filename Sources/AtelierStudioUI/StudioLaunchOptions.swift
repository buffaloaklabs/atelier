#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What the app was asked to open, from its command line: the house, a room, a layout and a reference, Compare All
    /// and its selected rule, an edit to make, a room type to set, the style gallery, and a screenshot to write before
    /// quitting, for UI checks (`just mac-app-shots`).
    struct StudioLaunchOptions: Sendable, Equatable {
        /// `--house <dir>`: open this house in place of `House.standardURL()`.
        var house: URL?
        /// `--fixture-house <dir>`: build `FixtureHouse` there and open it.
        var fixtureHouse: URL?
        /// `--room <slug>`
        var room: String?
        /// `--layout <variant>`
        var layout: String?
        /// `--reference <variant>`
        var reference: String?
        /// `--compare-all`
        var compareAll: Bool
        /// `--rule <rule-id>`: with `--compare-all`, the rule whose row is selected.
        var rule: String?
        /// `--improve`: run Improve on the layout at launch, so a screenshot shows its sheet.
        var improve = false
        /// `--room-type <type>`: give the room this type at launch, as the inspector's Type picker would, so a
        /// screenshot shows the sidebar and the inspector after the change (`livingRoom`, …, `unspecified`).
        var roomType: RoomType?
        /// `--finishes <file.json>`: give the room and the layout the finishes in the file at launch, the room's as an
        /// answer and the layout's as an edit, so a screenshot shows them (decision 768). Needs `--room` and
        /// `--fixture-house` (decision 1274).
        var finishes: URL?
        /// `--finish-sheet <floor|walls|proposed-floor|proposed-walls>[@<wall-id>]`: open the finish sheet at launch,
        /// the wall's row selected and highlighted (decision 768). Needs `--room`.
        var finishSheet: FinishSheetLaunch?
        /// `--paint-page <file.page.json>`: the finish sheet's form reads this saved page as the sheet shows, through a
        /// stand-in loader, so no launch loads a page (decision 838). Needs `--finish-sheet`.
        var paintPage: URL?
        /// `--nix-reading <file.txt>`: the finish sheet's form reads a Nix reading as the sheet shows, its lines this
        /// made-up text through a stand-in reader, so no launch runs Vision (decision 859). Needs `--finish-sheet`.
        var nixReading: URL?
        /// `--wall-image <walls|wall-id>`: give the room's walls, or one wall, a made-up wallpaper drawn at launch
        /// (decision 829). Needs `--room` and `--fixture-house` (decision 1200).
        var wallImage: String?
        /// `--rug-image <item-id>`: give that rug a made-up rug image drawn at launch, which makes it the piece
        /// `made-up-rug` (decision 829). Needs `--room` and `--fixture-house` (decision 1200).
        var rugImage: String?
        /// `--art-photo <item-id>`: give that wall art the new piece `made-up-art` and open its sheet with a made-up
        /// framed photo entered, as if dropped, its crop proposed; nothing but the piece is written (decision 1200).
        /// Needs `--room` and `--fixture-house`.
        var artPhoto: String?
        /// `--art-image <item-id>`: give that wall art the new piece `made-up-art` with a made-up picture stored as its
        /// image, as the sheet's Save stores a crop (decision 1200). Needs `--room` and `--fixture-house`.
        var artImage: String?
        /// `--surface-page <file.page.json>`: the finish sheet's tile area reads this saved wallpaper, tile or plank
        /// page as the sheet shows, through a stand-in loader, each swatch it names a made-up one from a stand-in
        /// transport (`StudioLaunch.scriptedSwatchTransport(for:)`), so no launch reaches an address (decision 1192).
        /// Needs `--finish-sheet`.
        var surfacePage: URL?
        /// `--tile-correction`: once `--surface-page`'s best candidate is proposed, open the correction view over the
        /// proposal (decision 1192). Needs `--surface-page`.
        var tileCorrection = false
        /// `--tiled-finish <floor|walls>=<wallpaper|tile|planks>`, repeatable: tile the room's floor or walls with a
        /// made-up swatch at launch, its original and unit stored as the finish sheet stores them, as `--wall-image`
        /// gives a wall an image (decision 1192). Needs `--room`.
        var tiledFinishes: [TiledFinishLaunch] = []
        /// `--built-in-finish <feature-id>=<#rrggbb>`, repeatable: a made-up paint on that built-in's kind in its run,
        /// saved as the finish sheet saves it (decision 1378). Needs `--room` and `--fixture-house`.
        var builtInFinishes: [BuiltInFinishLaunch] = []
        /// `--use-sent-page <n>`: once the made-up inbox is collected, use the n-th waiting page, newest first, as a
        /// floor or wall image, as its row's Use as Floor or Wall Image… does, its swatches from the same stand-in
        /// transport as `--surface-page`'s (decision 1192). Needs `--listing-inbox` and `--room`.
        var useSentPage: Int?
        /// `--coverings <file.json>`: give the room and the layout the coverings in the file at launch, the room's as
        /// an answer and the layout's as an edit (decision 888). Needs `--room` and `--fixture-house` (decision 1274).
        var coverings: URL?
        /// `--covering-sheet <opening-id>` or `proposed@<opening-id>`: open the covering sheet at launch (decision
        /// 888). Needs `--room`.
        var coveringSheet: CoveringSheetLaunch?
        /// `--browse-coverings <words>`: open the catalog in the covering sheet, searched for the words (decision 2132).
        var browseCoverings: String?
        /// `--save-sheet <refused|changed>`: types a made-up value into the finish or covering sheet opened at launch and
        /// presses its Save, with the room's folder locked for the moment or changed as another Mac would, so the sheet
        /// shows a save that was not written (decision 1848). Needs `--fixture-house` and `--finish-sheet` or
        /// `--covering-sheet`.
        var saveSheet: SheetSaveLaunch?
        /// `--closet-sheet <closet-id>` or `add[@<opening-id|wall-id>]`: open the closet sheet at launch, to change that
        /// closet or to add one there (decision 1441). Needs `--fixture-house` and `--room`.
        var closetSheet: ClosetSheetLaunch?
        /// `--photo-piece <choose|offer|made|making|ready|piece|rug>`: New Piece from a Photo… over `--listing-script`'s
        /// services with a made-up photo, taken that far (decision 2105).
        var photoPiece: PhotoPieceLaunch?
        /// `--built-in-sheet <feature-id>[@kindInRun|@run]` or `add[@<kind>]`: open the built-in sheet at launch, to
        /// change that built-in, its kind in its run or its run, or to add one (decision 1734). Needs `--fixture-house`
        /// and `--room`.
        var builtInSheet: BuiltInSheetLaunch?
        /// `--covering-catalog <folder>`: read covering catalogs from this folder in place of the standard one.
        var coveringCatalog: URL?
        /// `--house-board <folder>`: read the house project's window board (`windows.json`, `choices.json`) from this
        /// made-up folder, shown on a room's checklist (decision 897). A launch from the command line never reads the
        /// folder chosen in Settings.
        var houseBoard: URL?
        /// `--style-gallery`: open the style gallery at launch, so a screenshot shows it.
        var styleGallery = false
        /// `--show-3d`: show the room in 3D in the canvas's place, so a screenshot shows it (decision 834). Needs
        /// `--room`.
        var showsRoom3D = false
        /// `--hide-sidebar`: open with the sidebar collapsed.
        var hidesSidebar = false
        /// `--rename-house`: open the Rename House sheet at launch, so a screenshot shows it (decision 417).
        var renameHouse = false
        /// `--new-layout`: open the New Layout sheet over `--layout` (decision 1863).
        var newLayout = false
        /// `--about-room <text>`: with `--fixture-house` and `--layout`, open About This Room with `text` in its editor
        /// (decision 2152).
        var aboutRoom: String?
        /// `--rename-layout`: open the Rename Layout sheet over `--layout` (decision 1865).
        var renameLayout = false
        /// `--delete-layout <name>@<ask|deleted|put-back|restore>`: with `--fixture-house` and `--layout` another layout,
        /// the question; the layout deleted into a folder that stands in for the Trash, with its notice; its file put back
        /// as Finder does; and the Restore a Deleted Layout sheet over it (decision 2096).
        var deleteLayout: LayoutDeletionShot?

        struct LayoutDeletionShot: Equatable, Sendable {
            enum Stop: String, Sendable {
                case ask, deleted
                case putBack = "put-back"
                case restore
            }
            var name: String
            var stop: Stop
        }
        /// `--generation-settings`: show Settings' Generation pane as a sheet over the window, so a screenshot, which
        /// writes the studio's window alone, shows it (decision 451).
        var generationSettings = false
        /// `--account-settings`: show Settings' Accounts pane as a sheet over the window, so a screenshot shows it; a
        /// screenshot launch reads a made-up account, never the owner's (decision 1181).
        var accountSettings = false
        /// `--reshow-sidebar`: with `--screenshot`, hide the sidebar and show it again once the window has drawn, as the
        /// toolbar's button would, before the window is written (decision 416).
        var reshowsSidebar = false
        /// `--screenshot <file.png>`: write the window to the file and quit.
        var screenshot: URL?
        /// `--window-size <width>x<height>`: with `--screenshot`, size the window's content to this many points before
        /// it is written, so a shot can show the plans at another size than the default 1440 by 900 (decision 419).
        var windowSize: WindowSize?
        /// `--move <item>@<x>,<z>`: move an item of the layout to a room point in meters, as a drag would, and select
        /// it, so a screenshot shows the inspector after an edit.
        var move: Move?
        /// `--drag <item>@<x>,<z>`: grab an item and hold it at a room point without letting go, so a screenshot shows
        /// the window mid-drag, with the live check's plan and banner.
        var drag: Move?
        /// `--select-rectangle <x>,<z>:<x>,<z>`: drag a selection rectangle from the first room point and hold it at the
        /// second, so a screenshot shows it (decision 1862).
        var selectRectangle: Segment?
        /// `--stand <item>=<support>` or `<item>=floor`: stand an item on another, or on the floor, at launch, as the
        /// inspector's Stands on menu would; repeatable, in order (decision 1838).
        var stands: [Stand] = []
        /// `--add-cushion <item>`: a made-up cushion added on a seat or bed of the fixture house at launch, for a
        /// screenshot (decision 1873).
        var addCushion: String?
        /// `--option-key`: with `--drag`, `--hover-piece` or `--drop-piece`, as if Option were held, so the item stands on
        /// the piece under the point (decision 1838).
        var holdsOption = false
        /// `--set-piece <item>=<piece-id>`: put a catalog piece on an item at launch, as Use in the picker would.
        var setPiece: PieceChoice?
        /// `--piece-picker <item>`: select the item and open the piece picker; `--screenshot` waits for its checks.
        var piecePicker: String?
        /// `--add <kind>@<x>,<z>`: add an item of the kind at that room point at launch, as Add Item and a click would.
        var add: Add?
        /// `--drop-piece <piece-id>@<x>,<z>`: drop a catalog piece on the plan at that room point at launch, as a drag
        /// from the sidebar would (decision 494).
        var dropPiece: PiecePoint?
        /// `--hover-piece <piece-id>@<x>,<z>`: show the plan as it is while a piece is dragged over that room point,
        /// without dropping it, so a screenshot shows the drag's highlight (decision 494).
        var hoverPiece: PiecePoint?
        /// `--add-to-room <piece-id>`: put a catalog piece where the rules find room at launch, as a piece row's Add to
        /// Room would (decision 494).
        var addToRoom: String?
        /// `--edit-piece <piece-id>`: open the piece sheet for a piece of the catalog.
        var editPiece: String?
        /// `--piece-model <piece-id>`: attach a made-up textured chair, scaled to the piece's size, to a piece of the
        /// catalog at launch, so the piece sheet's screenshot draws a textured model (decision 682).
        var pieceModel: String?
        /// `--piece-search <text>`: type `text` in the search field over the pieces (decision 1416).
        var pieceSearch: String?
        /// `--delete-piece <piece-id>`: ask to delete a piece of the catalog, as its row's Delete Piece… does, so a
        /// screenshot shows the confirmation; nothing is deleted (decision 665).
        var deletePiece: String?
        /// `--delete-room <slug>`: ask to delete a room of the house, as its row's Delete Room… does, so a screenshot
        /// shows the confirmation; nothing is deleted (decision 722).
        var deleteRoom: String?
        /// `--attach-room <slug>`: open Attach to a Room as a Closet… for a room of the house, as its row's menu does;
        /// nothing is attached. With `--import` the room is one `--add-found` adds, and the import mode ends first
        /// (decision 1325).
        var attachRoom: String?
        /// `--piece-proposal <file.json>`: open a new piece's sheet with the file's `PieceFormProposal` applied, as if
        /// a model had proposed it, so a screenshot shows the marks without a model call.
        var pieceProposal: URL?
        /// `--import <path>`: read a `plan.xml`, its folder, or a capture into an import record and show it.
        var importPath: URL?
        /// `--select-found <index>`: select that found room of the import shown.
        var selectFound: Int?
        /// `--add-sheet`: with `--select-found`, open that room's Add as New Room… sheet; nothing is added (decision 1325).
        var addSheet = false
        /// `--ask-removal`: with `--built-in-sheet` on a stored built-in, or `--answer-row` on a closet, open its Remove
        /// question; nothing is removed (decision 1819).
        var askRemoval = false
        /// `--show-closets`: open the inspector's list of the room's closets (decision 1819).
        var showClosets = false
        /// `--add-found <index>=<name>`: add that found room with the file's ceiling height and no type, the closets
        /// MagicPlan names attached, and show its checklist. Given more than once, each room is added in turn and the
        /// last one's checklist shown.
        var addFound: [FoundChoice] = []
        /// `--no-closets`: with `--add-found`, add each room without its closets (decision 1325).
        var noClosets = false
        /// `--accept-features`: with `--add-found`, bring in the fixed objects MagicPlan places in each room, as
        /// `atelier capture magicplan --accept-features` does (decision 1378).
        var acceptFeatures = false
        /// `--attach-found <index>=<slug>`: attach that found room to the house room as a closet, after `--add-found`,
        /// and show that room's checklist (decision 1325).
        var attachFound: FoundChoice?
        /// `--annotate <slug>`: show that house room's checklist.
        var annotate: String?
        /// `--update-from <plan>`: with `--add-found`, save `SyntheticMagicPlanUpdate`'s made-up layouts into the room
        /// added, import the newer plan at this path and open the review of the room it updates (decision 1048).
        var updateFrom: URL?
        /// `--apply-update`: with `--update-from`, press Update Room once the review is read, showing the checklist after.
        var applyUpdate = false
        /// `--update-rooms <offered|first|second|done>`: with `--update-from`, a plan of several rooms (decision 2092).
        /// `offered` stops at the import with its Update button; `first` opens the first room's review; `second` updates
        /// it and shows the next one's; `done` then skips that one and stops at the one after, with the notice. `named`,
        /// which needs `--fixture-house`, first takes MagicPlan's ID off every room added but the first, as rooms added
        /// before rooms kept it are, and shows the review of the first matched by name.
        var updateRooms: UpdateRoomsStop?

        enum UpdateRoomsStop: String, Sendable { case offered, first, second, done, named }
        /// `--find-built-ins <slug>`: open Find Built-Ins in Its Plan…'s review of a room `--add-found` added (decision
        /// 1378).
        var findBuiltIns: String?
        /// `--check-feature <id>`, repeatable: check that fixed object's box, by its MagicPlan uid, in the review
        /// `--update-from` or `--find-built-ins` opens (decision 1378).
        var checkFeatures: [String] = []
        /// `--select-furniture`: select the Furniture row of the MagicPlan import shown (decision 577).
        var selectFurniture = false
        /// `--add-furniture`: add the furniture of the MagicPlan import shown as owned pieces, and show its row.
        var addFurniture = false
        /// `--answer-row <row-id>`: select a checklist row, opening its editor.
        var answerRow: String?
        /// `--preview-swing <hinged|sliding|pocket|bifold>[,<left|right>,<in|out>]`: with `--answer-row` on a door,
        /// draw that swing on the plan in place of the editor's starting one.
        var previewSwing: DoorSwing?
        // The designer conversation (decision 1218).

        /// `--conversation-script <file.json>`: the pane over `ScriptedEditParser` and this made-up script, whose pieces
        /// are added to the fixture house, so no model is called.
        var conversationScript: URL?
        /// `--say-change <item-id>=<words>`, repeatable: with `--anchored-viewer paired --dismiss-send` and
        /// `--conversation-script`, the made-up headset asks for each change in order (decision 2116).
        var saidChanges: [SaidChange] = []
        struct SaidChange: Sendable, Equatable {
            var itemID: String
            var words: String
        }
        /// `--ask <words>`, repeatable: with `--conversation-script`, ask each request in order as the pane's Send would.
        var asks: [String] = []
        /// `--keep-proposal <n>`: with `--ask`, keep the last answer's n-th proposal, counted from 1.
        var keepProposal: Int?
        /// `--lock <item-id>`: lock the item at launch, as the inspector would, before `--ask`.
        var lock: String?

        /// `--design-script <file.json>`: replace the designer, the critic and the ledger's tally with
        /// `ScriptedDesignService` over this made-up script, and the piece extraction with none, so no model is called.
        var designScript: URL?
        /// `--designer-sheet`: open the Designer sheet at launch, with the `--design-…` values.
        var designerSheet = false
        /// `--design`: start a designer run at launch with the `--design-…` values.
        var design = false
        /// `--design-brief <text>`
        var designBrief: String?
        /// `--design-styles <id,id,none>`: the styles checked, `none` for no style.
        var designStyles: [String?]?
        /// `--design-method <intent|direct>`
        var designMethod: DesignPath?
        /// `--consider-appearance <on|off>`: the Designer or Critique sheet's "Consider the room's finishes and coverings"
        /// box, as the sheet opens it when absent (decision 1273).
        var considerAppearance: Bool?
        /// `--suggest-finishes`: check the Designer sheet's "Suggest wall and floor colors" (decision 1273).
        var suggestFinishes = false
        /// `--interview <open|choice|looks|layouts|summary>`: with `--designer-sheet`, a made-up interview answered up to
        /// its first question of that form, or its summary (decision 2157).
        enum InterviewShot: String {
            case open, choice, looks, layouts, summary

            func shows(_ question: InterviewQuestion) -> Bool {
                switch (self, question.form) {
                case (.open, .open), (.choice, .choice), (.looks, .looks), (.layouts, .layouts): true
                default: false
                }
            }
        }
        var interview: InterviewShot?
        /// `--show-designed`: with `--design`, select the first layout the run saved, as a click on its card would, so a
        /// screenshot shows what it proposes (decision 1273).
        var showDesigned = false
        /// `--now <ISO 8601>`: the clock a run names its layouts by, and the date of `--ignore-finding`'s ignores.
        var now: Date?
        /// `--critique <variant,variant,…>`: start a critique of these layouts at launch.
        var critique: [String]?
        /// `--critique-sheet`: with `--critique`, leave the Critique sheet open with those layouts checked in place of
        /// starting the critique (decision 1273).
        var critiqueSheet = false
        /// `--critique-result`: open the critique's result sheet when it ends.
        var critiqueResult = false
        /// `--send-to-vision-pro`: open the Send sheet over the layout at launch (decision 393).
        var sendToVisionPro = false
        /// `--spatial-preview <none|connected|failing|hanging>`: a made-up headset in place of `SpatialPreview`, which
        /// `--send-to-vision-pro` needs, so no launch from the command line reaches a real one.
        var spatialPreview: StandInSpatialPreview.Mode?
        /// `--anchored-viewer <none|unpaired|paired|failing|hanging>`: a made-up headset for the anchored destination,
        /// chosen for the send (decision 527).
        var anchoredViewer: StandInAnchoredViewer.Mode?
        /// `--dismiss-send`: close the Send sheet once the anchored session is on, so the toolbar's item shows.
        var dismissSend = false
        /// `--appearance <light|dark>`: draw the window in this appearance whatever the system's, so a screenshot is
        /// taken in both (decision 404).
        var appearance: Appearance?
        /// `--increase-contrast`: draw as under the system's Increase Contrast.
        var increaseContrast = false
        /// `--reduce-transparency`: draw as under the system's Reduce Transparency.
        var reduceTransparency = false
        /// `--select-item <item-id>`: select an item of the layout after it opens, as a click would.
        var selectItem: String?
        /// `--show-selected`: with `--select-item`, scroll the inspector to the selected item's section, so a screenshot
        /// shows its fields (decision 1398).
        var showSelected = false
        /// `--ignore-finding <rule-id>[@<note>]`, repeatable: ignore the rule's first finding that can be ignored, as the
        /// popover's Ignore would, before `--move` (decision 1415).
        var ignoreFindings: [IgnoreFindingLaunch] = []
        /// `--ignore-popover <rule-id>`: open the Ignore… popover on the rule's first failing finding, and ignore nothing.
        var ignorePopover: String?
        /// `--show-ignored`: open the inspector's Ignored group and scroll to it.
        var showIgnored = false
        /// `--show-history`: open the inspector's History group after every other edit of the launch, and scroll to it
        /// (decision 1528).
        var showHistory = false
        /// `--undo`: with `--show-history`, undo the last edit of the launch first (decision 1773).
        var undoLast = false
        /// `--select-items <id,id,…>`: select several items of the layout after it opens, as Shift-clicks would; with
        /// `--drag` on one of them, the drag moves them together (decision 624).
        var selectItems: [String]?
        /// `--import-capture <path>`: open the capture sheet over an object capture, a folder of photos or a `.usdz`, as
        /// Import Capture… would (decision 428).
        var importCapture: URL?
        /// `--capture-processor <done|processing|failing|unsupported>`: a made-up processor in place of Object
        /// Capture, which `--import-capture` needs, so no launch from the command line runs photogrammetry.
        var captureProcessor: StandInCaptureProcessor.Mode?
        /// `--capture-turn <degrees>`: with `--import-capture`, turn the model by this much more once it is shown.
        var captureTurn: Double?
        /// `--capture-continue`: with `--import-capture`, go on to the piece sheet with the model pending.
        var captureContinue = false
        /// `--listing-script <file.json>`: scripted listing services in place of the live ones, so no launch from the
        /// command line reaches a real page, download or generation (decision 451).
        var listingScript: URL?
        /// `--listing-url <url>`: open Add from Product Page over this address, read by the script's services.
        var listingURL: URL?
        /// `--listing-stop <step>`: the step the listing goes to before the screenshot; `review` by default.
        var listingStop: ListingStop?
        /// `--listing-photo <n>`: with an offer, choose photo `n`.
        var listingPhoto: Int?
        /// `--listing-own-photo`: with an offer, add a made-up photo of the owner's, drawn at launch, as Your Photo…
        /// would (decision 1280).
        var listingOwnPhoto = false
        /// `--listing-instruction <text>`: with `--listing-stop offer`, `prepared` or `edited`, these words in the chosen
        /// photo's box, as the owner would type them, in place of the script's reading (decision 1336).
        var listingInstruction: String?
        /// `--finish-off <upholstery|legs>`: in the placing step, turn that part's finish off (decision 547).
        var finishOff: AppliedFinish.Part?
        /// `--listing-inbox <folder>`: a folder of made-up queue files collected in place of Send to Drawing Room's
        /// live inbox (decision 507).
        var listingInbox: URL?
        /// `--open-waiting <n>`: open the n-th waiting product, newest first, after collecting.
        var openWaiting: Int?

        /// Only a plain launch of the app resumes the generations pending in the catalog: any launch from the command
        /// line that names a house, a screenshot, a script or a made-up inbox does not, so none reaches Tripo
        /// (decision 645).
        var resumesPendingGenerations: Bool {
            house == nil && fixtureHouse == nil && screenshot == nil && listingScript == nil && listingRows == nil
                && listingInbox == nil && designScript == nil
        }
        /// `--piece-styles <file.json>`: made-up style readings written into the fixture house's pieces and those pieces
        /// put on items at launch, with no model call (decision 1068); needs `--fixture-house`.
        var pieceStyles: URL?
        /// `--judge-all-styles <ask|judging>`: with `--piece-styles` (and `--piece-model` for a piece to judge), a
        /// stand-in judge whose model is `stand-in`, then Judge Styles of All Pieces…'s question (`ask`) or its run held
        /// on its first call (`judging`), so no model is called (decision 1396).
        var judgeAllStyles: JudgeAllStylesShot?
        /// `--taste-script <file.json>`: a made-up taste log, ratings and accepted targets installed in a temporary
        /// folder, which the launch also reads the owner's playbook files from, so it neither reads nor writes the
        /// owner's (decision 1251); needs `--fixture-house`.
        var tasteScript: URL?
        /// `--taste-pane`: with `--taste-script`, show Settings' Taste tab as a sheet over the window.
        var tastePane = false
        /// `--taste-pane-section <accepted|not-proposed>`: with `--taste-pane`, open the tab scrolled to its end, with
        /// the Not proposed group folded (`accepted`) or unfolded (`not-proposed`), since the tab is taller than its
        /// sheet.
        var tastePaneSection: TastePaneSection?

        /// What `--taste-pane-section` shows.
        enum TastePaneSection: String {
            case accepted
            case notProposed = "not-proposed"
        }

        /// What `--judge-all-styles` shows.
        enum JudgeAllStylesShot: String, Sendable, Equatable {
            case ask, judging
        }
        /// `--suggestion-script <file.json>`: a made-up suggestion index installed in a temporary folder in place of
        /// the owner's, so no launch from the command line reads or writes it (decision 873).
        var suggestionScript: URL?
        /// `--suggest <item-id>`: with `--suggestion-script`, select the item and open Suggest… over it.
        var suggest: String?
        /// `--suggest-saved <item-id>=<piece-id>`: with `--suggestion-script`, offer a catalog piece as saved from a
        /// suggestion's import for the item, as Use for… shows it.
        var suggestSaved: SuggestSaved?
        /// `--suggest-read-size <feed-item-id>`: with `--suggest` and `--listing-script`, open the size-unknown section
        /// and start Read Size from Page on the product of that source item ID, over the script's made-up page, so no
        /// launch reaches a real one (decision 986).
        var suggestReadSize: String?
        /// `--suggest-photo`: with `--suggest`, the first suggested product's photo opened larger (decision 1540).
        var suggestPhoto = false
        /// `--suggest-auto-read`: with `--suggest` and `--listing-script`, turn on reading sizes on its own and wait until
        /// the first page is being read, over the script's made-up robots.txt and page (decision 1132).
        var suggestAutoRead = false
        /// `--not-interested <count>`: with `--suggest` or `--products`, mark that many of the products listed Not
        /// Interested, the first first, and open the list of them (decision 2100). The script's index is made up, so
        /// nothing is hidden from the owner.
        var notInterested: Int?
        /// `--catalogs-demo`: two made-up catalog plugins installed in a temporary data directory, their products
        /// indexed there (beside the suggestion script's when both are given), so no launch reads or writes the
        /// owner's plugins and none reaches the network (decision 954).
        var catalogsDemo = false
        /// `--catalogs-pane`: with `--catalogs-demo`, show Settings' Catalogs pane as a sheet over the window.
        var catalogsPane = false
        /// `--catalogs-install <folder>`: with `--catalogs-pane`, review installing the plugin in the folder, so the
        /// shot shows what the owner reads before accepting.
        var catalogsInstall: URL?
        /// `--catalogs-remove <id>`: with `--catalogs-pane`, ask whether to remove that plugin.
        var catalogsRemove: String?
        /// `--catalogs-update <id>`: with `--catalogs-pane`, publish a made-up new version of that demo plugin where it
        /// was installed from and review updating it, so the shot shows Update…'s summary (decision 1033).
        var catalogsUpdate: String?

        /// The Products flags (`ProductsLaunch.Flag`, decision 1235).
        var products = ProductsLaunch()

        struct SuggestSaved: Sendable, Equatable {
            var itemID: String
            var pieceID: String
        }
        /// `--listing-rows <file.json>`: several made-up imports at once, each a listing script, an address and the
        /// step it stops at, so a shot shows rows in different states (decision 616).
        var listingRows: URL?

        enum ListingStop: String, Sendable, Equatable, CaseIterable {
            case reading
            case review
            case offer
            /// The offer's chosen photo prepared from the words in its box, Generate offered again (decision 1336).
            case prepared
            /// The offer's chosen photo edited by the script's stand-in editor, Generate offered again (decision 1339).
            case edited
            /// The same, with other words typed since, so the edit is out of view and offered back (decision 1339).
            case editKept = "edit-kept"
            /// The edit confirmed and waiting in line behind a made-up one of another import (decision 1341).
            case editWaiting = "edit-waiting"
            case generating
            case placing
            /// The placing step's Retexture with Tripo…, its price asked (decision 568).
            case retextureOffer = "retexture-offer"
            /// The same, the made-up retexture run and compared with the Mac's finish.
            case retextureCompare = "retexture-compare"
            /// Wall art's Confirm Picture…: the piece sheet over the best photo, its crop proposed (decision 1200).
            case artCrop = "art-crop"
            case failed
        }

        enum Appearance: String, Sendable, Equatable {
            case light
            case dark
        }

        struct FoundChoice: Sendable, Equatable {
            var index: Int
            var name: String
        }

        /// `hinged,right,in`, `pocket`; a pair, `hinged,pair,in` or `bifold,pair` (decision 860).
        static func swing(_ text: String) -> DoorSwing? {
            let parts = text.split(separator: ",").map(String.init)
            guard let first = parts.first, let style = DoorSwing.Style(rawValue: first) else { return nil }
            if parts.count >= 2, parts[1] == "pair" {
                guard style == .hinged else { return parts.count == 2 ? DoorSwing(style: style, leaves: .pair) : nil }
                guard parts.count == 3, let direction = ["in": DoorSwing.Direction.inward, "out": .outward][parts[2]]
                else { return nil }
                return DoorSwing(style: .hinged, direction: direction, leaves: .pair)
            }
            if style != .hinged { return parts.count == 1 ? DoorSwing(style: style) : nil }
            guard parts.count == 3, let hand = ["left": DoorText.Hand.left, "right": .right][parts[1]],
                let direction = ["in": DoorSwing.Direction.inward, "out": .outward][parts[2]]
            else { return nil }
            return DoorSwing(style: .hinged, hinge: DoorText.hinge(for: hand), direction: direction)
        }

        struct Stand: Sendable, Equatable {
            var itemID: String
            /// `nil` for the floor.
            var supportID: String?

            /// `basket-1=dresser-1`, `basket-1=floor`.
            init?(_ text: String) {
                let parts = text.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
                itemID = parts[0]
                supportID = parts[1] == "floor" ? nil : parts[1]
            }
        }

        struct PieceChoice: Sendable, Equatable {
            var itemID: String
            var pieceID: String
        }

        /// `harbor-sofa@1.8,4.4`.
        struct PiecePoint: Sendable, Equatable {
            var pieceID: String
            var position: Vec2

            init?(_ text: String) {
                guard let move = Move(text), Piece.isValidID(move.itemID) else { return nil }
                pieceID = move.itemID
                position = move.position
            }
        }

        struct Add: Sendable, Equatable {
            var kind: FurnitureKind
            var position: Vec2

            /// `tableLamp@1.4,3.2`.
            init?(_ text: String) {
                guard let move = Move(text), let kind = FurnitureKind(rawValue: move.itemID) else { return nil }
                self.kind = kind
                position = move.position
            }
        }

        struct Move: Sendable, Equatable {
            var itemID: String
            var position: Vec2

            init(itemID: String, position: Vec2) {
                self.itemID = itemID
                self.position = position
            }

            /// `armchair-1@3.4,1.2`.
            init?(_ text: String) {
                let parts = text.split(separator: "@", maxSplits: 1)
                guard parts.count == 2, !parts[0].isEmpty else { return nil }
                let numbers = parts[1].split(separator: ",").map { Double($0) }
                guard numbers.count == 2, let x = numbers[0], let z = numbers[1], x.isFinite, z.isFinite else {
                    return nil
                }
                self.init(itemID: String(parts[0]), position: Vec2(x: x, z: z))
            }
        }

        init(
            house: URL? = nil, fixtureHouse: URL? = nil, room: String? = nil, layout: String? = nil,
            reference: String? = nil, compareAll: Bool = false, screenshot: URL? = nil
        ) {
            self.house = house
            self.fixtureHouse = fixtureHouse
            self.room = room
            self.layout = layout
            self.reference = reference
            self.compareAll = compareAll
            self.screenshot = screenshot
        }

        /// The closet options (decision 1325) write rooms of the house or ask to, so each needs `--fixture-house`,
        /// never `--house`; `--no-closets` needs `--add-found`, and `--attach-found` `--import`.
        func checkClosetOptions() throws(ParseError) {
            if askRemoval {
                let isChange = if case .change? = builtInSheet?.action { true } else { false }
                if !isChange && answerRow == nil {
                    throw .conflicting("--ask-removal", "without --built-in-sheet on a built-in or --answer-row")
                }
            }
            if showClosets { try checkRoomSheet("--show-closets", besides: (builtInSheet != nil, "--built-in-sheet")) }
            let flags = [
                (noClosets, "--no-closets"), (attachFound != nil, "--attach-found"),
                (attachRoom != nil, "--attach-room"),
            ]
            for (isSet, name) in flags where isSet && (house != nil || fixtureHouse == nil) {
                throw .conflicting(name, house != nil ? "--house" : "without --fixture-house")
            }
            if noClosets && addFound.isEmpty { throw .conflicting("--no-closets", "without --add-found") }
            guard attachFound != nil else { return }
            if importPath == nil { throw .conflicting("--attach-found", "without --import") }
            let others = [
                (selectFound != nil, "--select-found"), (selectFurniture, "--select-furniture"),
                (addFurniture, "--add-furniture"), (updateFrom != nil, "--update-from"),
            ]
            if let other = others.first(where: \.0) { throw .conflicting("--attach-found", other.1) }
        }

        /// What the window's views open by themselves, for a screenshot.
        var launchQuestion: LaunchQuestion? { askRemoval ? .removal : showClosets ? .closets : nil }

        /// The import mode's options (decision 363): `--import` and `--annotate` exclude each other and every other
        /// mode or sheet; `--room` and `--layout` say which room is selected underneath an import, and conflict with
        /// `--annotate`; `--select-found` and `--add-found` need `--import`; `--answer-row` needs `--annotate` or
        /// `--add-found`; `--preview-swing` needs `--answer-row`. With neither `--house` nor `--fixture-house` they open
        /// the owner's house, as a plain launch does (`houseSource(environment:)`, decision 403).
        func checkImportOptions() throws(ParseError) {
            let mode = importPath != nil ? "--import" : annotate != nil ? "--annotate" : nil
            if importPath != nil && annotate != nil { throw .conflicting("--import", "--annotate") }
            if let mode {
                let others: [(Bool, String)] = [
                    (compareAll, "--compare-all"), (improve, "--improve"), (styleGallery, "--style-gallery"),
                    (move != nil, "--move"), (drag != nil, "--drag"), (editPiece != nil, "--edit-piece"),
                    (deletePiece != nil, "--delete-piece"), (deleteRoom != nil, "--delete-room"),
                    (attachRoom != nil && addFound.isEmpty, "--attach-room"),
                    (pieceProposal != nil, "--piece-proposal"), (piecePicker != nil, "--piece-picker"),
                    (setPiece != nil, "--set-piece"), (add != nil, "--add"), (roomType != nil, "--room-type"),
                    (selectItem != nil, "--select-item"), (selectItems != nil, "--select-items"),
                    (dropPiece != nil, "--drop-piece"),
                    (hoverPiece != nil, "--hover-piece"), (addToRoom != nil, "--add-to-room"),
                    (finishes != nil, "--finishes"), (finishSheet != nil, "--finish-sheet"),
                    (wallImage != nil, "--wall-image"), (rugImage != nil, "--rug-image"),
                    (artPhoto != nil, "--art-photo"), (artImage != nil, "--art-image"),
                    (!tiledFinishes.isEmpty, "--tiled-finish"), (useSentPage != nil, "--use-sent-page"),
                    (!builtInFinishes.isEmpty, "--built-in-finish"),
                    (coverings != nil, "--coverings"), (coveringSheet != nil, "--covering-sheet"),
                ]
                if let other = others.first(where: \.0) { throw .conflicting(mode, other.1) }
            }
            if annotate != nil {
                if room != nil { throw .conflicting("--annotate", "--room") }
                if layout != nil { throw .conflicting("--annotate", "--layout") }
            }
            if selectFound != nil && importPath == nil { throw .conflicting("--select-found", "without --import") }
            if !addFound.isEmpty && importPath == nil { throw .conflicting("--add-found", "without --import") }
            if selectFound != nil && !addFound.isEmpty { throw .conflicting("--select-found", "--add-found") }
            if addSheet && selectFound == nil { throw .conflicting("--add-sheet", "without --select-found") }
            for (isSet, name) in [(selectFurniture, "--select-furniture"), (addFurniture, "--add-furniture")]
            where isSet {
                if importPath == nil { throw .conflicting(name, "without --import") }
                if selectFound != nil { throw .conflicting(name, "--select-found") }
                if !addFound.isEmpty { throw .conflicting(name, "--add-found") }
            }
            if selectFurniture && addFurniture { throw .conflicting("--select-furniture", "--add-furniture") }
            if answerRow != nil && annotate == nil && addFound.isEmpty && attachFound == nil {
                throw .conflicting("--answer-row", "without --annotate, --add-found or --attach-found")
            }
            if previewSwing != nil && answerRow == nil { throw .conflicting("--preview-swing", "without --answer-row") }
            if updateFrom != nil && addFound.isEmpty { throw .conflicting("--update-from", "without --add-found") }
            if updateFrom != nil && attachRoom != nil { throw .conflicting("--update-from", "--attach-room") }
            if updateFrom != nil && answerRow != nil { throw .conflicting("--update-from", "--answer-row") }
            if applyUpdate && updateFrom == nil { throw .conflicting("--apply-update", "without --update-from") }
            if updateRooms != nil {
                if updateFrom == nil { throw .conflicting("--update-rooms", "without --update-from") }
                if updateRooms == .named, fixtureHouse == nil {
                    throw .conflicting("--update-rooms named", "without --fixture-house")
                }
                if applyUpdate { throw .conflicting("--update-rooms", "--apply-update") }
                if !checkFeatures.isEmpty { throw .conflicting("--update-rooms", "--check-feature") }
            }
        }

        /// The fixed objects' options (decision 1378). `--accept-features` and `--find-built-ins` go with `--add-found`,
        /// the second naming a room it adds, so the plan read is this launch's; both write or read a room of the house,
        /// so each needs `--fixture-house`, never `--house`. `--check-feature` needs a review to check a box in.
        func checkBuiltInOptions() throws(ParseError) {
            for (isSet, name) in [(findBuiltIns != nil, "--find-built-ins"), (acceptFeatures, "--accept-features")]
            where isSet {
                if house != nil || fixtureHouse == nil {
                    throw .conflicting(name, house != nil ? "--house" : "without --fixture-house")
                }
                if importPath == nil { throw .conflicting(name, "without --import") }
                if addFound.isEmpty { throw .conflicting(name, "without --add-found") }
            }
            if let findBuiltIns {
                guard addFound.contains(where: { Slug.base(of: $0.name, fallback: "") == findBuiltIns }) else {
                    throw .invalidValue("--find-built-ins", findBuiltIns)
                }
                let others = [
                    (updateFrom != nil, "--update-from"), (attachRoom != nil, "--attach-room"),
                    (attachFound != nil, "--attach-found"), (answerRow != nil, "--answer-row"),
                ]
                if let other = others.first(where: \.0) { throw .conflicting("--find-built-ins", other.1) }
            }
            if !checkFeatures.isEmpty && updateFrom == nil && findBuiltIns == nil {
                throw .conflicting("--check-feature", "without --update-from or --find-built-ins")
            }
        }

        /// Refuses a built-in `--finish-sheet`, `--built-in-sheet` or `--built-in-finish` names that `room`, the room
        /// opened, does not have, that has no row in the Built-ins group, or that has no such scope (decision 1378).
        func checkFeatures(in room: Room) throws(ParseError) {
            for launch in builtInFinishes where room.placedFeature(launch.featureID) == nil {
                throw .invalidValue("--built-in-finish", launch.text)
            }
            if let sheet = builtInSheet, case .add(_, let closetID?) = sheet.action,
                !room.closetsForBuiltIns.contains(where: { $0.id == closetID })
            {
                throw .invalidValue("--built-in-sheet", sheet.text)
            }
            if let sheet = builtInSheet, case .change(let id, let reach) = sheet.action {
                let hasRow = BuiltInFinishes.rows(in: room).contains { $0.featureIDs.contains(id) }
                let scopes = BuiltInFinishes.scopes(for: id, in: room)
                guard hasRow, scopes.contains(where: { $0.reach == reach }) else {
                    throw .invalidValue("--built-in-sheet", sheet.text)
                }
            }
            guard let sheet = finishSheet, let id = sheet.featureID else { return }
            let hasRow = BuiltInFinishes.rows(in: room).contains { $0.featureIDs.contains(id) }
            let reaches = BuiltInFinishes.scopes(for: id, in: room).map(\.reach)
            guard hasRow, sheet.reach.map(reaches.contains) ?? true else {
                throw .invalidValue(
                    "--finish-sheet", "built-ins@\(id)" + (sheet.reach.map { "@\($0.rawValue)" } ?? ""))
            }
        }

        /// The designer's options (decision 376): `--design`, `--designer-sheet` and `--critique` need
        /// `--design-script`, so a screenshot never calls a model, exclude each other and every other mode or sheet,
        /// but that a critique may end in Compare All, whose line then speaks of it (decision 1648), and need a house; `--design-brief`, `--design-styles` and `--design-method` need `--design` or
        /// `--designer-sheet`, as does `--suggest-finishes`, since the Critique sheet has no such box, while
        /// `--consider-appearance` takes `--critique` too, and its `off` refuses `--suggest-finishes`, which sends the
        /// room's appearance anyway; `--show-designed` needs `--design`; `--critique` takes two or
        /// more layouts; `--critique-result` and `--critique-sheet` need `--critique` and exclude each other; `--now`
        /// needs `--design-script`; and `--design-script` needs `--fixture-house`, never `--house`, so its made-up layouts
        /// and records never reach a real house (decision 385).
        func checkDesignerOptions() throws(ParseError) {
            if designScript != nil && (house != nil || fixtureHouse == nil) { throw .designScriptNeedsFixtureHouse }
            let modes = [(design, "--design"), (designerSheet, "--designer-sheet"), (critique != nil, "--critique")]
                .filter(\.0).map(\.1)
            if modes.count > 1 { throw .conflicting(modes[0], modes[1]) }
            if let mode = modes.first {
                if designScript == nil { throw .conflicting(mode, "without --design-script") }
                let others: [(Bool, String)] = [
                    (compareAll && (critique == nil || critiqueSheet || critiqueResult), "--compare-all"),
                    (improve, "--improve"), (styleGallery, "--style-gallery"),
                    (move != nil, "--move"), (drag != nil, "--drag"), (editPiece != nil, "--edit-piece"),
                    (deletePiece != nil, "--delete-piece"), (deleteRoom != nil, "--delete-room"),
                    (attachRoom != nil, "--attach-room"),
                    (pieceProposal != nil, "--piece-proposal"), (piecePicker != nil, "--piece-picker"),
                    (setPiece != nil, "--set-piece"), (add != nil, "--add"), (importPath != nil, "--import"),
                    (annotate != nil, "--annotate"), (finishSheet != nil, "--finish-sheet"),
                    (useSentPage != nil, "--use-sent-page"),
                ]
                if let other = others.first(where: \.0) { throw .conflicting(mode, other.1) }
                if house == nil && fixtureHouse == nil { throw .missingHouse(mode) }
            }
            if !design && !designerSheet {
                if designBrief != nil { throw .conflicting("--design-brief", "without --design or --designer-sheet") }
                if designStyles != nil { throw .conflicting("--design-styles", "without --design or --designer-sheet") }
                if designMethod != nil { throw .conflicting("--design-method", "without --design or --designer-sheet") }
                if suggestFinishes { throw .conflicting("--suggest-finishes", "without --design or --designer-sheet") }
            }
            if considerAppearance != nil && modes.isEmpty {
                throw .conflicting("--consider-appearance", "without --design, --designer-sheet or --critique")
            }
            if considerAppearance == false && suggestFinishes {
                throw .conflicting("--consider-appearance off", "--suggest-finishes")
            }
            if interview != nil && !designerSheet { throw .conflicting("--interview", "without --designer-sheet") }
            if showDesigned && !design { throw .conflicting("--show-designed", "without --design") }
            if let critique, critique.count < 2 { throw .invalidValue("--critique", critique.joined(separator: ",")) }
            if critiqueResult && critique == nil { throw .conflicting("--critique-result", "without --critique") }
            if critiqueSheet && critique == nil { throw .conflicting("--critique-sheet", "without --critique") }
            if critiqueSheet && critiqueResult { throw .conflicting("--critique-sheet", "--critique-result") }
            if now != nil && designScript == nil && listingInbox == nil && importPath == nil && ignoreFindings.isEmpty {
                throw .conflicting("--now", "without --design-script, --listing-inbox, --import or --ignore-finding")
            }
        }

        /// The send's options (decisions 393 and 527): `--send-to-vision-pro` needs exactly one of `--spatial-preview`
        /// and `--anchored-viewer`, and each needs it, so a launch from the command line only ever sends to a made-up
        /// headset; `--dismiss-send` needs `--anchored-viewer`; the send excludes every other mode or sheet, and needs a
        /// house.
        func checkSendOptions() throws(ParseError) {
            if spatialPreview != nil && !sendToVisionPro {
                throw .conflicting("--spatial-preview", "without --send-to-vision-pro")
            }
            if anchoredViewer != nil && !sendToVisionPro {
                throw .conflicting("--anchored-viewer", "without --send-to-vision-pro")
            }
            if dismissSend && anchoredViewer == nil {
                throw .conflicting("--dismiss-send", "without --anchored-viewer")
            }
            if !saidChanges.isEmpty {
                if anchoredViewer != .paired { throw .conflicting("--say-change", "without --anchored-viewer paired") }
                if !dismissSend { throw .conflicting("--say-change", "without --dismiss-send") }
                if conversationScript == nil { throw .conflicting("--say-change", "without --conversation-script") }
            }
            guard sendToVisionPro else { return }
            if spatialPreview == nil && anchoredViewer == nil {
                throw .conflicting("--send-to-vision-pro", "without --spatial-preview or --anchored-viewer")
            }
            if spatialPreview != nil && anchoredViewer != nil {
                throw .conflicting("--spatial-preview", "--anchored-viewer")
            }
            let others: [(Bool, String)] = [
                (compareAll, "--compare-all"), (improve, "--improve"), (styleGallery, "--style-gallery"),
                (drag != nil, "--drag"), (editPiece != nil, "--edit-piece"), (deletePiece != nil, "--delete-piece"),
                (deleteRoom != nil, "--delete-room"), (attachRoom != nil, "--attach-room"),
                (pieceProposal != nil, "--piece-proposal"),
                (piecePicker != nil, "--piece-picker"), (importPath != nil, "--import"),
                (annotate != nil, "--annotate"),
                (designerSheet, "--designer-sheet"), (design, "--design"), (critique != nil, "--critique"),
            ]
            if let other = others.first(where: \.0) { throw .conflicting("--send-to-vision-pro", other.1) }
            if house == nil && fixtureHouse == nil { throw .missingHouse("--send-to-vision-pro") }
        }

        /// The capture's options (decision 428): `--import-capture` and `--capture-processor` need each other, so a
        /// launch from the command line never runs photogrammetry; `--capture-turn` and `--capture-continue` need
        /// `--import-capture`; the import excludes every other mode or sheet, and needs a house.
        func checkCaptureOptions() throws(ParseError) {
            if captureProcessor != nil && importCapture == nil {
                throw .conflicting("--capture-processor", "without --import-capture")
            }
            if captureTurn != nil && importCapture == nil {
                throw .conflicting("--capture-turn", "without --import-capture")
            }
            if captureContinue && importCapture == nil {
                throw .conflicting("--capture-continue", "without --import-capture")
            }
            guard importCapture != nil else { return }
            if captureProcessor == nil { throw .conflicting("--import-capture", "without --capture-processor") }
            let others: [(Bool, String)] = [
                (compareAll, "--compare-all"), (improve, "--improve"), (styleGallery, "--style-gallery"),
                (drag != nil, "--drag"), (editPiece != nil, "--edit-piece"), (deletePiece != nil, "--delete-piece"),
                (deleteRoom != nil, "--delete-room"), (attachRoom != nil, "--attach-room"),
                (pieceProposal != nil, "--piece-proposal"),
                (piecePicker != nil, "--piece-picker"), (importPath != nil, "--import"),
                (annotate != nil, "--annotate"),
                (designerSheet, "--designer-sheet"), (design, "--design"), (critique != nil, "--critique"),
                (sendToVisionPro, "--send-to-vision-pro"), (renameHouse, "--rename-house"),
            ]
            if let other = others.first(where: \.0) { throw .conflicting("--import-capture", other.1) }
            if house == nil && fixtureHouse == nil { throw .missingHouse("--import-capture") }
        }

        /// The suggestion options (decision 873): `--suggestion-script` needs `--fixture-house`, never `--house`, so its
        /// made-up index and its budgets and dismissals sit in a temporary folder beside a made-up house;
        /// `--suggest` and `--suggest-saved` need it and `--room`, and exclude each other. The other options that write
        /// made-up data, `--piece-styles`, `--taste-script` and `--catalogs-demo`, need a made-up house too.
        func checkSuggestionOptions() throws(ParseError) {
            if tasteScript != nil && (house != nil || fixtureHouse == nil) {
                throw .conflicting("--taste-script", house != nil ? "--house" : "without --fixture-house")
            }
            if tastePane && tasteScript == nil { throw .conflicting("--taste-pane", "without --taste-script") }
            if tastePaneSection != nil && !tastePane {
                throw .conflicting("--taste-pane-section", "without --taste-pane")
            }
            if pieceStyles != nil && (house != nil || fixtureHouse == nil) {
                throw .conflicting("--piece-styles", house != nil ? "--house" : "without --fixture-house")
            }
            if judgeAllStyles != nil && pieceStyles == nil {
                throw .conflicting("--judge-all-styles", "without --piece-styles")
            }
            if suggestionScript != nil && (house != nil || fixtureHouse == nil) {
                throw .conflicting("--suggestion-script", house != nil ? "--house" : "without --fixture-house")
            }
            if suggest != nil && suggestionScript == nil {
                throw .conflicting("--suggest", "without --suggestion-script")
            }
            if suggestSaved != nil && suggestionScript == nil {
                throw .conflicting("--suggest-saved", "without --suggestion-script")
            }
            if suggest != nil && suggestSaved != nil { throw .conflicting("--suggest", "--suggest-saved") }
            if suggestReadSize != nil {
                if suggest == nil { throw .conflicting("--suggest-read-size", "without --suggest") }
                if listingScript == nil { throw .conflicting("--suggest-read-size", "without --listing-script") }
            }
            if notInterested != nil, suggest == nil, !products.opens {
                throw .conflicting("--not-interested", "without --suggest or --products")
            }
            if suggestPhoto, suggest == nil { throw .conflicting("--suggest-photo", "without --suggest") }
            if suggestAutoRead {
                if suggest == nil { throw .conflicting("--suggest-auto-read", "without --suggest") }
                if listingScript == nil { throw .conflicting("--suggest-auto-read", "without --listing-script") }
                if suggestReadSize != nil { throw .conflicting("--suggest-auto-read", "--suggest-read-size") }
            }
            if catalogsDemo && (house != nil || fixtureHouse == nil) {
                throw .conflicting("--catalogs-demo", house != nil ? "--house" : "without --fixture-house")
            }
            if catalogsPane && !catalogsDemo { throw .conflicting("--catalogs-pane", "without --catalogs-demo") }
            if catalogsInstall != nil && !catalogsPane {
                throw .conflicting("--catalogs-install", "without --catalogs-pane")
            }
            if catalogsRemove != nil && !catalogsPane {
                throw .conflicting("--catalogs-remove", "without --catalogs-pane")
            }
            if catalogsInstall != nil && catalogsRemove != nil {
                throw .conflicting("--catalogs-install", "--catalogs-remove")
            }
            if catalogsUpdate != nil && !catalogsPane {
                throw .conflicting("--catalogs-update", "without --catalogs-pane")
            }
            if catalogsUpdate != nil && (catalogsInstall != nil || catalogsRemove != nil) {
                throw .conflicting(
                    "--catalogs-update", catalogsInstall != nil ? "--catalogs-install" : "--catalogs-remove")
            }
            if suggest != nil || suggestSaved != nil, room == nil {
                throw .conflicting(suggest != nil ? "--suggest" : "--suggest-saved", "without --room")
            }
        }

        /// The listing's options (decision 451): `--listing-script` needs `--fixture-house`, never `--house`, as
        /// `--design-script` does; `--listing-url` needs `--listing-script`; `--listing-stop` and `--listing-photo`
        /// need `--listing-url`; the listing excludes every other mode or sheet.
        func checkListingOptions() throws(ParseError) {
            if listingScript != nil && (house != nil || fixtureHouse == nil) { throw .listingScriptNeedsFixtureHouse }
            if listingURL != nil && listingScript == nil {
                throw .conflicting("--listing-url", "without --listing-script")
            }
            // `--listing-inbox` collects made-up files into a made-up queue, so it needs a made-up house (decision 507).
            if listingInbox != nil && (house != nil || fixtureHouse == nil) {
                throw .conflicting("--listing-inbox", house != nil ? "--house" : "without --fixture-house")
            }
            if listingRows != nil {
                if house != nil || fixtureHouse == nil { throw .listingScriptNeedsFixtureHouse }
                if listingScript != nil { throw .conflicting("--listing-rows", "--listing-script") }
            }
            if openWaiting != nil {
                if listingInbox == nil { throw .conflicting("--open-waiting", "without --listing-inbox") }
                if listingScript == nil { throw .conflicting("--open-waiting", "without --listing-script") }
                if listingURL != nil { throw .conflicting("--open-waiting", "--listing-url") }
            }
            if listingStop != nil && listingURL == nil && openWaiting == nil {
                throw .conflicting("--listing-stop", "without --listing-url or --open-waiting")
            }
            if listingOwnPhoto {
                if listingScript == nil { throw .conflicting("--listing-own-photo", "without --listing-script") }
                if listingURL == nil { throw .conflicting("--listing-own-photo", "without --listing-url") }
            }
            if listingPhoto != nil && listingURL == nil {
                throw .conflicting("--listing-photo", "without --listing-url")
            }
            if listingInstruction != nil {
                if listingScript == nil { throw .conflicting("--listing-instruction", "without --listing-script") }
                if listingStop != .offer && listingStop != .prepared && listingStop != .edited {
                    throw .conflicting("--listing-instruction", "without --listing-stop offer, prepared or edited")
                }
            }
            if finishOff != nil
                && listingStop.map({ [.placing, .retextureOffer, .retextureCompare].contains($0) }) != true
            {
                throw .conflicting("--finish-off", "without --listing-stop placing")
            }
            guard listingURL != nil else { return }
            let others: [(Bool, String)] = [
                (compareAll, "--compare-all"), (improve, "--improve"), (styleGallery, "--style-gallery"),
                (drag != nil, "--drag"), (editPiece != nil, "--edit-piece"), (deletePiece != nil, "--delete-piece"),
                (deleteRoom != nil, "--delete-room"), (attachRoom != nil, "--attach-room"),
                (pieceProposal != nil, "--piece-proposal"),
                (piecePicker != nil, "--piece-picker"), (importPath != nil, "--import"),
                (annotate != nil, "--annotate"),
                (designerSheet, "--designer-sheet"), (design, "--design"), (critique != nil, "--critique"),
                (sendToVisionPro, "--send-to-vision-pro"), (renameHouse, "--rename-house"),
                (importCapture != nil, "--import-capture"),
            ]
            if let other = others.first(where: \.0) { throw .conflicting("--listing-url", other.1) }
        }

        /// The house a launch opens: `--fixture-house`'s, built; else `--house`'s; else the folder chosen on this Mac
        /// (`HouseLocation`, decision 751), or `unavailable` when one was chosen and cannot be found; else the owner's, `House.standardURL(environment:)`, made on the first
        /// launch (decision 403).
        enum HouseSource: Sendable, Equatable {
            case fixture(URL)
            case existing(URL)
            case chosen(URL)
            case unavailable
            case standard(URL)
        }

        /// Whether the launch may read the house folder chosen on this Mac: never with `--screenshot`,
        /// `--fixture-house` or `--house`, so no shot or scripted launch opens the owner's shared house.
        var readsHouseLocation: Bool {
            screenshot == nil && fixtureHouse == nil && house == nil
        }

        /// `location` is read only when `readsHouseLocation`; the app passes its defaults' `HouseLocation`, and a test
        /// one in a suite of its own.
        func houseSource(
            environment: [String: String] = ProcessInfo.processInfo.environment, location: HouseLocation? = nil
        ) -> HouseSource {
            if let fixtureHouse { return .fixture(fixtureHouse) }
            if let house { return .existing(house) }
            if readsHouseLocation, let location, location.hasChoice {
                return location.chosenURL.map(HouseSource.chosen) ?? .unavailable
            }
            return .standard(House.standardURL(environment: environment))
        }

        enum ParseError: Error, Sendable, Equatable, CustomStringConvertible {
            case unknownOption(String)
            case missingValue(String)
            /// An option that needs a house named, which `--house` or `--fixture-house` gives (decision 403).
            case missingHouse(String)
            case invalidValue(String, String)
            case conflicting(String, String)
            case designScriptNeedsFixtureHouse
            case listingScriptNeedsFixtureHouse

            var description: String {
                switch self {
                case .unknownOption(let option): "Unknown option '\(option)'."
                case .missingValue(let option): "'\(option)' needs a value."
                case .missingHouse(let option): "'\(option)' needs '--house' or '--fixture-house'."
                case .invalidValue(let option, let value): "'\(value)' is not a value '\(option)' takes."
                case .conflicting(let first, let second): "'\(first)' and '\(second)' cannot be used together."
                case .listingScriptNeedsFixtureHouse:
                    "'--listing-script' adds made-up pieces to the house it opens, so it needs '--fixture-house' and "
                        + "cannot be used with '--house'."
                case .designScriptNeedsFixtureHouse:
                    "'--design-script' saves made-up layouts in the house it opens, so it needs '--fixture-house' and "
                        + "cannot be used with '--house' or the owner's house."
                }
            }
        }

        /// The options in `arguments`, a process's arguments with `argv[0]` first. Skips `argv[0]` and the `-NS…` and
        /// `-Apple…` pairs Cocoa and Xcode pass (`-NSDocumentRevisionsDebugMode YES`).
        static func parse(_ arguments: [String]) throws(ParseError) -> StudioLaunchOptions {
            var options = StudioLaunchOptions()
            var remaining = arguments.dropFirst()[...]
            func value(for option: String) throws(ParseError) -> String {
                guard let value = remaining.popFirst(), !value.hasPrefix("--") else { throw .missingValue(option) }
                return value
            }
            func fileURL(for option: String) throws(ParseError) -> URL {
                URL(fileURLWithPath: try value(for: option))
            }
            while let argument = remaining.popFirst() {
                switch argument {
                case "--house": options.house = try fileURL(for: argument)
                case "--fixture-house": options.fixtureHouse = try fileURL(for: argument)
                case "--room": options.room = try value(for: argument)
                case "--layout": options.layout = try value(for: argument)
                case "--reference": options.reference = try value(for: argument)
                case "--compare-all": options.compareAll = true
                case "--hide-sidebar": options.hidesSidebar = true
                case "--show-3d": options.showsRoom3D = true
                case "--rename-house": options.renameHouse = true
                case "--new-layout": options.newLayout = true
                case "--about-room": options.aboutRoom = try value(for: argument)
                case "--rename-layout": options.renameLayout = true
                case "--delete-layout":
                    let text = try value(for: argument)
                    let parts = text.split(separator: "@", maxSplits: 1).map(String.init)
                    guard parts.count == 2, let stop = LayoutDeletionShot.Stop(rawValue: parts[1]) else {
                        throw .invalidValue(argument, text)
                    }
                    options.deleteLayout = LayoutDeletionShot(name: parts[0], stop: stop)
                case "--generation-settings": options.generationSettings = true
                case "--account-settings": options.accountSettings = true
                case "--reshow-sidebar": options.reshowsSidebar = true
                case "--improve": options.improve = true
                case "--style-gallery": options.styleGallery = true
                case "--room-type":
                    let text = try value(for: argument)
                    guard let roomType = RoomType(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.roomType = roomType
                case "--finishes": options.finishes = try fileURL(for: argument)
                case "--finish-sheet":
                    let text = try value(for: argument)
                    guard let sheet = FinishSheetLaunch(text) else { throw .invalidValue(argument, text) }
                    options.finishSheet = sheet
                case "--paint-page": options.paintPage = try fileURL(for: argument)
                case "--nix-reading": options.nixReading = try fileURL(for: argument)
                case "--wall-image": options.wallImage = try value(for: argument)
                case "--rug-image": options.rugImage = try value(for: argument)
                case "--art-photo": options.artPhoto = try value(for: argument)
                case "--art-image": options.artImage = try value(for: argument)
                case "--surface-page": options.surfacePage = try fileURL(for: argument)
                case "--tile-correction": options.tileCorrection = true
                case "--tiled-finish":
                    let text = try value(for: argument)
                    guard let tiled = TiledFinishLaunch(text) else { throw .invalidValue(argument, text) }
                    options.tiledFinishes.append(tiled)
                case "--built-in-finish":
                    let text = try value(for: argument)
                    guard let finish = BuiltInFinishLaunch(text) else { throw .invalidValue(argument, text) }
                    options.builtInFinishes.append(finish)
                case "--use-sent-page":
                    let text = try value(for: argument)
                    guard let index = Int(text), index >= 0 else { throw .invalidValue(argument, text) }
                    options.useSentPage = index
                case "--coverings": options.coverings = try fileURL(for: argument)
                case "--covering-sheet":
                    let text = try value(for: argument)
                    guard let sheet = CoveringSheetLaunch(text) else { throw .invalidValue(argument, text) }
                    options.coveringSheet = sheet
                case "--browse-coverings": options.browseCoverings = try value(for: argument)
                case "--save-sheet":
                    let text = try value(for: argument)
                    guard let save = SheetSaveLaunch(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.saveSheet = save
                case "--closet-sheet":
                    let text = try value(for: argument)
                    guard let sheet = ClosetSheetLaunch(text) else { throw .invalidValue(argument, text) }
                    options.closetSheet = sheet
                case "--built-in-sheet":
                    let text = try value(for: argument)
                    guard let sheet = BuiltInSheetLaunch(text) else { throw .invalidValue(argument, text) }
                    options.builtInSheet = sheet
                case "--covering-catalog": options.coveringCatalog = try fileURL(for: argument)
                case "--house-board": options.houseBoard = try fileURL(for: argument)
                case "--rule": options.rule = try value(for: argument)
                case "--edit-piece": options.editPiece = try value(for: argument)
                case "--piece-model": options.pieceModel = try value(for: argument)
                case "--piece-search": options.pieceSearch = try value(for: argument)
                case "--delete-piece": options.deletePiece = try value(for: argument)
                case "--delete-room": options.deleteRoom = try value(for: argument)
                case "--attach-room": options.attachRoom = try value(for: argument)
                case "--add":
                    let text = try value(for: argument)
                    guard let add = Add(text) else { throw .invalidValue(argument, text) }
                    options.add = add
                case "--piece-picker": options.piecePicker = try value(for: argument)
                case "--drop-piece", "--hover-piece":
                    let text = try value(for: argument)
                    guard let choice = PiecePoint(text) else { throw .invalidValue(argument, text) }
                    if argument == "--drop-piece" { options.dropPiece = choice } else { options.hoverPiece = choice }
                case "--add-to-room":
                    let text = try value(for: argument)
                    guard Piece.isValidID(text) else { throw .invalidValue(argument, text) }
                    options.addToRoom = text
                case "--set-piece":
                    let text = try value(for: argument)
                    let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                    guard parts.count == 2, !parts[0].isEmpty, Piece.isValidID(parts[1]) else {
                        throw .invalidValue(argument, text)
                    }
                    options.setPiece = PieceChoice(itemID: parts[0], pieceID: parts[1])
                case "--piece-proposal": options.pieceProposal = try fileURL(for: argument)
                case "--import": options.importPath = try fileURL(for: argument)
                case "--select-found":
                    let text = try value(for: argument)
                    guard let index = Int(text), index >= 0 else { throw .invalidValue(argument, text) }
                    options.selectFound = index
                case "--add-sheet": options.addSheet = true
                case "--ask-removal": options.askRemoval = true
                case "--show-closets": options.showClosets = true
                case "--add-found":
                    let text = try value(for: argument)
                    let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                    guard parts.count == 2, let index = Int(parts[0]), index >= 0, !parts[1].isEmpty else {
                        throw .invalidValue(argument, text)
                    }
                    options.addFound.append(FoundChoice(index: index, name: parts[1]))
                case "--no-closets": options.noClosets = true
                case "--accept-features": options.acceptFeatures = true
                case "--find-built-ins": options.findBuiltIns = try value(for: argument)
                case "--check-feature": options.checkFeatures.append(try value(for: argument))
                case "--attach-found":
                    let text = try value(for: argument)
                    let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                    guard parts.count == 2, let index = Int(parts[0]), index >= 0, !parts[1].isEmpty else {
                        throw .invalidValue(argument, text)
                    }
                    options.attachFound = FoundChoice(index: index, name: parts[1])
                case "--annotate": options.annotate = try value(for: argument)
                case "--update-from": options.updateFrom = try fileURL(for: argument)
                case "--apply-update": options.applyUpdate = true
                case "--update-rooms":
                    let text = try value(for: argument)
                    guard let stop = UpdateRoomsStop(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.updateRooms = stop
                case "--select-furniture": options.selectFurniture = true
                case "--add-furniture": options.addFurniture = true
                case "--answer-row": options.answerRow = try value(for: argument)
                case "--preview-swing":
                    let text = try value(for: argument)
                    guard let swing = StudioLaunchOptions.swing(text) else { throw .invalidValue(argument, text) }
                    options.previewSwing = swing
                case "--conversation-script": options.conversationScript = try fileURL(for: argument)
                case "--say-change":
                    let text = try value(for: argument)
                    let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { throw .invalidValue(argument, text) }
                    options.saidChanges.append(SaidChange(itemID: parts[0], words: parts[1]))
                case "--ask": options.asks.append(try value(for: argument))
                case "--keep-proposal":
                    let text = try value(for: argument)
                    guard let number = Int(text), number >= 1 else { throw .invalidValue(argument, text) }
                    options.keepProposal = number
                case "--lock": options.lock = try value(for: argument)
                case "--design-script": options.designScript = try fileURL(for: argument)
                case "--designer-sheet": options.designerSheet = true
                case "--design": options.design = true
                case "--design-brief": options.designBrief = try value(for: argument)
                case "--design-styles":
                    let text = try value(for: argument)
                    let styles = text.split(separator: ",").map { $0 == "none" ? nil : String($0) }
                    guard !styles.isEmpty else { throw .invalidValue(argument, text) }
                    options.designStyles = styles
                case "--design-method":
                    let text = try value(for: argument)
                    guard let method = DesignPath(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.designMethod = method
                case "--consider-appearance":
                    let text = try value(for: argument)
                    guard ["on", "off"].contains(text) else { throw .invalidValue(argument, text) }
                    options.considerAppearance = text == "on"
                case "--suggest-finishes": options.suggestFinishes = true
                case "--interview":
                    let text = try value(for: argument)
                    guard let shot = InterviewShot(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.interview = shot
                case "--show-designed": options.showDesigned = true
                case "--now":
                    let text = try value(for: argument)
                    guard let date = ISO8601DateFormatter().date(from: text) else {
                        throw .invalidValue(argument, text)
                    }
                    options.now = date
                case "--critique":
                    let text = try value(for: argument)
                    options.critique = text.split(separator: ",").map(String.init)
                case "--critique-sheet": options.critiqueSheet = true
                case "--critique-result": options.critiqueResult = true
                case "--send-to-vision-pro": options.sendToVisionPro = true
                case "--spatial-preview":
                    let text = try value(for: argument)
                    guard let mode = StandInSpatialPreview.Mode(rawValue: text) else {
                        throw .invalidValue(argument, text)
                    }
                    options.spatialPreview = mode
                case "--anchored-viewer":
                    let text = try value(for: argument)
                    guard let mode = StandInAnchoredViewer.Mode(rawValue: text) else {
                        throw .invalidValue(argument, text)
                    }
                    options.anchoredViewer = mode
                case "--dismiss-send": options.dismissSend = true
                case "--appearance":
                    let text = try value(for: argument)
                    guard let appearance = Appearance(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.appearance = appearance
                case "--increase-contrast": options.increaseContrast = true
                case "--reduce-transparency": options.reduceTransparency = true
                case "--select-item": options.selectItem = try value(for: argument)
                case "--show-selected": options.showSelected = true
                case "--ignore-finding":
                    let text = try value(for: argument)
                    guard let finding = IgnoreFindingLaunch(text) else { throw .invalidValue(argument, text) }
                    options.ignoreFindings.append(finding)
                case "--ignore-popover": options.ignorePopover = try value(for: argument)
                case "--show-ignored": options.showIgnored = true
                case "--show-history": options.showHistory = true
                case "--undo": options.undoLast = true
                case "--select-items":
                    let text = try value(for: argument)
                    let ids = text.split(separator: ",", omittingEmptySubsequences: false).map {
                        String($0).trimmingCharacters(in: .whitespaces)
                    }
                    guard ids.count >= 2, !ids.contains(where: \.isEmpty) else { throw .invalidValue(argument, text) }
                    options.selectItems = ids
                case "--import-capture": options.importCapture = try fileURL(for: argument)
                case "--capture-processor":
                    let text = try value(for: argument)
                    guard let mode = StandInCaptureProcessor.Mode(rawValue: text) else {
                        throw .invalidValue(argument, text)
                    }
                    options.captureProcessor = mode
                case "--capture-turn":
                    let text = try value(for: argument)
                    guard let degrees = Double(text), degrees.isFinite else { throw .invalidValue(argument, text) }
                    options.captureTurn = degrees
                case "--capture-continue": options.captureContinue = true
                case "--listing-script": options.listingScript = try fileURL(for: argument)
                case "--suggestion-script": options.suggestionScript = try fileURL(for: argument)
                case "--piece-styles": options.pieceStyles = try fileURL(for: argument)
                case "--judge-all-styles":
                    let text = try value(for: argument)
                    guard let shot = JudgeAllStylesShot(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.judgeAllStyles = shot
                case "--taste-script": options.tasteScript = try fileURL(for: argument)
                case "--taste-pane": options.tastePane = true
                case "--taste-pane-section":
                    let text = try value(for: argument)
                    guard let section = TastePaneSection(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.tastePaneSection = section
                case "--suggest": options.suggest = try value(for: argument)
                case "--suggest-read-size": options.suggestReadSize = try value(for: argument)
                case "--suggest-photo": options.suggestPhoto = true
                case "--suggest-auto-read": options.suggestAutoRead = true
                case "--not-interested":
                    let text = try value(for: argument)
                    guard let count = Int(text), count > 0 else { throw .invalidValue(argument, text) }
                    options.notInterested = count
                case "--catalogs-demo": options.catalogsDemo = true
                case "--catalogs-pane": options.catalogsPane = true
                case "--catalogs-install": options.catalogsInstall = try fileURL(for: argument)
                case "--catalogs-remove": options.catalogsRemove = try value(for: argument)
                case "--catalogs-update": options.catalogsUpdate = try value(for: argument)
                case "--suggest-saved":
                    let text = try value(for: argument)
                    let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                    guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
                        throw .invalidValue(argument, text)
                    }
                    options.suggestSaved = SuggestSaved(itemID: parts[0], pieceID: parts[1])
                case _ where ProductsLaunch.Flag(rawValue: argument) != nil:
                    let flag = ProductsLaunch.Flag(rawValue: argument)!
                    try options.products.read(flag, value: flag.takesValue ? try value(for: argument) : nil)
                case "--listing-url":
                    let text = try value(for: argument)
                    guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http", url.host() != nil
                    else { throw .invalidValue(argument, text) }
                    options.listingURL = url
                case "--photo-piece":
                    let text = try value(for: argument)
                    guard let stop = PhotoPieceLaunch(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.photoPiece = stop
                case "--listing-inbox": options.listingInbox = try fileURL(for: argument)
                case "--listing-rows": options.listingRows = try fileURL(for: argument)
                case "--open-waiting":
                    let text = try value(for: argument)
                    guard let index = Int(text), index >= 0 else { throw .invalidValue(argument, text) }
                    options.openWaiting = index
                case "--listing-stop":
                    let text = try value(for: argument)
                    guard let stop = ListingStop(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.listingStop = stop
                case "--listing-photo":
                    let text = try value(for: argument)
                    guard let index = Int(text), index >= 0 else { throw .invalidValue(argument, text) }
                    options.listingPhoto = index
                case "--listing-own-photo": options.listingOwnPhoto = true
                case "--listing-instruction": options.listingInstruction = try value(for: argument)
                case "--finish-off":
                    let text = try value(for: argument)
                    guard let part = AppliedFinish.Part(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.finishOff = part
                case "--screenshot": options.screenshot = try fileURL(for: argument)
                case "--window-size":
                    let text = try value(for: argument)
                    guard let size = WindowSize(text) else { throw .invalidValue(argument, text) }
                    options.windowSize = size
                case "--move":
                    let text = try value(for: argument)
                    guard let move = Move(text) else { throw .invalidValue(argument, text) }
                    options.move = move
                case "--drag":
                    let text = try value(for: argument)
                    guard let drag = Move(text) else { throw .invalidValue(argument, text) }
                    options.drag = drag
                case "--select-rectangle":
                    let text = try value(for: argument)
                    let points = text.split(separator: ":").map { $0.split(separator: ",").compactMap { Double($0) } }
                    guard points.count == 2, points.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isFinite) }) else {
                        throw .invalidValue(argument, text)
                    }
                    options.selectRectangle = Segment(
                        a: Vec2(x: points[0][0], z: points[0][1]), b: Vec2(x: points[1][0], z: points[1][1]))
                case "--stand":
                    let text = try value(for: argument)
                    guard let stand = Stand(text) else { throw .invalidValue(argument, text) }
                    options.stands.append(stand)
                case "--add-cushion": options.addCushion = try value(for: argument)
                case "--option-key": options.holdsOption = true
                case _ where argument.hasPrefix("-NS") || argument.hasPrefix("-Apple"):
                    _ = remaining.popFirst()
                default:
                    throw .unknownOption(argument)
                }
            }
            if options.house != nil && options.fixtureHouse != nil {
                throw .conflicting("--house", "--fixture-house")
            }
            if options.selectItem != nil {
                if options.layout == nil { throw .conflicting("--select-item", "without --layout") }
                if options.compareAll { throw .conflicting("--select-item", "--compare-all") }
            }
            if options.showSelected && options.selectItem == nil {
                throw .conflicting("--show-selected", "without --select-item")
            }
            if options.aboutRoom != nil {
                if options.fixtureHouse == nil { throw .conflicting("--about-room", "without --fixture-house") }
                if options.layout == nil { throw .conflicting("--about-room", "without --layout") }
                if options.newLayout { throw .conflicting("--about-room", "--new-layout") }
                if options.renameLayout { throw .conflicting("--about-room", "--rename-layout") }
                if options.renameHouse { throw .conflicting("--about-room", "--rename-house") }
                if options.compareAll { throw .conflicting("--about-room", "--compare-all") }
            }
            if options.renameLayout {
                if options.layout == nil { throw .conflicting("--rename-layout", "without --layout") }
                if options.newLayout { throw .conflicting("--rename-layout", "--new-layout") }
                if options.renameHouse { throw .conflicting("--rename-layout", "--rename-house") }
                if options.compareAll { throw .conflicting("--rename-layout", "--compare-all") }
            }
            if options.deleteLayout != nil {
                if options.fixtureHouse == nil { throw .conflicting("--delete-layout", "without --fixture-house") }
                if options.layout == nil { throw .conflicting("--delete-layout", "without --layout") }
                if options.newLayout { throw .conflicting("--delete-layout", "--new-layout") }
                if options.renameLayout { throw .conflicting("--delete-layout", "--rename-layout") }
                if options.compareAll { throw .conflicting("--delete-layout", "--compare-all") }
            }
            if options.newLayout {
                if options.layout == nil { throw .conflicting("--new-layout", "without --layout") }
                if options.renameHouse { throw .conflicting("--new-layout", "--rename-house") }
                if options.compareAll { throw .conflicting("--new-layout", "--compare-all") }
            }
            if options.selectRectangle != nil {
                if options.layout == nil { throw .conflicting("--select-rectangle", "without --layout") }
                let others: [(Bool, String)] = [
                    (options.drag != nil, "--drag"), (options.selectItem != nil, "--select-item"),
                    (options.selectItems != nil, "--select-items"), (options.compareAll, "--compare-all"),
                    (options.importPath != nil, "--import"), (options.annotate != nil, "--annotate"),
                ]
                if let other = others.first(where: \.0) { throw .conflicting("--select-rectangle", other.1) }
            }
            if options.selectItems != nil {
                if options.selectItem != nil { throw .conflicting("--select-item", "--select-items") }
                if options.layout == nil { throw .conflicting("--select-items", "without --layout") }
                if options.compareAll { throw .conflicting("--select-items", "--compare-all") }
            }
            if options.holdsOption, options.drag == nil, options.hoverPiece == nil, options.dropPiece == nil {
                throw .conflicting("--option-key", "without --drag, --hover-piece or --drop-piece")
            }
            if options.addCushion != nil {
                if options.fixtureHouse == nil { throw .conflicting("--add-cushion", "without --fixture-house") }
                if options.layout == nil { throw .conflicting("--add-cushion", "without --layout") }
                if options.drag != nil { throw .conflicting("--add-cushion", "--drag") }
            }
            if !options.stands.isEmpty {
                if options.layout == nil { throw .conflicting("--stand", "without --layout") }
                // A drag begins at once, before the edits land.
                if options.drag != nil { throw .conflicting("--stand", "--drag") }
                if options.compareAll { throw .conflicting("--stand", "--compare-all") }
            }
            try options.checkIgnoreOptions()
            try options.checkImportOptions()
            try options.checkClosetOptions()
            try options.checkBuiltInOptions()
            try options.checkFinishOptions()
            try options.checkCoveringOptions()
            if options.showsRoom3D {
                if options.room == nil { throw .conflicting("--show-3d", "without --room") }
                if options.compareAll { throw .conflicting("--show-3d", "--compare-all") }
                if options.importPath != nil { throw .conflicting("--show-3d", "--import") }
                if options.annotate != nil { throw .conflicting("--show-3d", "--annotate") }
            }
            if options.deleteRoom != nil && options.deletePiece != nil {
                throw .conflicting("--delete-room", "--delete-piece")
            }
            if options.attachRoom != nil {
                if options.deleteRoom != nil { throw .conflicting("--attach-room", "--delete-room") }
                if options.deletePiece != nil { throw .conflicting("--attach-room", "--delete-piece") }
                if options.compareAll { throw .conflicting("--attach-room", "--compare-all") }
            }
            // `--reshow-sidebar` acts only before a screenshot is written (decision 416).
            if options.reshowsSidebar && options.screenshot == nil {
                throw .conflicting("--reshow-sidebar", "without --screenshot")
            }
            if options.windowSize != nil && options.screenshot == nil {
                throw .conflicting("--window-size", "without --screenshot")
            }
            try options.checkDesignerOptions()
            try options.checkSendOptions()
            try options.checkCaptureOptions()
            try options.checkListingOptions()
            try options.checkProductsOptions()
            try options.checkSuggestionOptions()
            try options.checkConversationOptions()
            try options.checkClosetSheetOption()
            try options.checkPhotoPieceOption()
            try options.checkBuiltInSheetOption()
            return options
        }
    }

    extension StudioLaunchOptions {
        /// The ignored findings' options (decision 1415), and `--show-history` (decision 1528), a group of the same
        /// inspector. `--ignore-finding` saves an ignore in the layout, so each needs
        /// `--fixture-house`, never `--house`, and `--layout`, the layout it is about; the popover and the group are the
        /// inspector's, which Compare All replaces. `--drag` holds an item mid-drag, when nothing can be ignored and the
        /// group shows the layout before the drag. A finding ignored has no popover, so `--ignore-popover` does not go
        /// with `--ignore-finding` of its rule.
        func checkIgnoreOptions() throws(ParseError) {
            let flags = [
                (!ignoreFindings.isEmpty, "--ignore-finding"), (ignorePopover != nil, "--ignore-popover"),
                (showIgnored, "--show-ignored"), (showHistory, "--show-history"),
            ]
            for (isSet, name) in flags where isSet {
                if house != nil || fixtureHouse == nil {
                    throw .conflicting(name, house != nil ? "--house" : "without --fixture-house")
                }
                if layout == nil { throw .conflicting(name, "without --layout") }
                if importPath != nil { throw .conflicting(name, "--import") }
                if annotate != nil { throw .conflicting(name, "--annotate") }
                if drag != nil { throw .conflicting(name, "--drag") }
            }
            if compareAll {
                if ignorePopover != nil { throw .conflicting("--ignore-popover", "--compare-all") }
                if showIgnored { throw .conflicting("--show-ignored", "--compare-all") }
                if showHistory { throw .conflicting("--show-history", "--compare-all") }
            }
            if undoLast && !showHistory { throw .conflicting("--undo", "without --show-history") }
            // Each scrolls the inspector to its own part.
            if showIgnored && showHistory { throw .conflicting("--show-ignored", "--show-history") }
            if let ignorePopover, ignoreFindings.contains(where: { $0.ruleID == ignorePopover }) {
                throw .conflicting("--ignore-popover", "--ignore-finding")
            }
        }

        /// The finish options (decisions 768, 829 and 1192): each needs `--room`, the room whose finishes they show, and
        /// they exclude Compare All, whose inspector has no Room section. `--surface-page` needs the sheet and reads
        /// through the loader `--paint-page` would, so not both; `--tile-correction` needs `--surface-page`; and
        /// `--use-sent-page` opens the sheet itself, from the made-up inbox. `--tiled-finish` and `--surface-page`
        /// store made-up tiles in the house and save its finishes, so each needs `--fixture-house`, never `--house`, as
        /// `--piece-styles` does (decision 1192); so does `--built-in-finish` (decision 1378), and so do `--wall-image`,
        /// `--rug-image`, `--art-photo` and `--art-image`, which store made-up images or pieces (decision 1200), and
        /// `--finishes`, which saves made-up finishes in the room and the layout (decision 1274). `--art-photo` and
        /// `--art-image` each make the piece `made-up-art`, so not both.
        func checkFinishOptions() throws(ParseError) {
            let stored = [
                (finishes != nil, "--finishes"), (!tiledFinishes.isEmpty, "--tiled-finish"),
                (surfacePage != nil, "--surface-page"), (!builtInFinishes.isEmpty, "--built-in-finish"),
                (wallImage != nil, "--wall-image"), (rugImage != nil, "--rug-image"),
                (artPhoto != nil, "--art-photo"), (artImage != nil, "--art-image"),
            ]
            for (isSet, name) in stored where isSet && (house != nil || fixtureHouse == nil) {
                throw .conflicting(name, house != nil ? "--house" : "without --fixture-house")
            }
            if artPhoto != nil && artImage != nil { throw .conflicting("--art-photo", "--art-image") }
            let flags = [
                (finishes != nil, "--finishes"), (finishSheet != nil, "--finish-sheet"),
                (wallImage != nil, "--wall-image"), (rugImage != nil, "--rug-image"),
                (artPhoto != nil, "--art-photo"), (artImage != nil, "--art-image"),
                (!tiledFinishes.isEmpty, "--tiled-finish"), (useSentPage != nil, "--use-sent-page"),
                (!builtInFinishes.isEmpty, "--built-in-finish"),
            ]
            if paintPage != nil, finishSheet == nil { throw .conflicting("--paint-page", "without --finish-sheet") }
            if nixReading != nil, finishSheet == nil { throw .conflicting("--nix-reading", "without --finish-sheet") }
            if surfacePage != nil {
                if finishSheet == nil { throw .conflicting("--surface-page", "without --finish-sheet") }
                if paintPage != nil { throw .conflicting("--surface-page", "--paint-page") }
            }
            if tileCorrection, surfacePage == nil { throw .conflicting("--tile-correction", "without --surface-page") }
            if useSentPage != nil {
                if listingInbox == nil { throw .conflicting("--use-sent-page", "without --listing-inbox") }
                if finishSheet != nil { throw .conflicting("--use-sent-page", "--finish-sheet") }
                if openWaiting != nil { throw .conflicting("--use-sent-page", "--open-waiting") }
            }
            for (isSet, name) in flags where isSet {
                if room == nil { throw .conflicting(name, "without --room") }
                if compareAll { throw .conflicting(name, "--compare-all") }
            }
        }

        /// The conversation options (decision 1218): `--conversation-script` and `--lock` write to the house, so each
        /// needs `--fixture-house`, never `--house`; `--ask` needs the script and `--room`, and `--keep-proposal` needs
        /// `--ask`; and `--ask` excludes each mode, sheet, run and drag that holds the field, which would leave the
        /// request unasked. Suggest… is one, but not `--suggestion-script`, whose index a swap reads.
        func checkConversationOptions() throws(ParseError) {
            for (isSet, name) in [(conversationScript != nil, "--conversation-script"), (lock != nil, "--lock")]
            where isSet && (house != nil || fixtureHouse == nil) {
                throw .conflicting(name, house != nil ? "--house" : "without --fixture-house")
            }
            if lock != nil && room == nil { throw .conflicting("--lock", "without --room") }
            if keepProposal != nil && asks.isEmpty { throw .conflicting("--keep-proposal", "without --ask") }
            guard !asks.isEmpty else { return }
            if conversationScript == nil { throw .conflicting("--ask", "without --conversation-script") }
            if room == nil { throw .conflicting("--ask", "without --room") }
            let others: [(Bool, String)] = [
                (compareAll, "--compare-all"), (improve, "--improve"), (styleGallery, "--style-gallery"),
                (drag != nil, "--drag"), (hoverPiece != nil, "--hover-piece"),
                (editPiece != nil, "--edit-piece"), (deletePiece != nil, "--delete-piece"),
                (deleteRoom != nil, "--delete-room"), (pieceProposal != nil, "--piece-proposal"),
                (piecePicker != nil, "--piece-picker"), (importPath != nil, "--import"),
                (annotate != nil, "--annotate"), (designerSheet, "--designer-sheet"), (design, "--design"),
                (critique != nil, "--critique"), (sendToVisionPro, "--send-to-vision-pro"),
                (renameHouse, "--rename-house"), (generationSettings, "--generation-settings"),
                (accountSettings, "--account-settings"), (importCapture != nil, "--import-capture"),
                (listingURL != nil, "--listing-url"), (openWaiting != nil, "--open-waiting"),
                (finishSheet != nil, "--finish-sheet"), (useSentPage != nil, "--use-sent-page"),
                (coveringSheet != nil, "--covering-sheet"), (artPhoto != nil, "--art-photo"),
                (suggest != nil, "--suggest"), (judgeAllStyles != nil, "--judge-all-styles"),
                (catalogsPane, "--catalogs-pane"), (products.opens, "--products"),
            ]
            if let other = others.first(where: \.0) { throw .conflicting("--ask", other.1) }
        }

        /// The finish file `--finishes` reads: the room's finishes and the layout's proposal, each optional.
        struct FinishScript: Codable, Sendable, Equatable {
            var room: RoomSurfaces?
            var layout: RoomSurfaces?

            static func read(from url: URL) throws -> FinishScript {
                try ContractCoding.decoder.decode(FinishScript.self, from: Data(contentsOf: url))
            }
        }

        /// The covering options (decision 888): `--coverings` and `--covering-sheet` each need `--room` and exclude
        /// Compare All, whose inspector has no Room section. `--coverings` saves made-up coverings in the room and the
        /// layout, so it needs `--fixture-house`, never `--house`, as `--finishes` does (decision 1274).
        func checkCoveringOptions() throws(ParseError) {
            if saveSheet != nil {
                if house != nil || fixtureHouse == nil {
                    throw .conflicting("--save-sheet", house != nil ? "--house" : "without --fixture-house")
                }
                if finishSheet == nil, coveringSheet == nil {
                    throw .conflicting("--save-sheet", "without --finish-sheet or --covering-sheet")
                }
            }
            if browseCoverings != nil, coveringSheet == nil {
                throw .conflicting("--browse-coverings", "without --covering-sheet")
            }
            if coverings != nil && (house != nil || fixtureHouse == nil) {
                throw .conflicting("--coverings", house != nil ? "--house" : "without --fixture-house")
            }
            for (isSet, name) in [(coverings != nil, "--coverings"), (coveringSheet != nil, "--covering-sheet")]
            where isSet {
                if room == nil { throw .conflicting(name, "without --room") }
                if compareAll { throw .conflicting(name, "--compare-all") }
            }
        }

        /// The coverings file `--coverings` reads: the room's coverings and the layout's proposal, each optional.
        struct CoveringScript: Codable, Sendable, Equatable {
            var room: [OpeningCovering]?
            var layout: [OpeningCovering]?

            static func read(from url: URL) throws -> CoveringScript {
                try ContractCoding.decoder.decode(CoveringScript.self, from: Data(contentsOf: url))
            }
        }
    }

    /// `--ignore-finding`'s value: a rule's ID and, after the first `@`, the owner's note.
    struct IgnoreFindingLaunch: Sendable, Equatable {
        var ruleID: String
        var note: String

        init(ruleID: String, note: String = "") {
            self.ruleID = ruleID
            self.note = note
        }

        /// `nil` when no rule is named.
        init?(_ text: String) {
            let parts = text.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard let rule = parts.first, !rule.isEmpty else { return nil }
            self.init(ruleID: rule, note: parts.count > 1 ? parts[1] : "")
        }
    }

    /// `--covering-sheet`'s value: which sheet target and which opening.
    struct CoveringSheetLaunch: Sendable, Equatable {
        var target: CoveringSheetState.Target
        var openingID: String

        init(target: CoveringSheetState.Target, openingID: String) {
            self.target = target
            self.openingID = openingID
        }

        /// From `<opening-id>` or `proposed@<opening-id>`; `nil` for anything else.
        init?(_ text: String) {
            let parts = text.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 {
                guard parts[0] == "proposed", !parts[1].isEmpty else { return nil }
                target = .layout
                openingID = String(parts[1])
            } else {
                guard !text.isEmpty else { return nil }
                target = .room
                openingID = text
            }
        }
    }

    /// `--finish-sheet`'s value: which sheet, and the wall whose row is selected or the built-in whose row is opened,
    /// with the scope chosen in it.
    struct FinishSheetLaunch: Sendable, Equatable {
        var target: FinishSheetState.Target
        var surface: FinishSheetState.Surface
        var wallID: String?
        var featureID: String?
        var reach: FeatureFinishScope.Reach?

        init(
            target: FinishSheetState.Target, surface: FinishSheetState.Surface, wallID: String? = nil,
            featureID: String? = nil, reach: FeatureFinishScope.Reach? = nil
        ) {
            self.target = target
            self.surface = surface
            self.wallID = wallID
            self.featureID = featureID
            self.reach = reach
        }

        /// From `floor`, `walls`, `proposed-floor` or `proposed-walls`, a walls sheet with `@<wall-id>`, or
        /// `built-ins@<feature-id>`, with `@<reach>` for another scope than the row's (decision 1378); `nil` for
        /// anything else.
        init?(_ text: String) {
            if text.hasPrefix("built-ins@") {
                let parts = text.split(separator: "@", omittingEmptySubsequences: false).dropFirst().map(String.init)
                guard (1...2).contains(parts.count), !parts[0].isEmpty else { return nil }
                (target, surface, featureID) = (.room, .builtIns, parts[0])
                if parts.count == 2 {
                    guard let reach = FeatureFinishScope.Reach(rawValue: parts[1]) else { return nil }
                    self.reach = reach
                }
                return
            }
            let parts = text.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
            switch parts[0] {
            case "floor": (target, surface) = (.room, .floor)
            case "walls": (target, surface) = (.room, .walls)
            case "proposed-floor": (target, surface) = (.layout, .floor)
            case "proposed-walls": (target, surface) = (.layout, .walls)
            default: return nil
            }
            if parts.count == 2 {
                guard surface == .walls, !parts[1].isEmpty else { return nil }
                wallID = String(parts[1])
            }
        }
    }

    /// `--tiled-finish`'s value: the surface tiled and the made-up swatch it is tiled with (decision 1192).
    struct TiledFinishLaunch: Sendable, Equatable {
        var surface: TileSurface
        var swatch: SampleSurfaceImages.Swatch

        init(surface: TileSurface, swatch: SampleSurfaceImages.Swatch) {
            self.surface = surface
            self.swatch = swatch
        }

        /// From `floor=<swatch>` or `walls=<swatch>`, the swatch `wallpaper`, `tile` or `planks`; `nil` for anything
        /// else.
        init?(_ text: String) {
            let parts = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let swatch = SampleSurfaceImages.Swatch(rawValue: String(parts[1])) else {
                return nil
            }
            switch parts[0] {
            case "floor": surface = .floor
            case "walls": surface = .wall
            default: return nil
            }
            self.swatch = swatch
        }
    }

    /// `--built-in-finish`'s value: a built-in and the made-up paint its kind in its run is finished in (decision 1378).
    struct BuiltInFinishLaunch: Sendable, Equatable {
        var featureID: String
        var finish: SurfaceFinish
        /// The value as given, for an error that names it.
        var text: String

        /// From `<feature-id>=<#rrggbb>`; `nil` for anything else.
        init?(_ text: String) {
            let parts = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            var form = FinishForm(nil)
            form.entry = .hex
            form.hex = parts[1]
            form.name = "Made-up Paint"
            guard case .success(let finish) = form.finish() else { return nil }
            featureID = parts[0]
            self.finish = finish
            self.text = text
        }
    }

    /// A window's content size in points, from `<width>x<height>`; each at least the window's minimum, 900 by 600.
    struct WindowSize: Sendable, Equatable {
        var width: Double
        var height: Double

        init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }

        init?(_ text: String) {
            let parts = text.split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]), width >= 900,
                height >= 600, width <= 10_000, height <= 10_000
            else { return nil }
            self.init(width: width, height: height)
        }
    }
#endif
