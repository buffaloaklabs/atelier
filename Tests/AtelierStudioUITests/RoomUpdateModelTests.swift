#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A room update's review in the import mode (decision 1048), over a made-up house and made-up plans.
    @MainActor
    struct RoomUpdateModelTests {
        private let house: House
        private let before: URL
        private let after: URL

        init() throws {
            house = try smallFixtureHouse()
            let folder = try temporaryDirectory()
            let pair = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated())
            before = folder.appending(path: "before")
            after = folder.appending(path: "after")
            try pair.before.write(to: before)
            try pair.after.write(to: after)
        }

        /// A model with the before plan's room added as "Made-up Living", its sample layouts saved, and the after plan
        /// imported.
        private func importing() async throws -> (StudioModel, String) {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.importFile(at: before)
            await model.addFoundRoom(0, name: "Made-up Living", ceilingHeight: 2.44, roomType: .livingRoom)
            let slug = try #require(model.annotation?.slug)
            let store = try house.store(forRoom: slug)
            for (name, layout) in SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room()) {
                try store.addVariant(named: name, layout: layout)
            }
            await model.importFile(at: after)
            return (model, slug)
        }

        @Test func aMatchedFoundRoomOffersUpdate() async throws {
            let (model, slug) = try await importing()
            #expect(model.updateMatches == [RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID)])
            #expect(model.updateMatch(forFoundRoom: 0)?.slug == slug)
            #expect(model.updateCandidates(forFoundRoom: 0).map(\.slug) == [slug])
        }

        /// Each found room says whether it is new or updates one the house holds (decision 1855).
        @Test func aFoundRoomSaysWhetherItIsNew() async throws {
            let (model, slug) = try await importing()
            #expect(model.updateTarget(forFoundRoom: 0)?.slug == slug)
            #expect(RoomUpdateText.rowStatus(isInHouse: true) == "In the house")
            #expect(RoomUpdateText.addsSecond("Made-up Living").contains("choose Update Made-up Living…"))
            let fresh = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            await fresh.importFile(at: after)
            #expect(fresh.updateTarget(forFoundRoom: 0) == nil)
            #expect(RoomUpdateText.rowStatus(isInHouse: false) == "New")
            #expect(!RoomUpdateText.newRoomNote(canChoose: false).contains("Update a Room"))
        }

        /// The buttons fit the pane at its narrowest, 280 points less its margins, whichever are offered (decision 1855):
        /// a wider row was centered and cut the whole pane off on both sides.
        @Test func theButtonsNeverWidenThePane() async throws {
            let (model, _) = try await importing()
            let review = try #require(model.importReview)
            let closet = Closet(id: "closet", outline: [], ceilingHeight: 2.44, openingIDs: [])
            let target = ClosetAttachTarget(
                parentIndex: 0, parentName: "Made-up Living", slug: nil,
                proposal: ClosetProposal(
                    foundIndex: 0, closet: closet, recognized: false, ceilingUnconfirmed: false, gap: 0.1))
            for targets in [[], [target]] {
                model.foundClosets.targets[0] = targets
                let host = NSHostingController(rootView: FoundRoomButtons(model: model, review: review))
                #expect(host.sizeThatFits(in: CGSize(width: 256, height: 2000)).width <= 256)
            }
        }

        @Test func theReviewChecksTheLayoutsAndUpdateWritesAndShowsTheChecklist() async throws {
            let (model, slug) = try await importing()
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            #expect(model.roomUpdate?.isChecking == true)
            #expect(model.isPresentingSheet)
            await model.waitForRoomUpdate()
            let review = try #require(model.roomUpdate?.review)
            #expect(model.roomUpdate?.isChecking == false)
            #expect(review.newVariants.map(\.name) == ["reading-corner-updated"])
            await model.applyRoomUpdate()
            #expect(model.roomUpdate == nil)
            #expect(model.mode == .importing && model.annotation?.slug == slug)
            #expect(model.annotation?.checklist.open.contains { $0.id == "door-2" } == true)
            #expect(model.notice?.message.hasPrefix("Updated Made-up Living.") == true)
            let store = try house.store(forRoom: slug)
            #expect(try store.manifest().variants.map(\.name).contains("reading-corner-updated"))
            #expect(model.imports.first?.rooms.first?.status == .updated(slug: slug))
        }

        @Test func choicesReachTheReview() async throws {
            let (model, slug) = try await importing()
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            await model.waitForRoomUpdate()
            let fireplace = try #require(
                model.roomUpdate?.review?.plan.proposals.first { $0.feature.kind == .fireplace })
            // Every proposal starts unchecked while the position reading is unconfirmed (decision 1056).
            #expect(model.roomUpdate?.review?.plan.room.fixedFeatures.isEmpty == true)
            model.setRoomUpdateFeature(fireplace.id, included: true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.review?.plan.room.fixedFeatures.map(\.kind) == [.fireplace])
            let ceiling = try #require(model.roomUpdate?.review?.plan.conflicts.first { $0.value == .ceiling })
            model.setRoomUpdateKeepsOld(ceiling.value, true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.review?.plan.room.ceilingHeight == ceiling.old)
        }

        /// The owner's floor stands until they choose MagicPlan's; choosing theirs again leaves no choice (decision
        /// 1388).
        @Test func theFloorsChoiceReachesTheReview() async throws {
            let (model, slug) = try await importing()
            let slate = SurfaceFinish(kind: .tile, name: "Made-up Slate", source: .lab)
            let store = try house.store(forRoom: slug)
            let room = try store.room()
            let answer = RoomAnswer.surfaces(RoomSurfaces(floor: slate))
            try store.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: answer, actor: .user))
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            // Nothing to choose until the review is read.
            model.setRoomUpdateKeepsFloor(false)
            #expect(model.roomUpdate?.choices == .defaults)
            await model.waitForRoomUpdate()
            var plan = try plan(model)
            #expect(plan.floorConflict?.keepsOld == true && plan.room.surfaces?.floor == slate)
            let host = NSHostingView(rootView: RoomUpdateSheet(model: model, state: try #require(model.roomUpdate)))
            host.frame = CGRect(x: 0, y: 0, width: 560, height: 700)
            host.layoutSubtreeIfNeeded()
            #expect(RoomUpdateText.finishesWithoutChoice(plan) == ["carried: floor"])

            model.setRoomUpdateKeepsFloor(false)
            await model.waitForRoomUpdate()
            plan = try self.plan(model)
            #expect(plan.floorConflict?.keepsOld == false)
            #expect(plan.room.surfaces?.floor == MagicPlanFloorTypes.finish(for: "Hardwood"))
            #expect(RoomUpdateText.finishesWithoutChoice(plan).isEmpty)

            model.setRoomUpdateKeepsFloor(true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.choices == .defaults)
            #expect(try self.plan(model).room.surfaces?.floor == slate)
        }

        @Test func anUncheckedRemovalReachesTheReview() async throws {
            let folder = try temporaryDirectory()
            let pair = try SyntheticMagicPlanUpdate.pair(
                of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
            try pair.before.write(to: folder.appending(path: "before"))
            try pair.after.write(to: folder.appending(path: "after"))
            let library = ImportLibrary(house: house)
            let record = try library.create(from: folder.appending(path: "before"))
            let gone = SyntheticMagicPlanUpdate.CabinetUID.gone
            let slug = try library.add(
                0, of: record.id, name: "Made-up Living", ceilingHeight: 2.44, roomType: .livingRoom, features: [gone]
            ).slug
            let model = StudioModel(house: house, playbook: nil)
            await model.importFile(at: folder.appending(path: "after"))
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            await model.waitForRoomUpdate()
            // The plan has new cabinets, none of them checked, so the box starts unchecked.
            #expect(model.roomUpdate?.review?.plan.room.fixedFeatures.map(\.sourceUID) == [gone])
            model.setRoomUpdateRemoval("baseCabinet-1", removed: true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.review?.plan.room.fixedFeatures.isEmpty == true)
            model.setRoomUpdateRemoval("baseCabinet-1", removed: false)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.review?.plan.room.fixedFeatures.map(\.id) == ["baseCabinet-1"])
        }

        /// A house room with the cabinets `features` of the made-up before plan, its first finished in Hale Navy, and
        /// the review of the after plan over it.
        private func cabinetReview(_ features: Set<String>) async throws -> StudioModel {
            let folder = try temporaryDirectory()
            let pair = try SyntheticMagicPlanUpdate.pair(
                of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
            try pair.before.write(to: folder.appending(path: "before"))
            try pair.after.write(to: folder.appending(path: "after"))
            let library = ImportLibrary(house: house)
            let record = try library.create(from: folder.appending(path: "before"))
            let slug = try library.add(
                0, of: record.id, name: "Made-up Living", ceilingHeight: 2.44, roomType: .livingRoom,
                features: features
            ).slug
            let store = try house.store(forRoom: slug)
            var room = try store.room()
            for index in room.fixedFeatures.indices {
                room.fixedFeatures[index].bodyFinish = SurfaceFinish(kind: .paint, name: "Hale Navy", source: .lab)
            }
            room.schemaVersion = room.lowestSchemaVersion
            try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
            let model = StudioModel(house: house, playbook: nil)
            await model.importFile(at: folder.appending(path: "after"))
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            await model.waitForRoomUpdate()
            return model
        }

        /// Beside new cabinets left out a removal starts unchecked and says why; with none left out it is checked.
        @Test func theReviewListsARemovalChecked() async throws {
            let model = try await cabinetReview([SyntheticMagicPlanUpdate.CabinetUID.gone])
            var plan = try #require(model.roomUpdate?.review?.plan)
            #expect(RoomUpdateText.removals(plan).map(\.isRemoved) == [false])
            #expect(
                RoomUpdateText.removal(of: "baseCabinet-1", in: plan)
                    == "Remove baseCabinet-1, finished in Hale Navy: no longer in the plan. MagicPlan may have redrawn "
                    + "it: see the new ones above")
            model.setRoomUpdateFeatures(
                plan.proposals.filter { $0.feature.kind == .baseCabinet }.map(\.id), included: true)
            await model.waitForRoomUpdate()
            plan = try #require(model.roomUpdate?.review?.plan)
            #expect(RoomUpdateText.removals(plan).map(\.featureID) == ["baseCabinet-1"])
            #expect(RoomUpdateText.removals(plan).allSatisfy { $0.isRemoved })
            #expect(
                RoomUpdateText.removal(of: "baseCabinet-1", in: plan)
                    == "Remove baseCabinet-1, finished in Hale Navy: no longer in the plan")
        }

        /// A removal's box checked and unchecked again leaves the cabinet as it was, to be asked about next time; one
        /// that starts checked and is unchecked makes the cabinet the owner's (decision 1579).
        @Test func aRemovalSetBackIsNoChoice() async throws {
            let gone = SyntheticMagicPlanUpdate.CabinetUID.gone
            let model = try await cabinetReview([gone])
            model.setRoomUpdateRemoval("baseCabinet-1", removed: true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.choices.removals == ["baseCabinet-1": true])
            #expect(model.roomUpdate?.review?.plan.room.fixedFeatures.isEmpty == true)
            model.setRoomUpdateRemoval("baseCabinet-1", removed: false)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.choices == .defaults)
            #expect(model.roomUpdate?.review?.plan.room.fixedFeatures.map(\.sourceUID) == [gone])

            // With the new cabinets brought in the box starts checked, so unchecking it is a choice.
            let plan = try plan(model)
            model.setRoomUpdateFeatures(
                plan.proposals.filter { $0.feature.kind == .baseCabinet }.map(\.id), included: true)
            await model.waitForRoomUpdate()
            #expect(RoomUpdateText.removals(try self.plan(model)).map(\.isRemoved) == [true])
            model.setRoomUpdateRemoval("baseCabinet-1", removed: false)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.choices.removals == ["baseCabinet-1": false])
            let kept = try #require(try self.plan(model).room.fixedFeature("baseCabinet-1"))
            #expect(kept.sourceUID == nil)
            model.setRoomUpdateRemoval("baseCabinet-1", removed: true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.choices.removals.isEmpty == true)
        }

        /// The room's only cabinet deleted in MagicPlan and a passage up to its ceiling drawn, in a room whose ceiling the
        /// owner measured lower (decisions 1576 to 1578).
        @Test func theLastCabinetKeepsItsBoxAndANewPassageFitsTheOwnersCeiling() async throws {
            typealias UID = SyntheticMagicPlanUpdate.CabinetUID
            let folder = try temporaryDirectory()
            let before = try SyntheticMagicPlanUpdate.pair(
                of: try fixtureCatalog.room("living-rect").validated(), cabinets: true
            ).before
            var after = before
            var spec = after.floors[0].rooms[0]
            spec.furniture = [.plain("sofa", width: 2, depth: 0.9, height: 0.85, at: Vec2(x: 2, z: 3), uid: "mu-sofa")]
            // The south wall has no opening.
            let south = try #require(spec.points.map(\.z).max())
            let index = try #require(
                spec.points.indices.first { index in
                    let next = spec.points[(index + 1) % spec.points.count]
                    return abs(spec.points[index].z - south) < 1e-6 && abs(next.z - south) < 1e-6
                })
            spec.items.append(
                .init(element: .wideOpening, symbolID: "dooropening", wallIndex: index, u: 0.5, width: 1.2))
            after.floors[0].rooms[0] = spec
            try before.write(to: folder.appending(path: "before"))
            try after.write(to: folder.appending(path: "after"))
            let library = ImportLibrary(house: house)
            let record = try library.create(from: folder.appending(path: "before"))
            let magicPlans = record.rooms[0].room.ceilingHeight
            let slug = try library.add(
                0, of: record.id, name: "Made-up Living", ceilingHeight: magicPlans - 0.05, roomType: .livingRoom,
                features: [UID.gone]
            ).slug
            let model = StudioModel(house: house, playbook: nil)
            await model.importFile(at: folder.appending(path: "after"))
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            await model.waitForRoomUpdate()
            var plan = try plan(model)
            #expect(plan.issues.isEmpty, "\(plan.issues)")
            #expect(model.roomUpdate?.review?.canApply == true)
            #expect(plan.ceiling == nil && plan.conflicts.isEmpty)
            #expect(abs(try #require(plan.room.opening("passage-1")).height - (magicPlans - 0.05)) < 1e-6)
            #expect(plan.proposals.isEmpty && RoomUpdateText.hasFeatureChoices(plan))
            #expect(RoomUpdateText.removals(plan).map(\.isRemoved) == [true])
            // As tall as its sections, and no taller than a short window (decision 2079).
            let sheet = RoomUpdateSheet(model: model, state: try #require(model.roomUpdate))
            func height(_ room: CGFloat) -> CGFloat {
                NSHostingView(rootView: sheet.environment(\.sheetRoom, room)).fittingSize.height
            }
            let whole = height(2000)
            #expect(whole == height(3000) && whole > 380, "\(whole)")
            #expect(height(380) <= 380)
            model.setRoomUpdateRemoval("baseCabinet-1", removed: false)
            await model.waitForRoomUpdate()
            plan = try self.plan(model)
            #expect(plan.room.fixedFeatures.map(\.id) == ["baseCabinet-1"])
        }

        @Test func theReviewSaysWhichCabinetTakesItsRunsFinish() async throws {
            typealias UID = SyntheticMagicPlanUpdate.CabinetUID
            let model = try await cabinetReview([UID.kept, UID.moved])
            model.setRoomUpdateFeature(UID.added, included: true)
            await model.waitForRoomUpdate()
            let plan = try #require(model.roomUpdate?.review?.plan)
            let added = try #require(plan.proposals.first { $0.id == UID.added })
            #expect(RoomUpdateText.label(added, in: plan).contains(" · takes its run's finish, Hale Navy"))
            #expect(!RoomUpdateText.featuresWithoutBoxes(plan).contains { $0.contains("run's finish") })
        }

        /// A group's box writes each member, and each write sets the group: the review is read again once.
        @Test func aGroupsBoxReadsTheReviewOnce() async throws {
            let (model, slug, _) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            model.findBuiltIns(inRoom: slug)
            await model.waitForRoomUpdate()
            let plan = try #require(model.roomUpdate?.review?.plan)
            let ids = try #require(RoomUpdateText.featureGroups(plan).first { $0.proposalIDs.count > 1 }).proposalIDs
            let bindings = FeatureChoiceRows.bindings(ids, chosen: plan.accepted) {
                model.setRoomUpdateFeatures($0, included: $1)
            }
            bindings[0].wrappedValue = true
            let first = model.roomUpdateTask
            for index in bindings.indices.dropFirst() { bindings[index].wrappedValue = true }
            #expect(model.roomUpdateTask == first)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.review?.plan.accepted == Set(ids))
        }

        /// A reading that fails leaves the review as it was, so its box asks for the same again, once for a group.
        @Test func aBoxAnswersAfterAReadingFailed() async throws {
            let (model, slug, recordID) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            model.findBuiltIns(inRoom: slug)
            await model.waitForRoomUpdate()
            let plan = try #require(model.roomUpdate?.review?.plan)
            let ids = try #require(RoomUpdateText.featureGroups(plan).first { $0.proposalIDs.count > 1 }).proposalIDs
            let file = ImportLibrary(house: house).url.appending(path: recordID).appending(path: "plan.xml")
            let stored = try Data(contentsOf: file)
            try Data("not a plan".utf8).write(to: file)
            model.setRoomUpdateFeatures(ids, included: true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.problem != nil && model.roomUpdate?.review?.plan.accepted.isEmpty == true)
            try stored.write(to: file)
            let bindings = FeatureChoiceRows.bindings(ids, chosen: plan.accepted) {
                model.setRoomUpdateFeatures($0, included: $1)
            }
            let failed = model.roomUpdateTask
            bindings[0].wrappedValue = true
            let again = model.roomUpdateTask
            #expect(again != failed)
            for index in bindings.indices.dropFirst() { bindings[index].wrappedValue = true }
            #expect(model.roomUpdateTask == again)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.problem == nil && model.roomUpdate?.review?.plan.accepted == Set(ids))
        }

        /// `--accept-features` brings a room's cabinets in with it, and `--check-feature` checks one box of the review,
        /// so its run's box is mixed (decision 1378).
        @Test func aLaunchReviewsAnUpdateWithOneCabinetChecked() async throws {
            typealias UID = SyntheticMagicPlanUpdate.CabinetUID
            let folder = try temporaryDirectory()
            let pair = try SyntheticMagicPlanUpdate.pair(
                of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
            try pair.before.write(to: folder.appending(path: "before"))
            try pair.after.write(to: folder.appending(path: "after"))
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", house.url.path, "--import", folder.appending(path: "before").path,
                "--add-found", "0=Made-up-Living", "--accept-features", "--update-from",
                folder.appending(path: "after").path, "--check-feature", UID.added,
            ])
            let model = StudioModel(house: house, playbook: nil)
            await model.importFile(at: folder.appending(path: "before"))
            await StudioLaunch.addFound(options, model: model)
            let slug = try #require(model.annotation?.slug)
            #expect(try house.store(forRoom: slug).room().fixedFeatures.count == 3)
            await StudioLaunch.reviewUpdate(from: folder.appending(path: "after"), options, model: model)
            let plan = try #require(model.roomUpdate?.review?.plan)
            #expect(plan.accepted == [UID.added])
            let group = try #require(RoomUpdateText.featureGroups(plan).first { $0.proposalIDs.contains(UID.added) })
            #expect(group.proposalIDs.count == 3)
            #expect(RoomUpdateText.removals(plan).map(\.isRemoved) == [true])
        }

        /// A house whose "Made-up Living" was added from a plan with a run of three cabinets, with none brought in.
        private func addedWithoutCabinets() throws -> (model: StudioModel, slug: String, recordID: String) {
            let folder = try temporaryDirectory()
            try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
                .after.write(to: folder.appending(path: "plan"))
            let library = ImportLibrary(house: house)
            let record = try library.create(from: folder.appending(path: "plan"))
            let slug = try library.add(
                0, of: record.id, name: "Made-up Living", ceilingHeight: 2.44, roomType: .livingRoom
            ).slug
            return (StudioModel(house: house, playbook: nil), slug, record.id)
        }

        @Test func theSidebarItemIsOffForACaptureRoom() async throws {
            let (model, slug, recordID) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            #expect(model.builtInsProblems[slug] == nil)
            #expect(model.builtInsProblems["living-rect"] == "This room did not come from a MagicPlan plan.")
            model.findBuiltIns(inRoom: "living-rect")
            #expect(model.roomUpdate == nil)
            // Off too once the stored plan is gone.
            try FileManager.default.removeItem(
                at: ImportLibrary(house: house).url.appending(path: recordID).appending(path: "plan.xml"))
            model.reloadImports()
            await model.waitForBuiltInsProblems()
            #expect(
                model.builtInsProblems[slug] == "The plan this room came from is not in the house's imports folder.")
        }

        /// The rooms' plans are looked for off the main actor: until they are, the item is off and gives no reason.
        @Test func theSidebarItemIsOffUntilTheFirstAnswer() async throws {
            let (model, slug, _) = try addedWithoutCabinets()
            #expect(!model.canFindBuiltIns(inRoom: slug) && !model.canFindBuiltIns(inRoom: "living-rect"))
            #expect(model.builtInsProblems.isEmpty)
            model.findBuiltIns(inRoom: slug)
            #expect(model.roomUpdate == nil)
            await model.waitForBuiltInsProblems()
            #expect(model.canFindBuiltIns(inRoom: slug) && !model.canFindBuiltIns(inRoom: "living-rect"))
        }

        /// File > Find Built-Ins in Its Plan… opens the selected room's review, as its row does (decision 1706).
        @Test func theFileMenuFindsTheSelectedRoomsBuiltIns() async throws {
            let (model, slug, _) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            model.selectRoom("living-rect")
            #expect(!model.canFindBuiltInsInSelectedRoom)
            model.selectRoom(slug)
            #expect(model.canFindBuiltInsInSelectedRoom)
            model.findBuiltInsInSelectedRoom()
            #expect(model.roomUpdate?.slug == slug)
            // Off under the review it opened.
            #expect(!model.canFindBuiltInsInSelectedRoom)
        }

        /// What an earlier reading found is dropped once a later one was asked for.
        @Test func aLaterReloadsAnswerWins() async throws {
            let (model, slug, recordID) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            let earlier = model.builtInsReading
            try FileManager.default.removeItem(
                at: ImportLibrary(house: house).url.appending(path: recordID).appending(path: "plan.xml"))
            model.reloadImports()
            // The answers of before stand until the new ones are in.
            #expect(model.canFindBuiltIns(inRoom: slug))
            await model.waitForBuiltInsProblems()
            #expect(!model.canFindBuiltIns(inRoom: slug))
            let problems = model.builtInsProblems
            model.receiveBuiltInsProblems([:], ofRooms: [slug], reading: earlier)
            #expect(model.builtInsProblems == problems && !model.canFindBuiltIns(inRoom: slug))
        }

        /// Which import a room came from is settled with the review, so a plan gone by then is said in the sheet.
        @Test func aPlanGoneByTheTimeItIsChosenIsSaidInTheSheet() async throws {
            let (model, slug, recordID) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            try FileManager.default.removeItem(at: ImportLibrary(house: house).url.appending(path: recordID))
            model.findBuiltIns(inRoom: slug)
            #expect(model.roomUpdate?.isChecking == true && model.notice == nil)
            await model.waitForRoomUpdate()
            #expect(
                model.roomUpdate?.problem == "None of the house's imports says which plan this room came from.")
            #expect(model.roomUpdate?.review == nil && model.roomUpdate?.isChecking == false)
        }

        /// Find Built-Ins, the closet sheet and the Add sheet are never up together, whichever opened first.
        @Test func findBuiltInsHoldsTheClosetAndAddSheetsOffAndIsHeldByThem() async throws {
            let (model, slug, recordID) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            model.selectRoom(slug)
            await model.waitForVariants()
            model.openClosetSheet()
            #expect(model.closetSheet != nil)
            model.findBuiltIns(inRoom: slug)
            #expect(model.roomUpdate == nil)
            model.closeClosetSheet()
            model.findBuiltIns(inRoom: slug)
            #expect(model.roomUpdate != nil)
            model.openClosetSheet()
            #expect(model.closetSheet == nil)
            await model.waitForRoomUpdate()
            model.cancelRoomUpdate()

            model.openImport(recordID)
            model.openAddRoomForm(0)
            #expect(model.addRoomForm != nil && model.isPresentingSheet && !model.editMenuReachesLayout)
            model.findBuiltIns(inRoom: slug)
            #expect(model.roomUpdate == nil)
            model.addRoomForm = nil
            await model.waitForBuiltInsProblems()
            model.findBuiltIns(inRoom: slug)
            #expect(model.roomUpdate != nil)
            model.openAddRoomForm(0)
            #expect(model.addRoomForm == nil)
            await model.waitForRoomUpdate()
            model.cancelRoomUpdate()
        }

        @Test func findBuiltInsOpensTheReviewOverTheStoredPlan() async throws {
            let (model, slug, _) = try addedWithoutCabinets()
            await model.waitForBuiltInsProblems()
            model.findBuiltIns(inRoom: slug)
            #expect(model.roomUpdate?.builtInsRoom == "Made-up Living" && model.isPresentingSheet)
            await model.waitForRoomUpdate()
            let review = try #require(model.roomUpdate?.review)
            #expect(review.isRereading && review.plan.accepted.isEmpty && !review.canApply)
            #expect(review.plan.offered.filter { $0.feature.kind == .baseCabinet }.count == 3)
            // A group's box chooses all of it at once.
            let group = try #require(RoomUpdateText.featureGroups(review.plan).first { $0.proposalIDs.count > 1 })
            model.setRoomUpdateFeatures(group.proposalIDs, included: true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.review?.plan.accepted == Set(group.proposalIDs))
            await model.applyRoomUpdate()
            #expect(model.roomUpdate == nil && model.annotation?.slug == slug)
            let count = group.proposalIDs.count
            #expect(model.notice?.message == "Brought \(count) built-ins into Made-up Living from its plan.")
            #expect(try house.store(forRoom: slug).room().fixedFeatures.count == count)
        }

        @Test func aRoomChangedMeanwhileKeepsTheSheetAndSaysSo() async throws {
            let (model, slug) = try await importing()
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            await model.waitForRoomUpdate()
            let store = try house.store(forRoom: slug)
            let room = try store.room()
            try store.replaceRoom(
                with: try room.answering(.ceilingHeight(2.6)), expecting: room,
                recording: HistoryEntry(
                    timestamp: Date(), variant: "main", roomAnswer: .ceilingHeight(2.6), actor: .user))
            await model.applyRoomUpdate()
            #expect(model.roomUpdate != nil)
            #expect(model.roomUpdate?.problem == RoomUpdateError.store(.roomChanged).description)
            #expect(model.roomUpdate?.review?.plan.before.ceilingHeight == 2.6)
            model.cancelRoomUpdate()
            #expect(model.roomUpdate == nil)
        }

        // MARK: Closets (decision 1465)

        /// The made-up suite of `SyntheticMagicPlanUpdate.closetPair()` imported and added with its three closets and the
        /// layouts named, its room changed by `edit`, and the review of the after plan, changed by `change`, over it.
        private func suiteReview(
            layouts: [String] = [], edit: (inout Room) -> Void = { _ in },
            change: (inout SyntheticMagicPlanExport) -> Void = { _ in }
        ) async throws -> (model: StudioModel, slug: String) {
            let folder = try temporaryDirectory()
            var pair = SyntheticMagicPlanUpdate.closetPair()
            change(&pair.after)
            try pair.before.write(to: folder.appending(path: "before"))
            try pair.after.write(to: folder.appending(path: "after"))
            let library = ImportLibrary(house: house)
            let record = try library.create(from: folder.appending(path: "before"))
            let slug = try library.add(
                0, of: record.id, name: "Made-up Suite", ceilingHeight: 2.5, roomType: .bedroom
            ).slug
            let store = try house.store(forRoom: slug)
            var room = try store.room()
            for (name, layout) in SyntheticMagicPlanUpdate.closetLayouts(for: room) where layouts.contains(name) {
                try store.addVariant(named: name, layout: layout)
            }
            edit(&room)
            room.schemaVersion = room.lowestSchemaVersion
            try ContractCoding.encoder.encode(try room.validated()).write(to: store.url.appending(path: "room.json"))
            let model = StudioModel(house: house, playbook: nil)
            await model.importFile(at: folder.appending(path: "after"))
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            await model.waitForRoomUpdate()
            return (model, slug)
        }

        private func plan(_ model: StudioModel) throws -> RoomUpdatePlan {
            try #require(model.roomUpdate?.review?.plan)
        }

        /// The ID in the house of the suite's closet called `name`.
        private func closetID(_ name: String, in model: StudioModel) throws -> String {
            try #require(try plan(model).before.closets?.first { $0.name == name }?.id)
        }

        /// The after plan without the coat closet's door, so that closet has no place.
        private static func withoutCoatsDoor(_ export: inout SyntheticMagicPlanExport) {
            export.floors[0].rooms[0].items.removeAll { $0.uid == "a17e1013.00001013" }
        }

        /// A room whose coat closet is the owner's drawing.
        private static func drawnCoats(_ room: inout Room) {
            for index in room.closets?.indices ?? 0..<0 where room.closets?[index].name == "Made-up Coat Closet" {
                room.closets?[index].sourceUID = nil
                room.closets?[index].origin = .annotated
            }
        }

        /// A room whose walk-in the owner made 0.3 m shallower than MagicPlan's, with a ceiling of 2.3 m.
        private static func changedWalkIn(_ room: inout Room) {
            room.closets = room.closets?.map { closet in
                guard closet.name == "Made-up Walk-in", let far = closet.outline.map(\.z).min() else { return closet }
                var changed = closet
                changed.outline = closet.outline.map { $0.z == far ? Vec2(x: $0.x, z: far + 0.3) : $0 }
                changed.ceilingHeight = 2.3
                return changed
            }
        }

        /// Each setter changes the plan, and none of them undoes another choice.
        @Test func closetChoicesReachTheReview() async throws {
            let walkIn = "Made-up Walk-in"
            let (model, _) = try await suiteReview(
                layouts: ["coats"],
                edit: { room in
                    room.ceilingHeight = 2.45
                    for index in room.walls.indices { room.walls[index].height = 2.45 }
                    Self.changedWalkIn(&room)
                },
                change: { export in
                    export.floors[0].rooms[0].ceilingHeight = 2.6
                    export.floors[0].rooms[0].furniture = [
                        .plain(
                            "basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 7.7, z: 3.7),
                            uid: "mu-suite-cabinet")
                    ]
                    for index in export.floors[0].rooms.indices
                    where export.floors[0].rooms[index].label == walkIn {
                        export.floors[0].rooms[index].ceilingHeight = 2.4
                    }
                })
            let coatsID = try closetID("Made-up Coat Closet", in: model)
            let walkInID = try closetID(walkIn, in: model)
            let old = try #require(try plan(model).before.closet(walkInID))
            let ceiling = UnconfirmedValue.closetCeiling(closetID: walkInID)

            // Other choices, made first.
            model.setRoomUpdateFeature("mu-suite-cabinet", included: true)
            await model.waitForRoomUpdate()
            model.setRoomUpdateKeepsOld(.ceiling, true)
            await model.waitForRoomUpdate()

            var new = try #require(RoomUpdateText.newClosets(try plan(model)).first)
            #expect(try new.isAdded && RoomUpdateText.newClosets(plan(model)).count == 1)
            model.setRoomUpdateCloset(new.foundIndex, included: false)
            #expect(model.roomUpdate?.isChecking == true && model.roomUpdate?.review != nil)
            await model.waitForRoomUpdate()
            new = try #require(RoomUpdateText.newClosets(try plan(model)).first)
            #expect(!new.isAdded)
            #expect(try plan(model).room.closets?.contains { $0.name == "Made-up Pantry" } == false)

            var removal = try #require(RoomUpdateText.closetRemovals(try plan(model)).first)
            #expect(removal.closetID == coatsID && !removal.isRemoved)
            model.setRoomUpdateClosetRemoval(coatsID, removed: true)
            await model.waitForRoomUpdate()
            removal = try #require(RoomUpdateText.closetRemovals(try plan(model)).first)
            #expect(removal.closetID == coatsID && removal.isRemoved)
            #expect(try plan(model).room.closet(coatsID) == nil)

            #expect(RoomUpdateText.closetShapeConflicts(try plan(model)).map(\.keepsOld) == [false])
            #expect(try plan(model).room.closet(walkInID)?.outline != old.outline)
            model.setRoomUpdateKeepsShape(walkInID, true)
            await model.waitForRoomUpdate()
            #expect(RoomUpdateText.closetShapeConflicts(try plan(model)).map(\.keepsOld) == [true])
            #expect(try plan(model).room.closet(walkInID)?.outline == old.outline)

            // Its ceiling is asked about here, and not among the answers.
            #expect(RoomUpdateText.closetCeilingConflicts(try plan(model)).map(\.value) == [ceiling])
            #expect(RoomUpdateText.answerConflicts(try plan(model)).map(\.value) == [.ceiling])
            #expect(try plan(model).room.closet(walkInID)?.ceilingHeight == 2.4)
            model.setRoomUpdateKeepsOld(ceiling, true)
            await model.waitForRoomUpdate()

            let last = try plan(model)
            #expect(last.room.closet(walkInID)?.ceilingHeight == 2.3 && last.room.ceilingHeight == 2.45)
            #expect(last.accepted == ["mu-suite-cabinet"])
            #expect(RoomUpdateText.newClosets(last).map(\.isAdded) == [false])
            #expect(RoomUpdateText.closetRemovals(last).map(\.isRemoved) == [true])
            #expect(last.room.closet(walkInID)?.outline == old.outline)
        }

        @Test func aBlockedClosetKeepsUpdateOff() async throws {
            let (model, slug) = try await suiteReview(edit: Self.drawnCoats, change: Self.withoutCoatsDoor)
            let id = try closetID("Made-up Coat Closet", in: model)
            #expect(try plan(model).blockedClosets == [id])
            #expect(model.roomUpdate?.review?.canApply == false)
            #expect(RoomUpdateText.closetRemovals(try plan(model)).map(\.isRemoved) == [false])
            let before = try house.store(forRoom: slug).room()
            await model.applyRoomUpdate()
            #expect(model.roomUpdate != nil)
            #expect(try house.store(forRoom: slug).room() == before)
            model.setRoomUpdateClosetRemoval(id, removed: true)
            await model.waitForRoomUpdate()
            #expect(try plan(model).blockedClosets.isEmpty && model.roomUpdate?.review?.canApply == true)
            await model.applyRoomUpdate()
            #expect(model.roomUpdate == nil)
            #expect(try house.store(forRoom: slug).room().closet(id) == nil)
        }

        /// The owner unchecks the removal of a closet gone with its door: it stops the update, and its box stays to be
        /// checked again.
        @Test func aGoneClosetWithNoPlaceKeepsItsBox() async throws {
            let (model, _) = try await suiteReview(change: Self.withoutCoatsDoor)
            let id = try closetID("Made-up Coat Closet", in: model)
            func boxes() throws -> [String] {
                RoomUpdateText.closetRemovals(try plan(model)).map { "\($0.closetID) \($0.isRemoved)" }
            }
            #expect(try boxes() == ["\(id) true"] && model.roomUpdate?.review?.canApply == true)
            model.setRoomUpdateClosetRemoval(id, removed: false)
            await model.waitForRoomUpdate()
            #expect(try plan(model).blockedClosets == [id])
            #expect(try boxes() == ["\(id) false"] && model.roomUpdate?.review?.canApply == false)
            // The box was checked with no choice made, so unchecking it is one.
            #expect(model.roomUpdate?.choices.closetRemovals == [id: false])
            model.setRoomUpdateClosetRemoval(id, removed: true)
            await model.waitForRoomUpdate()
            #expect(try boxes() == ["\(id) true"] && model.roomUpdate?.review?.canApply == true)
            #expect(model.roomUpdate?.choices == .defaults)
        }

        /// Checking a box and unchecking it again is no choice: a closet kept for its furniture stays MagicPlan's, and
        /// a later update asks again.
        @Test func aRemovalCheckedAndUncheckedIsNoChoice() async throws {
            let (model, _) = try await suiteReview(layouts: ["coats"])
            let id = try closetID("Made-up Coat Closet", in: model)
            func isRemoved() throws -> [Bool] { RoomUpdateText.closetRemovals(try plan(model)).map(\.isRemoved) }
            let before = RoomUpdateText.closets(try #require(model.roomUpdate?.review))
            #expect(try isRemoved() == [false])
            model.setRoomUpdateClosetRemoval(id, removed: true)
            await model.waitForRoomUpdate()
            #expect(try isRemoved() == [true] && model.roomUpdate?.choices.closetRemovals == [id: true])
            model.setRoomUpdateClosetRemoval(id, removed: false)
            await model.waitForRoomUpdate()
            #expect(try isRemoved() == [false] && model.roomUpdate?.choices == .defaults)
            #expect(try plan(model).room.closet(id)?.sourceUID != nil)
            let after = RoomUpdateText.closets(try #require(model.roomUpdate?.review))
            #expect(after == before && !after.contains { $0.contains("yours from now on") }, "\(after)")
        }

        /// The same of one that stops the update: its box stays, and Update Room stays off.
        @Test func aBlockedClosetsRemovalUncheckedIsNoChoice() async throws {
            let (model, _) = try await suiteReview(edit: Self.drawnCoats, change: Self.withoutCoatsDoor)
            let id = try closetID("Made-up Coat Closet", in: model)
            for removed in [true, false] {
                model.setRoomUpdateClosetRemoval(id, removed: removed)
                await model.waitForRoomUpdate()
                #expect(RoomUpdateText.closetRemovals(try plan(model)).map(\.isRemoved) == [removed])
            }
            #expect(model.roomUpdate?.choices == .defaults && model.roomUpdate?.review?.canApply == false)
        }

        /// A choice made on a review that is being read again, or is gone, changes nothing.
        @Test func aClosetChoiceNeedsAReviewThatIsRead() async throws {
            let (model, _) = try await suiteReview()
            let index = try #require(RoomUpdateText.newClosets(try plan(model)).first?.foundIndex)
            let id = try closetID("Made-up Coat Closet", in: model)
            func chooseAll() {
                model.setRoomUpdateCloset(index, included: false)
                model.setRoomUpdateClosetRemoval(id, removed: false)
                model.setRoomUpdateKeepsShape(id, true)
            }
            model.readRoomUpdate()
            let reading = model.roomUpdateTask
            chooseAll()
            #expect(model.roomUpdateTask == reading && model.roomUpdate?.choices == .defaults)
            await model.waitForRoomUpdate()
            #expect(RoomUpdateText.newClosets(try plan(model)).map(\.isAdded) == [true])
            // Nor while the update is being written.
            let read = model.roomUpdateTask
            model.isAnswering = true
            chooseAll()
            model.isAnswering = false
            #expect(model.roomUpdateTask == read && model.roomUpdate?.choices == .defaults)
            model.cancelRoomUpdate()
            chooseAll()
            #expect(model.roomUpdate == nil && model.roomUpdateTask == nil)
        }

        @Test func updatingWithClosetsShowsThemOnTheChecklist() async throws {
            let (model, slug) = try await suiteReview(change: { export in
                export.floors[0].ceilingHeight = 2.5
                for index in export.floors[0].rooms.indices
                where export.floors[0].rooms[index].label == "Made-up Pantry" {
                    export.floors[0].rooms[index].ceilingHeight = nil
                }
            })
            await model.applyRoomUpdate()
            #expect(model.annotation?.slug == slug)
            let closets = try house.store(forRoom: slug).room().closets ?? []
            #expect(closets.compactMap(\.name) == ["Made-up Linen Closet", "Made-up Walk-in", "Made-up Pantry"])
            let pantry = try #require(closets.last?.id)
            let value = UnconfirmedValue.closetCeiling(closetID: pantry)
            #expect(model.annotation?.unconfirmed.filter { $0 == value }.count == 1)
            let rows = model.annotation?.checklist.open.filter { $0.group == .toMeasure } ?? []
            #expect(rows.filter { $0.title.contains("Made-up Pantry") }.count == 1, "\(rows)")
        }

        /// `--update-from` over the made-up suite: a closet drawn at launch and the suite's own layouts, in place of the
        /// living room's (decision 1466).
        @Test func aLaunchReviewsTheSuitesClosets() async throws {
            let folder = try temporaryDirectory()
            let pair = SyntheticMagicPlanUpdate.closetPair()
            let before = folder.appending(path: "before")
            let after = folder.appending(path: "after")
            try pair.before.write(to: before)
            try pair.after.write(to: after)
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", house.url.path, "--import", before.path, "--add-found", "0=Made-up-Suite",
                "--update-from", after.path,
            ])
            let model = StudioModel(house: house, playbook: nil)
            await model.importFile(at: before)
            await StudioLaunch.addFound(options, model: model)
            let slug = try #require(model.annotation?.slug)
            await StudioLaunch.reviewUpdate(from: after, options, model: model)
            #expect(try house.store(forRoom: slug).manifest().variants.map(\.name).suffix(2) == ["good", "coats"])
            let review = try #require(model.roomUpdate?.review)
            #expect(review.canApply && model.notice == nil)
            #expect(RoomUpdateText.newClosets(review.plan).map(\.isAdded) == [true])
            #expect(
                RoomUpdateText.closetRemovals(review.plan).map(\.closetID)
                    == [try closetID("Made-up Coat Closet", in: model)])
            #expect(RoomUpdateText.closetRemovals(review.plan).map(\.isRemoved) == [false])
            #expect(review.plan.closets.contains(.unchanged(closetID: try closetID("Made-up Cedar Closet", in: model))))
        }

        /// The sheet over the suite's review, with each control, and with a closet that stops the update.
        @Test func theClosetsSectionCompiles() async throws {
            func layOut(_ model: StudioModel) throws {
                let host = NSHostingView(rootView: RoomUpdateSheet(model: model, state: try #require(model.roomUpdate)))
                host.frame = NSRect(x: 0, y: 0, width: 560, height: 700)
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width == 560)
            }
            let (model, _) = try await suiteReview(
                layouts: ["good", "coats"],
                edit: Self.changedWalkIn,
                change: { export in
                    for index in export.floors[0].rooms.indices { export.floors[0].rooms[index].ceilingHeight = 2.4 }
                })
            #expect(RoomUpdateText.closetShapeConflicts(try plan(model)).count == 1)
            // The linen closet's too: MagicPlan changed every ceiling.
            #expect(RoomUpdateText.closetCeilingConflicts(try plan(model)).count == 2)
            try layOut(model)
            let (blocked, _) = try await suiteReview(edit: Self.drawnCoats, change: Self.withoutCoatsDoor)
            #expect(try !plan(blocked).blockedClosets.isEmpty)
            try layOut(blocked)
        }

        @Test func launchOptionsParseAndConflict() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--house", "/tmp/h", "--import", "/tmp/before", "--add-found", "0=Made-up-Living",
                "--update-from", "/tmp/after", "--apply-update",
            ])
            #expect(options.updateFrom == URL(fileURLWithPath: "/tmp/after") && options.applyUpdate)
            let pinned = try StudioLaunchOptions.parse([
                "app", "--house", "/tmp/h", "--import", "/tmp/before", "--add-found", "0=A", "--update-from",
                "/tmp/after",
                "--now", "2026-12-17T18:00:00Z",
            ])
            #expect(pinned.now == ISO8601DateFormatter().date(from: "2026-12-17T18:00:00Z"))
            for arguments in [
                ["--import", "/tmp/before", "--update-from", "/tmp/after"],
                ["--import", "/tmp/before", "--add-found", "0=A", "--apply-update"],
                [
                    "--import", "/tmp/before", "--add-found", "0=A", "--update-from", "/tmp/after", "--answer-row",
                    "door-1",
                ],
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.self, "\(arguments)") {
                    try StudioLaunchOptions.parse(["app", "--house", "/tmp/h"] + arguments)
                }
            }
        }

        // MARK: Finding an update, and the way back (decisions 2060 to 2062)

        @Test func updatingARoomFromItsMenuSelectsItsFoundRoom() async throws {
            let (model, slug) = try await importing()
            await model.importFile(at: after, updating: slug)
            #expect(model.importReview?.selectedRoom == 0 && model.notice == nil)
            await model.importFile(at: after, updating: "living-rect")
            #expect(model.notice?.message == ImportText.noMatch(model.roomName("living-rect")))
            // A plan of two rooms opens on its first; the room asked for is its second.
            let folder = try temporaryDirectory().appending(path: "two-rooms")
            let rooms = try ["living-rect", "bedroom-rect"].map { try fixtureCatalog.room($0).validated() }
            try SyntheticMagicPlanExport.row(of: rooms).write(to: folder)
            await model.importFile(at: folder)
            #expect(model.importReview?.selectedRoom == 0)
            await model.addFoundRoom(1, name: "Made-up Bedroom", ceilingHeight: 2.44, roomType: .bedroom)
            let bedroom = try #require(model.annotation?.slug)
            await model.importFile(at: folder, updating: bedroom)
            #expect(model.importReview?.selectedRoom == 1 && model.notice == nil)
        }

        @Test func theChecklistLeadsBackToTheImport() async throws {
            let (model, slug) = try await importing()
            let record = try #require(model.importReview?.record.id)
            model.annotateRoom(slug)
            #expect(model.importReview == nil && model.importReturn?.id == record)
            // The room shown is not one more to update.
            #expect(model.importReturn?.updatable == 0)
            // Another room's list, opened from this one, still leads back.
            model.annotateRoom("living-rect")
            #expect(model.importReturn?.id == record)
            model.returnToImport()
            #expect(model.annotation == nil && model.importReview?.record.id == record)
            model.endImport()
            #expect(model.importReturn == nil)
            model.annotateRoom("living-rect")
            #expect(model.importReturn == nil)
        }

        @Test func theUpdatedRoomIsDrawnBehindTheReview() async throws {
            let (model, slug) = try await importing()
            model.openRoomUpdate(foundRoom: 0, slug: slug, how: .sourceUID)
            await model.waitForRoomUpdate()
            let plan = try #require(model.roomUpdate?.review?.plan)
            #expect(model.roomUpdate?.scene != nil)
            let changed = RoomUpdateText.changedOnPlan(plan)
            #expect(!changed.isEmpty)
            #expect(changed.allSatisfy { plan.room.wall($0) != nil || plan.room.opening($0) != nil })
            #expect(UpdatedRoomPlan.changes(in: plan).count == changed.count)
        }
    }
#endif
