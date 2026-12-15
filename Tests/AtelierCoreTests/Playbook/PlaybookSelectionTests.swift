import AtelierCore
import Foundation
import Testing

struct PlaybookSelectionTests {
    typealias Support = PlaybookTestSupport

    /// Where each selected entry came from, as `<file>/<entry id>`, `arrangement`/`avoid` and the text's start.
    private func labels(_ selection: PlaybookSelection) -> [String] {
        selection.entries.map { entry in
            switch entry {
            case .roomType(let path, _, let entry), .general(let path, _, let entry): "\(path)/\(entry.id)"
            case .arrangement(let guidance): "arrangement: \(guidance.text)"
            case .avoid(let guidance): "avoid: \(guidance.text)"
            case .coveringGuidance(let guidance): "coveringGuidance: \(guidance.text)"
            }
        }
    }

    @Test func aLivingRoomTakesGeneralAndLivingRoom() throws {
        let playbook = try Playbook.load(from: Support.shipped)
        let selection = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: nil)
        #expect(
            labels(selection) == [
                "living-room.md/the-table-within-reach", "general.md/keep-the-way-in-clear",
                "living-room.md/seats-close-enough-to-talk", "general.md/light-where-people-sit",
            ])
        #expect(selection.trimmed == 0)
        #expect(selection.profile == nil)
        #expect(selection.personal == nil)
        // The estimate is the rendered text's, headings and filled placeholders included.
        let text = selection.text(constants: .standard, catalog: .standard)
        #expect(selection.estimatedTokens == PlaybookSelection.estimatedTokens(text))
    }

    @Test func anOtherRoomTakesGeneralOnly() throws {
        let playbook = try Playbook.load(from: Support.shipped, override: Support.override)
        for roomType in [RoomType.other, .unspecified] {
            let selection = PlaybookSelection.select(from: playbook, roomType: roomType, profile: nil)
            #expect(
                labels(selection) == ["general.md/keep-the-way-in-clear", "general.md/light-where-people-sit"],
                "\(roomType)")
        }
        let office = PlaybookSelection.select(from: playbook, roomType: .homeOffice, profile: nil)
        #expect(labels(office).first == "study-nook.md/a-chair-at-the-desk")
    }

    @Test func theProfileComesFirstInTheRoundRobin() throws {
        let playbook = try Playbook.load(from: Support.shipped)
        let profile = try #require(playbook.profiles.first)
        let selection = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: profile)
        #expect(
            labels(selection) == [
                "arrangement: Float the sofa so the group faces the window.",
                "living-room.md/the-table-within-reach", "general.md/keep-the-way-in-clear",
                "avoid: A rug that stops short of the seats.",
                "living-room.md/seats-close-enough-to-talk", "general.md/light-where-people-sit",
            ])
        #expect(selection.profile == profile)
    }

    @Test func theBudgetTrimsWholeEntriesAndCountsThem() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        let profile = try #require(playbook.profiles.first { $0.id == "mid-century-modern" })
        let full = PlaybookSelection.select(
            from: playbook, roomType: .livingRoom, profile: profile, budgetTokens: 100_000)
        #expect(full.trimmed == 0)

        let selection = PlaybookSelection.select(
            from: playbook, roomType: .livingRoom, profile: profile, budgetTokens: 200)
        #expect(selection.estimatedTokens <= 200)
        #expect(selection.trimmed > 0)
        #expect(selection.entries.count + selection.trimmed == full.entries.count)
        // Whole entries in the same order, and the next one would pass the budget.
        #expect(Array(full.entries.prefix(selection.entries.count)) == selection.entries)
        #expect(
            selection.estimatedTokens
                == PlaybookSelection.estimatedTokens(selection.text(constants: .standard, catalog: .standard)))
        var withNext = selection
        withNext.entries.append(full.entries[selection.entries.count])
        #expect(PlaybookSelection.estimatedTokens(withNext.text(constants: .standard, catalog: .standard)) > 200)
    }

    @Test func tokensAreUTF8BytesOverFourRoundedUp() {
        #expect(PlaybookSelection.estimatedTokens("") == 0)
        #expect(PlaybookSelection.estimatedTokens("abcd") == 1)
        #expect(PlaybookSelection.estimatedTokens("abcde") == 2)
        #expect(PlaybookSelection.estimatedTokens("1′") == 1)  // 4 bytes
        #expect(PlaybookSelection.defaultBudgetTokens == 2500)
    }

    @Test func placeholdersAreFilledFromTheConstants() throws {
        let playbook = try Playbook.load(from: Support.shipped)
        let selection = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: nil)
        let text = selection.text(constants: .standard, catalog: .standard)
        let ideal = RuleConstants.standard.coffeeTableGapIdeal
        let acceptable = RuleConstants.standard.coffeeTableGapAcceptable
        #expect(text.contains("0.36–0.46 m (1′ 2″–1′ 6″)"))
        #expect(
            text.contains(
                "\(ideal.lowerBound)–\(ideal.upperBound) m (\(Length.feetAndInches(ideal.lowerBound))–"
                    + "\(Length.feetAndInches(ideal.upperBound)))"))
        #expect(
            text.contains(
                "\(acceptable.lowerBound)–\(acceptable.upperBound) m (\(Length.feetAndInches(acceptable.lowerBound))–"
                    + "\(Length.feetAndInches(acceptable.upperBound)))"))
        #expect(text.contains("at least 1.22 m (4′ 0″)"))
        #expect(!text.contains("{threshold:"))

        var constants = RuleConstants.standard
        constants.coffeeTableGapIdeal = 0.4...0.5
        #expect(selection.text(constants: constants, catalog: .standard).contains("0.4–0.5 m (1′ 3½″–1′ 7½″)"))
    }

    @Test func theRenderedTextHoldsTheProfilesEntries() throws {
        let playbook = try Playbook.load(from: Support.shipped)
        let profile = try #require(playbook.profiles.first)
        let text = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: profile)
            .text(constants: .standard, catalog: .standard)
        #expect(text.contains("Made-up style"))
        #expect(text.contains("- Float the sofa so the group faces the window."))
        #expect(text.contains("- A rug that stops short of the seats."))
        #expect(text.contains("The table within reach:"))
    }

    @Test func thePersonalProfileComesLast() throws {
        let playbook = try Playbook.load(
            from: Support.shipped, personalProfile: Support.extra.appendingPathComponent("personal.md"))
        let profile = try #require(playbook.profiles.first)
        let selection = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: profile)
        #expect(selection.personal?.id == "owner")
        let text = selection.text(constants: .standard, catalog: .standard)
        let personal = try #require(text.range(of: "Keep the reading chair by the window."))
        for earlier in ["Float the sofa", "The table within reach", "Light where people sit"] {
            let range = try #require(text.range(of: earlier), "\(earlier)")
            #expect(range.lowerBound < personal.lowerBound, "\(earlier)")
        }
        // The owner's taste counts against the budget from the start, and is taken before any other entry.
        let personalOnly = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: nil)
        let alone = PlaybookSelection.estimatedTokens(
            PlaybookSelection(
                entries: [], profile: profile, personal: playbook.personal, estimatedTokens: 0, trimmed: 0
            )
            .text(constants: .standard, catalog: .standard))
        let fitting = PlaybookSelection.select(
            from: playbook, roomType: .livingRoom, profile: profile, budgetTokens: alone)
        #expect(fitting.entries.isEmpty)
        #expect(fitting.personal == playbook.personal)
        #expect(fitting.personalEntriesLeftOut == 0)
        #expect(personalOnly.personal == playbook.personal)
        // Too tight even for its heading and summary, it is left out whole and the selection says so.
        let tight = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: profile, budgetTokens: 1)
        #expect(tight.entries.isEmpty)
        #expect(tight.personal == nil)
        #expect(tight.omittedPersonal?.id == "owner")
        #expect(!tight.text(constants: .standard, catalog: .standard).contains("Keep the reading chair by the window."))
    }

    @Test func aLongPersonalProfileLosesEntriesFromTheEnd() throws {
        var playbook = try Playbook.load(
            from: Support.shipped, personalProfile: Support.extra.appendingPathComponent("personal.md"))
        var personal = try #require(playbook.personal)
        personal.arrangement = (1...40).map {
            GuidanceEntry(
                text: "Arrangement entry \(String(repeating: "x", count: $0)) of a long profile.", sourceID: nil)
        }
        personal.avoid = [GuidanceEntry(text: "An avoid entry.", sourceID: nil)]
        playbook.personal = personal
        let selection = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: nil, budgetTokens: 200)
        let kept = try #require(selection.personal)
        #expect(selection.estimatedTokens <= 200)
        #expect(kept.avoid.isEmpty)
        #expect(kept.arrangement == Array(personal.arrangement.prefix(kept.arrangement.count)))
        #expect(selection.personalEntriesLeftOut == 41 - kept.arrangement.count)
        #expect(selection.personalEntriesLeftOut > 1)
    }

    @Test func selectionIsStable() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        let profile = playbook.profiles.first
        let first = PlaybookSelection.select(from: playbook, roomType: .bedroom, profile: profile)
        let reloaded = try Playbook.load(from: Support.repositoryPlaybook)
        let second = PlaybookSelection.select(from: reloaded, roomType: .bedroom, profile: profile)
        #expect(first == second)
        let firstText = first.text(constants: .standard, catalog: .standard)
        #expect(firstText == second.text(constants: .standard, catalog: .standard))
    }

    @Test func everyShippedSelectionFitsTheDefaultBudget() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        for roomType in RoomType.allCases {
            for profile in [nil] + playbook.profiles.map(Optional.some) {
                let selection = PlaybookSelection.select(from: playbook, roomType: roomType, profile: profile)
                #expect(selection.estimatedTokens <= PlaybookSelection.defaultBudgetTokens)
                #expect(!selection.entries.isEmpty)
            }
        }
    }

    @Test func windowCoveringsAreOmittedByDefaultAndIncludedWhenAsked() throws {
        let directory = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Support.copy(Support.shipped.appendingPathComponent("general.md"), to: directory, as: "general.md")
        try Support.copy(
            Support.extra.appendingPathComponent("with-coverings.md"), to: directory,
            as: "profiles/with-coverings.md")
        let personalText =
            try String(contentsOf: Support.extra.appendingPathComponent("personal.md"), encoding: .utf8)
            + "\n\n## Window coverings\n\n- Honeycomb shades in bedrooms. (unsourced)\n"
        // The personal profile lives outside the playbook folder, which would read it as a playbook file.
        let personalDirectory = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: personalDirectory) }
        let personalURL = personalDirectory.appendingPathComponent("personal.md")
        try Data(personalText.utf8).write(to: personalURL)

        let playbook = try Playbook.load(from: directory, personalProfile: personalURL)
        let profile = try #require(playbook.profile(id: "made-up-with-coverings"))
        #expect(profile.coveringGuidance?.count == 2)

        // Compare with covering guidance removed: the default selection is byte-for-byte identical.
        var strippedProfile = profile
        strippedProfile.coveringGuidance = nil
        var strippedPersonal = try #require(playbook.personal)
        strippedPersonal.coveringGuidance = nil
        var strippedPlaybook = playbook
        strippedPlaybook.profiles = [strippedProfile]
        strippedPlaybook.personal = strippedPersonal

        let baseline = PlaybookSelection.select(from: strippedPlaybook, roomType: .livingRoom, profile: strippedProfile)
        let defaultSelection = PlaybookSelection.select(from: playbook, roomType: .livingRoom, profile: profile)
        #expect(defaultSelection.coveringGuidance.isEmpty)
        #expect(defaultSelection.personal?.coveringGuidance == nil)
        #expect(
            defaultSelection.text(constants: .standard, catalog: .standard)
                == baseline.text(constants: .standard, catalog: .standard))
        #expect(!defaultSelection.text(constants: .standard, catalog: .standard).contains("Window coverings:"))

        // When asked, both the design profile's and the personal profile's covering entries appear.
        let withCoveringGuidance = PlaybookSelection.select(
            from: playbook, roomType: .livingRoom, profile: profile, includeCoveringGuidance: true)
        #expect(withCoveringGuidance.coveringGuidance == profile.coveringGuidance)
        #expect(withCoveringGuidance.personal?.coveringGuidance == playbook.personal?.coveringGuidance)
        let rendered = withCoveringGuidance.text(constants: .standard, catalog: .standard)
        #expect(rendered.contains("Window coverings:"))
        #expect(rendered.contains("- Hang light-filtering linen curtains to the floor on slender wood rods."))
        #expect(rendered.contains("- Honeycomb shades in bedrooms."))

        // Under a tighter budget, personal covering entries drop from the end before arrangement entries.
        var longPersonal = try #require(playbook.personal)
        longPersonal.coveringGuidance = (1...20).map {
            GuidanceEntry(text: "Covering preference \(String(repeating: "x", count: $0)).", sourceID: nil)
        }
        var longPlaybook = playbook
        longPlaybook.personal = longPersonal
        let trimmed = PlaybookSelection.select(
            from: longPlaybook, roomType: .livingRoom, profile: nil, budgetTokens: 150,
            includeCoveringGuidance: true)
        #expect(trimmed.estimatedTokens <= 150)
        #expect(trimmed.personal?.arrangement == longPersonal.arrangement)
        #expect((trimmed.personal?.coveringGuidance?.count ?? 0) < 20)
        #expect(trimmed.personalEntriesLeftOut > 0)
    }
}
