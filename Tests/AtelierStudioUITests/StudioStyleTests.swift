#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The layout's style in the window: the picker's choices, a change of style as one undoable step that rescores the
    /// layout and its badge, and the style fit section (decisions 285 and 286).
    @MainActor
    struct StudioStyleTests {
        private let house: House
        private let playbook: Playbook

        init() throws {
            house = try smallFixtureHouse()
            playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: playbook)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func theChoicesAreThePlaybooksProfilesByTitle() async throws {
            let model = try await openGood()
            let titles = model.styleChoices.map(\.title)
            #expect(titles == titles.sorted())
            #expect(Set(model.styleChoices.map(\.id)) == Set(playbook.profiles.map(\.id)))
            #expect(model.activeStyleID == nil && model.activeStyleName == "None")
        }

        /// The owner's personal profile is a style too, after the playbook's, by its title (decision 293); a made-up
        /// one under a temporary data directory stands in for the owner's.
        @Test func thePersonalProfileIsOfferedByItsTitle() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            try FileManager.default.copyItem(
                at: repoRoot.appending(path: "Tests/Support/Playbook/extra/personal.md"),
                to: data.appending(path: "profile.md"))
            let loaded = try #require(StudioPlaybook.load(environment: ["ATELIER_DATA_DIR": data.path])).get()
            let personal = try #require(loaded.personal)
            let model = StudioModel(house: house, playbook: loaded)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(
                model.styleChoices.map(\.id) == loaded.profiles.sorted { $0.title < $1.title }.map(\.id) + ["owner"])
            await model.setStyle(personal.id)
            #expect(model.session?.profile?.id == "owner")
            // To the owner it is "your taste" wherever the app names a layout's style (decision 1496).
            #expect(model.activeStyleName == "Your taste")
            #expect(model.styleTitle("owner") == "Your taste" && model.styleTitle(nil) == "No style")
            #expect(model.styleTag("owner") == "your taste" && model.styleTag("japandi") == "japandi")
            #expect(model.fitProfile?.id == "owner")
            // Of the pieces' styles it is "your taste" (decision 1399), while prompts read the profile's own title.
            #expect(model.styleTitles["owner"] == "your taste")
            #expect(model.pieceStyleProfiles.last?.title == "The owner's taste")
        }

        /// The studio's loader reads the learned targets of the data directory, which alone make a personal profile
        /// (decision 1240).
        @Test func theStudioLoadsTheLearnedTargets() throws {
            let data = FileManager.default.temporaryDirectory.appending(path: "learned-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: data) }
            let environment = ["ATELIER_DATA_DIR": data.path]
            let file = Playbook.standardLearnedTargets(environment: environment)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var learned = LearnedTargets()
            learned.targets = [
                LearnedTargets.Target(
                    tendency: Tendency(measure: .lowness, minimum: 0.6, maximum: nil),
                    acceptedAt: Date(timeIntervalSince1970: 1_790_000_000), liked: 6, disliked: 4,
                    roomTypes: [.livingRoom])
            ]
            try ContractCoding.encoder.encode(learned).write(to: file)
            let loaded = try #require(StudioPlaybook.load(environment: environment)).get()
            #expect(loaded.personal?.id == DesignProfile.learnedOnlyID)
            #expect(loaded.learned == learned)
        }

        /// A personal profile whose ID a design profile has is left out everywhere: the choices, the session's
        /// profiles and a layout's lookup all take the design profile (decision 304).
        @Test func aPersonalProfileSharingADesignProfilesIDIsLeftOut() throws {
            var personal = try #require(
                Playbook.load(
                    from: repoRoot.appending(path: "Playbook"),
                    personalProfile: repoRoot.appending(path: "Tests/Support/Playbook/extra/personal.md")
                ).personal)
            let shipped = try #require(playbook.profiles.first)
            personal.id = shipped.id
            var colliding = playbook
            colliding.personal = personal
            let model = StudioModel(house: house, playbook: colliding)
            #expect(model.styleChoices.map(\.id).filter { $0 == shipped.id }.count == 1)
            #expect(model.styleChoices.allSatisfy { $0.kind != .personal })
            let profiles = StudioModel.profiles(in: colliding)
            #expect(profiles.count == playbook.profiles.count)
            #expect(profiles.first { $0.id == shipped.id } == shipped)
        }

        @Test func withoutAPersonalProfileOnlyThePlaybooksAreOffered() async throws {
            let model = try await openGood()
            #expect(playbook.personal == nil)
            #expect(model.styleChoices.count == playbook.profiles.count)
        }

        @Test func changingTheStyleRescoresTheLayoutAndItsBadge() async throws {
            let model = try await openGood()
            let plain = try #require(model.session?.report)
            await model.setStyle("classical-symmetry")
            let session = try #require(model.session)
            #expect(session.profile?.id == "classical-symmetry")
            #expect(session.report.profileID == "classical-symmetry")
            #expect(model.activeStyleName == session.profile?.title)
            let entry = try #require(model.variants.first { $0.id == "good" })
            #expect(entry.profileID == "classical-symmetry")
            #expect(entry.softScore == session.report.softScore)
            #expect(session.undoName == "Change Style")
            #expect(try house.store(forRoom: "living-rect").history().count == 1)
            await model.undo()
            #expect(model.session?.profile == nil)
            #expect(model.session?.report == plain)
            #expect(model.variants.first { $0.id == "good" }?.profileID == nil)
        }

        @Test func choosingTheSameStyleChangesNothing() async throws {
            let model = try await openGood()
            await model.setStyle(nil)
            #expect(model.session?.canUndo == false)
            #expect(try house.store(forRoom: "living-rect").history().isEmpty)
        }

        @Test func theStyleIsNotChangedInCompareAllOrDuringADrag() async throws {
            let model = try await openGood()
            #expect(model.canChangeStyle)
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            #expect(!model.canChangeStyle)
            await model.setStyle("japandi")
            #expect(model.activeStyleID == nil)
            model.cancelDrag()
            model.mode = .compareAll
            #expect(!model.canChangeStyle)
        }

        @Test func anUnknownStyleIsNamedSoAndJudgedAsNone() async throws {
            let model = try await openGood()
            await model.apply(.setProfile(profileID: "made-up-style"))
            #expect(model.activeStyleID == "made-up-style")
            #expect(model.activeStyleName == "made-up-style (unknown)")
            #expect(model.session?.profile == nil)
            #expect(model.styleFit == nil)
        }

        @Test func theFitIsTheLayoutsOwnOrTheOneChosen() async throws {
            let model = try await openGood()
            #expect(model.styleFit == nil)
            model.fitProfileID = "japandi"
            let japandi = try #require(playbook.profile(id: "japandi"))
            let session = try #require(model.session)
            #expect(model.styleFit == ProfileFit.measure(session.layout, in: session.room, profile: japandi))
            #expect(model.activeStyleID == nil)
            await model.setStyle("classical-symmetry")
            #expect(model.styleFit?.profileID == "classical-symmetry")
        }

        @Test func theDeferralsAreListedAsCheckListsThem() async throws {
            let model = try await openGood()
            await model.setStyle("classical-symmetry")
            let report = try #require(model.session?.report)
            #expect(model.deferralLines == (report.deferrals ?? []).map(StyleFitText.deferralLine))
        }
    }
#endif
