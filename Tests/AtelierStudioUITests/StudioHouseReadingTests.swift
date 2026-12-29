#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// What the window reads again for another Mac's change (decisions 2035 to 2037): the room that changed, and where
    /// its pieces stand.
    @MainActor
    struct StudioHouseReadingTests {
        private let house: House
        private let watcher = StandInHouseWatcher()

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openLivingRect() async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.watchHouse(with: watcher)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            await model.waitForPlacements()
            return model
        }

        private func post(_ changes: HouseChange..., to model: StudioModel) async {
            for change in changes { watcher.post(change) }
            await Task.yield()
            await model.waitForHouseChanges()
            await model.waitForPlacements()
        }

        /// Puts the piece `pieceID` on the first item of its kind in the active layout of `slug`, as the other Mac
        /// would, and returns the layout's name and the item's ID.
        @discardableResult
        private func otherMacPlaces(_ pieceID: String, in slug: String) throws -> (variant: String, itemID: String) {
            let other = try House.open(at: house.url)
            let store = try other.store(forRoom: slug)
            let variant = try store.manifest().activeVariant
            let piece = try #require(try PieceCatalog(house: other).piece(pieceID))
            var layout = try store.layout(variant: variant)
            let index = try #require(layout.items.firstIndex { $0.kind == piece.kind })
            layout.items[index].pieceID = pieceID
            try store.save(layout: layout, variant: variant)
            return (variant, layout.items[index].id)
        }

        /// A change to a room not shown reads that room's row again, not every room (decision 2035).
        @Test func aChangeToARoomNotShownReadsThatRoomAlone() async throws {
            let model = await openLivingRect()
            let before = model.roomsReloadCount
            let slugs = model.rooms.map(\.id).filter { $0 != "living-rect" }.prefix(2)
            try #require(slugs.count == 2)
            for slug in slugs {
                let store = try house.store(forRoom: slug)
                try store.setRoomType(.homeOffice, expecting: try store.room().roomType)
                await post(.room(slug: slug), to: model)
                #expect(model.rooms.first { $0.id == slug }?.roomType == .homeOffice)
            }
            #expect(model.roomsReloadCount == before)
            #expect(model.rooms == StudioModel(house: house, playbook: nil).rooms)
        }

        /// So does the room shown when it changed, and a room that can no longer be read says so in its row.
        @Test func aRoomShownOrUnreadableIsReadAlone() async throws {
            let model = await openLivingRect()
            let before = model.roomsReloadCount
            try house.store(forRoom: "living-rect").addVariant(named: "from-other-mac", copying: "good")
            await post(.room(slug: "living-rect"), to: model)
            await model.waitForVariants()
            #expect(model.variants.contains { $0.id == "from-other-mac" })
            let package = try house.store(forRoom: "bedroom-rect").url
            try Data("not json".utf8).write(to: package.appending(path: "room.json"))
            await post(.room(slug: "bedroom-rect"), to: model)
            #expect(model.rooms.first { $0.id == "bedroom-rect" }?.problem != nil)
            #expect(model.roomsReloadCount == before)
        }

        /// A piece another Mac puts in a room not shown is placed there in PIECES (decision 2036), whichever of the
        /// layout's file and the room's own came.
        @Test(arguments: [true, false])
        func aPiecePlacedOnAnotherMacIsShownAsPlaced(byLayout: Bool) async throws {
            let model = await openLivingRect()
            #expect(model.piecePlacements["harbor-sofa"] == nil)
            let placed = try otherMacPlaces("harbor-sofa", in: "living-l-shaped")
            await post(
                byLayout
                    ? .variant(slug: "living-l-shaped", variant: placed.variant) : .room(slug: "living-l-shaped"),
                to: model)
            let placements = try #require(model.piecePlacements["harbor-sofa"])
            #expect(placements.map(\.roomSlug) == ["living-l-shaped"])
            #expect(placements.map(\.itemID) == [placed.itemID])
        }

        /// So is one it puts in a layout of the room shown that this window has not opened.
        @Test func aPiecePlacedInTheRoomShownIsShownAsPlaced() async throws {
            let model = await openLivingRect()
            let store = try house.store(forRoom: "living-rect")
            var layout = try store.layout(variant: "no-lamps")
            let sofa = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
            layout.items[sofa].pieceID = "harbor-sofa"
            try store.save(layout: layout, variant: "no-lamps")
            await post(.variant(slug: "living-rect", variant: "no-lamps"), to: model)
            #expect(model.piecePlacements["harbor-sofa"]?.map(\.variant) == ["no-lamps"])
            #expect(model.piecePlacements["harbor-sofa"]?.first?.isActive == false)
            // The other Mac makes that layout the room's active one.
            try store.setActiveVariant("no-lamps")
            await post(.room(slug: "living-rect"), to: model)
            #expect(model.piecePlacements["harbor-sofa"]?.first?.isActive == true)
            #expect(model.activeVariant == "good")
        }

        /// A room another Mac deleted no longer has the piece.
        @Test func aRoomDeletedOnAnotherMacHoldsNoPiece() async throws {
            try otherMacPlaces("harbor-sofa", in: "living-l-shaped")
            let model = await openLivingRect()
            #expect(model.piecePlacements["harbor-sofa"]?.count == 1)
            let trash = StandInTrash(folder: house.url.deletingLastPathComponent().appending(path: "trash"))
            _ = try House.open(at: house.url).removeRoom("living-l-shaped", trash: trash)
            await post(.roomList, to: model)
            #expect(model.piecePlacements["harbor-sofa"] == nil)
        }

        /// The catalog and its models say nothing of where a piece stands, so a change to them reads no room, and the
        /// window's own edit coming back reads none either.
        @Test func aCatalogChangeAndAnOwnEditReadNoPlacements() async throws {
            let model = await openLivingRect()
            let marker = PiecePlacement(
                roomSlug: "living-rect", roomName: "Marker", variant: "good", itemID: "marker", isActive: true)
            model.piecePlacements["marker"] = [marker]
            await post(.pieces, to: model)
            #expect(model.piecePlacements["marker"] == [marker])
            await model.apply(.rotate(itemID: "armchair-1", yawDegrees: 45))
            await post(.variant(slug: "living-rect", variant: "good"), .room(slug: "living-rect"), to: model)
            #expect(model.piecePlacements["marker"] == [marker])
        }

        /// Several changes to one room that arrive together read it once, and a reading of every room takes their place.
        @Test func aRoomWaitingToBeReadIsAskedForOnce() async throws {
            let model = await openLivingRect()
            model.refreshPlacements(ofRoom: "living-rect")
            let first = model.placementsTask
            model.refreshPlacements(ofRoom: "living-rect")
            #expect(model.placementsTask == first)
            #expect(model.roomsAwaitingPlacements == ["living-rect"])
            try otherMacPlaces("harbor-sofa", in: "living-l-shaped")
            model.readPlacements()
            #expect(model.roomsAwaitingPlacements.isEmpty)
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"]?.count == 1)
            #expect(model.roomsAwaitingPlacements.isEmpty)
        }
    }
#endif
