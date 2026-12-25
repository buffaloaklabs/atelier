#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// `--closet-sheet`'s value (decision 1441): add a closet, behind an opening or a new door on a wall when one is
    /// named, or change one.
    struct ClosetSheetLaunch: Sendable, Equatable {
        enum Action: Sendable, Equatable {
            case add
            case change(String)
        }

        var action: Action
        /// The opening or the wall `add` starts at.
        var target: String?

        init(_ action: Action, target: String? = nil) {
            self.action = action
            self.target = target
        }

        /// From `add`, `add@<opening-id|wall-id>` or `<closet-id>`; `nil` for anything else.
        init?(_ text: String) {
            let parts = text.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.allSatisfy({ !$0.isEmpty }) else { return nil }
            if parts[0] == "add" {
                self.init(.add, target: parts.count == 2 ? parts[1] : nil)
            } else {
                guard parts.count == 1 else { return nil }
                self.init(.change(parts[0]))
            }
        }
    }

    extension StudioLaunchOptions {
        /// `--closet-sheet` (decision 1441) needs `--fixture-house`, never `--house`, since its Save writes the room, and
        /// `--room`; it excludes each mode, sheet, run and drag that would hold the sheet or be held by it.
        func checkClosetSheetOption() throws(ParseError) {
            guard closetSheet != nil else { return }
            try checkRoomSheet("--closet-sheet", besides: (builtInSheet != nil, "--built-in-sheet"))
        }

        /// Refuses `name`, a sheet that writes the room, without the made-up house and a room, beside `other`, or beside
        /// any mode, sheet, run or drag.
        func checkRoomSheet(_ name: String, besides other: (Bool, String)) throws(ParseError) {
            if house != nil || fixtureHouse == nil {
                throw .conflicting(name, house != nil ? "--house" : "without --fixture-house")
            }
            if room == nil { throw .conflicting(name, "without --room") }
            let others: [(Bool, String)] = [
                other,
                (compareAll, "--compare-all"), (improve, "--improve"), (styleGallery, "--style-gallery"),
                (drag != nil, "--drag"), (hoverPiece != nil, "--hover-piece"),
                (editPiece != nil, "--edit-piece"), (deletePiece != nil, "--delete-piece"),
                (deleteRoom != nil, "--delete-room"), (attachRoom != nil, "--attach-room"),
                (pieceProposal != nil, "--piece-proposal"), (piecePicker != nil, "--piece-picker"),
                (importPath != nil, "--import"), (annotate != nil, "--annotate"),
                (designerSheet, "--designer-sheet"), (design, "--design"), (critique != nil, "--critique"),
                (sendToVisionPro, "--send-to-vision-pro"), (renameHouse, "--rename-house"),
                (generationSettings, "--generation-settings"), (accountSettings, "--account-settings"),
                (importCapture != nil, "--import-capture"), (listingURL != nil, "--listing-url"),
                (openWaiting != nil, "--open-waiting"), (finishSheet != nil, "--finish-sheet"),
                (useSentPage != nil, "--use-sent-page"), (coveringSheet != nil, "--covering-sheet"),
                (artPhoto != nil, "--art-photo"), (suggest != nil, "--suggest"),
                (judgeAllStyles != nil, "--judge-all-styles"), (catalogsPane, "--catalogs-pane"),
                (tastePane, "--taste-pane"), (products.opens, "--products"), (!asks.isEmpty, "--ask"),
            ]
            if let clash = others.first(where: \.0) { throw .conflicting(name, clash.1) }
        }
    }

    extension StudioModel {
        /// Opens the closet sheet as `launch` asks, or says that it could not, unless the sheet said why itself.
        func openClosetSheet(for launch: ClosetSheetLaunch) {
            let earlier = notice
            let room = session?.room.room
            switch launch.action {
            case .change(let closetID):
                if let slug = selectedRoom { openClosetSheet(changing: closetID, ofRoom: slug) }
            case .add:
                if let target = launch.target, room?.wall(target) != nil {
                    openClosetSheet(onWall: target)
                } else if launch.target.map({ room?.opening($0) != nil }) ?? true {
                    openClosetSheet(adding: launch.target)
                }
            }
            if closetSheet == nil && notice == earlier {
                notice = Notice(message: "The closet sheet could not be opened over this room.")
            }
        }
    }
#endif
