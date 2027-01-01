#if os(macOS)
    import AppKit
    import AtelierStudio
    import QuickLook
    import SwiftUI

    /// The studio's window, concept A's plan table (decision 249): the house's rooms on the left, the edited plan with a
    /// reference beside it in the middle over a strip of every layout of the room, and the inspector on the right. In
    /// Compare All the middle is concept B's light table (`CompareAllView`) and the inspector lists the selected rule's
    /// findings on each pinned layout.
    struct StudioWindow: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors
        /// The height the canvas and the conversation's pane share.
        @State private var canvasHeight: CGFloat = 0

        var body: some View {
            // Plain splits rather than `NavigationSplitView`, whose floating sidebar draws in layers a window snapshot
            // cannot capture, so `--screenshot` would show it empty.
            // Collapsing the sidebar narrows its pane to nothing rather than taking it out of the split: a pane added
            // back came back at its narrowest and, on the owner's Mac, under the title bar (decision 416, which amends
            // decision 269).
            HSplitView {
                let width = StudioWindow.sidebarWidth(showing: model.showsSidebar)
                Sidebar(model: model)
                    .frame(
                        minWidth: width.minimum, idealWidth: width.ideal, maxWidth: width.maximum, maxHeight: .infinity
                    )
                    .clipped()
                    .background { SidebarDividerPlacer(width: width.ideal) }
                    .allowsHitTesting(model.showsSidebar)
                    .accessibilityHidden(!model.showsSidebar)
                center
                    .frame(minWidth: StudioWindow.centerMinimumWidth, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                    // On the center pane, since one view takes one sheet: the repair sheet is on the split.
                    .sheet(isPresented: improvePresented) {
                        if let proposal = model.improvementProposal {
                            ImproveSheet(model: model, proposal: proposal)
                        }
                    }
                    .background {
                        // The capture sheet's host, beside the piece sheet's, which it takes turns with (decision 427).
                        Color.clear.sheet(isPresented: captureSheetPresented) {
                            if let state = model.captureSheet {
                                CaptureSheet(model: model, state: state)
                            }
                        }
                    }
                    .background {
                        // The listing sheet's host, which hands over to the capture sheet's placing step (decision 448).
                        Color.clear.sheet(isPresented: listingSheetPresented) {
                            if let state = model.listingSheet {
                                ListingSheet(model: model, state: state)
                            }
                        }
                    }
                    .background {
                        // The address sheet of Add from Product Page…, which adds a row and closes (decision 610).
                        Color.clear.sheet(isPresented: listingAddressPresented) {
                            if let state = model.listingAddress {
                                ListingAddressSheet(model: model, state: state)
                            }
                        }
                    }
                    .background {
                        // New Piece from a Photo…'s sheet, whose photos become a row (decision 2103).
                        Color.clear.sheet(isPresented: photoPiecePresented) {
                            if let state = model.photoPiece {
                                PhotoPieceSheet(model: model, state: state)
                            }
                        }
                    }
                    .background {
                        // The piece sheet's host: the center pane is always there, so the sheet shows with the
                        // sidebar hidden too (the review's I4).
                        Color.clear.sheet(isPresented: pieceSheetPresented) {
                            if let state = model.pieceSheet {
                                PieceSheet(model: model, state: state)
                            }
                        }
                    }
                inspector
                    .frame(
                        minWidth: StudioWindow.inspectorMinimumWidth, idealWidth: 296, maxWidth: 340,
                        maxHeight: .infinity
                    )
                    // On the inspector, since one view takes one sheet (decision 289).
                    .sheet(isPresented: $model.showsStyleGallery) {
                        StyleGallery(model: model)
                    }
                    .background {
                        // The piece picker's own host, since one view takes one sheet.
                        Color.clear.sheet(isPresented: piecePickerPresented) {
                            if let state = model.piecePicker {
                                PiecePicker(model: model, state: state)
                            }
                        }
                    }
                    .background {
                        // Suggest…'s own host (decision 872).
                        Color.clear.sheet(isPresented: suggestionsPresented) {
                            if let state = model.suggestionSheet {
                                SuggestionSheet(model: model, state: state)
                            }
                        }
                    }
            }
            // The split and each pane fill the window: an `HSplitView` takes its panes' ideal height, which with no
            // room selected is a short band of empty states in the middle of the window (decision 390).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar { StudioToolbar(model: model) }
            // Closing the window during a run asks first (decision 376).
            .background { WindowCloseGuardInstaller() }
            // Whether the window is key, which the Edit menu reads (decision 670).
            .background { KeyWindowObserver(model: model) }
            // A sheet over an import shrinks into its row as it goes down (decision 701).
            .background { ImportShrinkInstaller(model: model) }
            .announcesNews(of: model)
            .navigationTitle(model.windowTitle)
            .navigationSubtitle(model.windowSubtitle ?? "")
            .sheet(isPresented: repairPresented) {
                if let proposal = model.repairProposal {
                    RepairSheet(model: model, proposal: proposal)
                }
            }
            // The designer's sheets, each on a view of its own, since one view takes one sheet (decision 376).
            .background {
                Color.clear.sheet(isPresented: designerPresented) { DesignerSheet(model: model) }
            }
            // See the Room with These (decision 1891).
            .background {
                Color.clear.sheet(isPresented: previewPresented) { ProductPreviewSheet(model: model) }
            }
            .background {
                Color.clear.sheet(isPresented: $model.showsModelCalls) { ModelCallsSheet(model: model) }
            }
            .background {
                Color.clear.sheet(isPresented: critiquePresented) { CritiqueSheet(model: model) }
            }
            // Send to Vision Pro (decisions 392 to 395), and Quick Look on the file it wrote.
            .background {
                Color.clear.sheet(isPresented: sendPresented) {
                    if let state = model.sendState {
                        SendSheet(model: model, state: state)
                    }
                }
            }
            .quickLookPreview($model.quickLookURL)
            // New Layout (decision 1863).
            .background {
                Color.clear.sheet(isPresented: newLayoutPresented) {
                    if let sheet = model.newLayout { NewLayoutSheet(model: model, source: sheet.source) }
                }
            }
            // Rename Layout (decision 1865).
            .background {
                Color.clear.sheet(isPresented: renameLayoutPresented) {
                    if let sheet = model.layoutRename { RenameLayoutSheet(model: model, layout: sheet.layout) }
                }
            }
            // About This Room (decision 2152).
            .background {
                Color.clear.sheet(isPresented: roomAboutPresented) {
                    if let sheet = model.roomAbout { RoomAboutSheet(model: model, draft: sheet.draft) }
                }
            }
            // Restore a Deleted Layout (decision 2094).
            .background {
                Color.clear.sheet(isPresented: restoreLayoutPresented) {
                    if let sheet = model.layoutRestore { RestoreLayoutSheet(model: model, state: sheet) }
                }
            }
            // Rename House (decision 417).
            .background {
                Color.clear.sheet(isPresented: renameHousePresented) {
                    if let name = model.houseRename {
                        RenameHouseSheet(model: model, name: name)
                    }
                }
            }
            .background {
                Color.clear.sheet(isPresented: $model.showsGenerationSettings) { GenerationSettingsSheet(model: model) }
            }
            // Settings' Accounts pane (decision 1181).
            .background {
                Color.clear.sheet(isPresented: $model.showsAccountSettings) { AccountSettingsSheet(model: model) }
            }
            // Settings' Taste tab (decision 1251).
            .background {
                Color.clear.sheet(isPresented: $model.showsTaste) {
                    if let taste = model.tasteProvider?() {
                        TasteSettingsSheet(taste: taste, options: StudioLaunch.shared.options) {
                            model.showsTaste = false
                        }
                    }
                }
            }
            // Settings' Catalogs pane (decision 954).
            .background {
                Color.clear.sheet(isPresented: $model.showsCatalogs) {
                    if let catalogs = model.catalogs() { CatalogsSheet(model: model, catalogs: catalogs) }
                }
            }
            // The finish sheet, the room's or the layout's floor or walls (decision 768).
            .background {
                Color.clear.sheet(isPresented: finishSheetPresented) {
                    if let state = model.finishSheet {
                        if let room = model.session?.room.room {
                            // Another sheet opened in this one's place starts with forms of its own.
                            FinishSheet(model: model, state: state, room: room).id(state.id)
                        } else {
                            // The layout closed under the sheet: say so, with a way out (decision 768).
                            FinishSheetGone(model: model)
                        }
                    }
                }
            }
            // The covering sheet, the room's or the layout's proposal for an opening (decision 888).
            .background {
                Color.clear.sheet(isPresented: coveringSheetPresented) {
                    if let state = model.coveringSheet {
                        if let room = model.session?.room.room, let opening = room.opening(state.openingID) {
                            CoveringSheet(model: model, state: state, room: room, opening: opening).id(state.id)
                        } else {
                            CoveringSheetGone(model: model)
                        }
                    }
                }
            }
            // A room update's review, from the import mode (decision 1048).
            .background {
                Color.clear.sheet(isPresented: roomUpdatePresented) {
                    if let state = model.roomUpdate { RoomUpdateSheet(model: model, state: state) }
                }
            }
            // Attach as a Closet to…'s built-ins, over a found closet (decision 1815).
            .background {
                Color.clear.sheet(isPresented: foundClosetPresented) {
                    if let request = model.foundClosetRequest { FoundClosetSheet(model: model, request: request) }
                }
            }
            // Attach to a Room as a Closet…, from a room's row (decision 1323).
            .background {
                Color.clear.sheet(isPresented: closetAttachPresented) {
                    if let request = model.closetAttachRequest { ClosetAttachSheet(model: model, request: request) }
                }
            }
            // Add a Closet… and a closet's Change… (decision 1440).
            .background {
                Color.clear.sheet(isPresented: closetSheetPresented) {
                    if let state = model.closetSheet { ClosetSheet(model: model, state: state) }
                }
            }
            // Add a Built-In… and a built-in's Change… (decision 1733).
            .background {
                Color.clear.sheet(isPresented: builtInSheetPresented) {
                    if let state = model.builtInSheet {
                        if state.removesAll {
                            RemoveBuiltInsSheet(model: model, state: state)
                        } else {
                            BuiltInSheet(model: model, state: state)
                        }
                    }
                }
            }
            // Delete Room…'s confirmation, from a room's row or the File menu (decision 722).
            .background {
                Color.clear.modifier(RoomDeletionDialog(model: model))
            }
            // Judge Styles of All Pieces…'s question, from PIECES' + menu or the File menu (decision 1396).
            .background {
                Color.clear.sheet(isPresented: judgeAllStylesPresented) {
                    if let question = model.judgeAllStylesQuestion {
                        JudgeAllStylesSheet(model: model, question: question)
                    }
                }
            }
            // Delete Piece…'s confirmation from a piece's row; the piece sheet shows its own (decision 665).
            .background {
                Color.clear.modifier(PieceDeletionDialog(model: model, onPieceSheet: false))
            }
            .background {
                Color.clear.sheet(isPresented: critiqueResultPresented) {
                    if let run = model.designRun, let summary = run.critique {
                        CritiqueResultSheet(
                            model: model, summary: summary, savedVariant: run.cards.first?.variant,
                            roomSlug: run.roomSlug)
                    }
                }
            }
        }

        /// The smallest the window's content gets.
        static let minimumSize = CGSize(width: 900, height: 600)
        /// With the sidebar's least width and the two dividers these make the smallest window's width, so no pane runs past
        /// its edge.
        static let centerMinimumWidth: CGFloat = 448
        static let inspectorMinimumWidth: CGFloat = 280

        /// The sidebar pane's widths: 170 to 240 points, 236 ideally, while it shows, and nothing while it is collapsed.
        static func sidebarWidth(showing: Bool) -> (minimum: CGFloat, ideal: CGFloat, maximum: CGFloat) {
            showing ? (170, 236, 240) : (0, 0, 0)
        }

        private var finishSheetPresented: Binding<Bool> {
            Binding(get: { model.finishSheet != nil }, set: { if !$0 { model.dismissFinishSheet() } })
        }

        private var roomUpdatePresented: Binding<Bool> {
            Binding(get: { model.roomUpdate != nil }, set: { if !$0 { model.cancelRoomUpdate() } })
        }

        private var foundClosetPresented: Binding<Bool> {
            Binding(get: { model.foundClosetRequest != nil }, set: { if !$0 { model.foundClosetRequest = nil } })
        }

        private var closetAttachPresented: Binding<Bool> {
            Binding(get: { model.closetAttachRequest != nil }, set: { if !$0 { model.closetAttachRequest = nil } })
        }

        private var closetSheetPresented: Binding<Bool> {
            Binding(get: { model.closetSheet != nil }, set: { if !$0 { model.closeClosetSheet() } })
        }

        private var builtInSheetPresented: Binding<Bool> {
            Binding(get: { model.builtInSheet != nil }, set: { if !$0 { model.closeBuiltInSheet() } })
        }

        private var coveringSheetPresented: Binding<Bool> {
            Binding(get: { model.coveringSheet != nil }, set: { if !$0 { model.dismissCoveringSheet() } })
        }

        private var renameLayoutPresented: Binding<Bool> {
            Binding(get: { model.layoutRename != nil }, set: { if !$0 { model.dismissRenameLayout() } })
        }

        private var roomAboutPresented: Binding<Bool> {
            Binding(get: { model.roomAbout != nil }, set: { if !$0 { model.dismissRoomAbout() } })
        }

        private var restoreLayoutPresented: Binding<Bool> {
            Binding(get: { model.layoutRestore != nil }, set: { if !$0 { model.dismissRestoreLayout() } })
        }

        private var newLayoutPresented: Binding<Bool> {
            Binding(get: { model.newLayout != nil }, set: { if !$0 { model.dismissNewLayout() } })
        }

        private var renameHousePresented: Binding<Bool> {
            Binding(get: { model.houseRename != nil }, set: { if !$0 { model.dismissRenameHouse() } })
        }

        private var judgeAllStylesPresented: Binding<Bool> {
            Binding(get: { model.judgeAllStylesQuestion != nil }, set: { if !$0 { model.cancelJudgeAllStyles() } })
        }

        private var sendPresented: Binding<Bool> {
            Binding(get: { model.sendState != nil }, set: { if !$0 { model.dismissSend() } })
        }

        private var critiquePresented: Binding<Bool> {
            Binding(get: { model.critiqueSheet != nil }, set: { if !$0 { model.dismissCritique() } })
        }

        private var critiqueResultPresented: Binding<Bool> {
            Binding(
                get: { model.showsCritiqueResult && model.designRun?.critique != nil },
                set: { if !$0 { model.showsCritiqueResult = false } })
        }

        private var previewPresented: Binding<Bool> {
            Binding(
                get: { model.productPreview?.phase == .asking },
                set: { if !$0, model.productPreview?.phase == .asking { model.endProductPreview() } })
        }

        private var designerPresented: Binding<Bool> {
            Binding(get: { model.designerSheet != nil }, set: { if !$0 { model.dismissDesigner() } })
        }

        private var suggestionsPresented: Binding<Bool> {
            Binding(get: { model.suggestionSheet != nil }, set: { if !$0 { model.closeSuggestions() } })
        }

        private var piecePickerPresented: Binding<Bool> {
            Binding(get: { model.piecePicker != nil }, set: { if !$0 { model.closePiecePicker() } })
        }

        private var listingSheetPresented: Binding<Bool> {
            Binding(get: { model.listingSheet != nil }, set: { if !$0 { model.closeListingSheet() } })
        }

        private var listingAddressPresented: Binding<Bool> {
            Binding(get: { model.listingAddress != nil }, set: { if !$0 { model.cancelListingAddress() } })
        }

        private var photoPiecePresented: Binding<Bool> {
            Binding(get: { model.photoPiece != nil }, set: { if !$0 { model.cancelPhotoPiece() } })
        }

        private var captureSheetPresented: Binding<Bool> {
            Binding(get: { model.captureSheet != nil }, set: { if !$0 { model.cancelCapture() } })
        }

        private var pieceSheetPresented: Binding<Bool> {
            Binding(get: { model.pieceSheet != nil }, set: { if !$0 { model.dismissPieceSheet() } })
        }

        private var repairPresented: Binding<Bool> {
            Binding(get: { model.repairProposal != nil }, set: { if !$0 { model.dismissRepair() } })
        }

        private var improvePresented: Binding<Bool> {
            Binding(
                get: { model.improvementProposal != nil }, set: { if !$0 { model.dismissImprovement() } })
        }

        @ViewBuilder
        private var inspector: some View {
            if model.mode == .importing {
                ImportView(model: model)
            } else if model.mode == .compareAll {
                CompareInspector(model: model)
            } else {
                Inspector(model: model)
                    .environment(\.itemNames, model.itemNames)
            }
        }

        @ViewBuilder
        private var center: some View {
            if model.mode == .importing {
                AnnotationCanvas(model: model)
            } else if model.selectedRoom != nil, model.mode == .compareAll {
                CompareAllView(model: model)
            } else if model.selectedRoom != nil {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Group {
                            // The room in 3D in the plan's place, the strip and inspector kept (decision 834).
                            if model.showsRoom3D {
                                Room3DView(model: model)
                            } else {
                                CanvasArea(model: model)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        SpokenChangesBar(model: model)
                        // The designer conversation, its transcript at most 40% of the height (decision 1214).
                        if model.showsConversation {
                            Rectangle().fill(colors.border).frame(height: 1)
                            ConversationPane(model: model, maximumTranscriptHeight: canvasHeight * 0.4)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        canvasHeight = $0
                    }
                    Rectangle().fill(colors.border).frame(height: 1)
                    LayoutStrip(model: model)
                }
            } else {
                ContentUnavailableView(
                    model.rooms.isEmpty ? "No Rooms Yet" : "No Room Selected", systemImage: "square.split.2x2",
                    description: Text(
                        model.rooms.isEmpty
                            ? "Choose File > Import… to add rooms from a MagicPlan plan or a scan."
                            : "Choose a room in the sidebar."))
            }
        }
    }

    /// Puts the sidebar's divider at its ideal width once, as a drag would (decision 2083). A split view whose divider was
    /// never placed lays its panes out afresh when a mode swaps what they hold, and the center, which comes first, then
    /// takes all but their least widths; a divider that was placed stays where it is.
    private struct SidebarDividerPlacer: NSViewRepresentable {
        /// The sidebar's ideal width; 0 while it is hidden, when there is nothing to place yet.
        let width: CGFloat

        func makeNSView(context: Context) -> Placer { Placer() }

        func updateNSView(_ view: Placer, context: Context) {
            view.width = width
            view.needsLayout = true
        }

        final class Placer: NSView {
            var width: CGFloat = 0
            private var isPlaced = false

            override func layout() {
                super.layout()
                guard !isPlaced, width > 0, window != nil, bounds.width > 0, let split = enclosingSplit else { return }
                isPlaced = true
                let width = width
                // After this layout pass, which the split view is in the middle of.
                DispatchQueue.main.async { split.setPosition(width, ofDividerAt: 0) }
            }

            private var enclosingSplit: NSSplitView? {
                var view = superview
                while let current = view {
                    if let split = current as? NSSplitView { return split }
                    view = current.superview
                }
                return nil
            }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
    }
#endif
