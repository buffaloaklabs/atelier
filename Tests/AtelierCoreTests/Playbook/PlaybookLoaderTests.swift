import AtelierCore
import Foundation
import Testing

struct PlaybookLoaderTests {
    typealias Support = PlaybookTestSupport

    @Test func loadsEntriesWithTheirSourcesAndRules() throws {
        let playbook = try Playbook.load(from: Support.shipped)
        #expect(playbook.files.map(\.path) == ["general.md", "living-room.md"])
        let general = try #require(playbook.files.first)
        #expect(general.title == "General")
        #expect(general.appliesTo == [])
        #expect(general.version == 1)
        #expect(general.entries.map(\.id) == ["keep-the-way-in-clear", "light-where-people-sit"])

        let first = try #require(general.entries.first)
        #expect(first.title == "Keep the way in clear")
        #expect(
            first.principle
                == "A person coming in should see the room and walk in without stepping around furniture.")
        #expect(
            first.inPlan
                == "Leave the floor ahead of each door open, at {threshold:doorClearDepth/clearDepth} where the room "
                + "allows.")
        #expect(first.source == .cited("Made-up Author, A Made-Up Book on Rooms (2001), ch. II"))
        #expect(first.ruleIDs == ["doorClearDepth", "doorwayUncrowded"])
        #expect(first.line == 11)

        let second = general.entries[1]
        #expect(second.source == .generalPractice)
        #expect(second.ruleIDs == [])

        let living = playbook.files[1]
        #expect(living.appliesTo == [.livingRoom])
        #expect(living.entries.map(\.ruleIDs) == [["coffeeTableGap"], ["conversationDistance"]])

        #expect(playbook.profiles.map(\.id) == ["made-up-style"])
        #expect(playbook.personal == nil)
        #expect(
            playbook.warnings == [
                .profile(
                    origin: .shipped, path: "profiles/made-up-style.md", id: "made-up-style",
                    warning: .unsourcedEntries(count: 1))
            ])
        #expect(playbook.warnings.first?.description.hasPrefix("shipped profiles/made-up-style.md") == true)
    }

    @Test func aSourceEncodesAsItsText() throws {
        let data = try ContractCoding.encoder.encode([
            PlaybookEntry.Source.generalPractice,
            .cited("Wharton and Codman, The Decoration of Houses (1897), ch. III"),
        ])
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"general practice, unverified\""))
        #expect(text.contains("\"Wharton and Codman, The Decoration of Houses (1897), ch. III\""))
        let decoded = try ContractCoding.decoder.decode([PlaybookEntry.Source].self, from: data)
        #expect(decoded == [.generalPractice, .cited("Wharton and Codman, The Decoration of Houses (1897), ch. III")])
    }

    @Test func anEntrysIDIsItsTitleInLowercaseWithDashes() {
        #expect(PlaybookEntry.id(forTitle: "Sight lines from the entry") == "sight-lines-from-the-entry")
        #expect(
            PlaybookEntry.id(forTitle: "A way past the group, not through it") == "a-way-past-the-group-not-through-it")
        #expect(PlaybookEntry.id(forTitle: "The TV at its distance") == "the-tv-at-its-distance")
        #expect(PlaybookEntry.id(forTitle: "The owner's sofa wall") == "the-owners-sofa-wall")
    }

    @Test func anOverrideFileReplacesTheShippedOne() throws {
        let playbook = try Playbook.load(from: Support.shipped, override: Support.override)
        let living = try #require(playbook.files.first { $0.path == "living-room.md" })
        #expect(living.title == "Living room, the owner's way")
        #expect(living.version == 2)
        #expect(living.entries.map(\.id) == ["the-owners-sofa-wall"])
        #expect(playbook.files.filter { $0.path == "living-room.md" }.count == 1)
    }

    @Test func anOverrideAddsAFile() throws {
        let playbook = try Playbook.load(from: Support.shipped, override: Support.override)
        #expect(playbook.files.map(\.path) == ["general.md", "living-room.md", "study-nook.md"])
        let nook = try #require(playbook.files.last)
        #expect(nook.appliesTo == [.homeOffice])
        #expect(nook.entries.map(\.ruleIDs) == [["deskChairAtDesk"]])
        // The shipped general file is still the shipped one.
        #expect(playbook.files[0].entries.map(\.id) == ["keep-the-way-in-clear", "light-where-people-sit"])
    }

    @Test func anOverrideProfileReplacesByID() throws {
        let playbook = try Playbook.load(from: Support.shipped, override: Support.override)
        #expect(playbook.profiles.map(\.id) == ["made-up-style", "a-living-designer"])
        let replaced = try #require(playbook.profiles.first)
        #expect(replaced.title == "Made-up style, the owner's version")
        #expect(replaced.version == 2)
    }

    @Test func anAbsentOverrideLoadsTheShippedPlaybook() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-\(UUID().uuidString)")
        let playbook = try Playbook.load(from: Support.shipped, override: missing, personalProfile: missing)
        #expect(playbook.files.map(\.path) == ["general.md", "living-room.md"])
        #expect(playbook.personal == nil)
    }

    @Test func aLivingDesignerShippedIsRefused() throws {
        let shipped = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: shipped) }
        try Support.copy(Support.shipped.appendingPathComponent("general.md"), to: shipped, as: "general.md")
        try Support.copy(
            Support.extra.appendingPathComponent("living-designer.md"), to: shipped,
            as: "profiles/a-living-designer.md")
        let error = #expect(throws: PlaybookError.self) { try Playbook.load(from: shipped) }
        guard case .livingDesignerShipped(let path) = error else {
            Issue.record("expected livingDesignerShipped, got \(String(describing: error))")
            return
        }
        #expect(path.hasSuffix("/profiles/a-living-designer.md"))
        #expect(error?.description.contains("a living designer") == true)
    }

    @Test func aLivingDesignerInTheOverrideLoads() throws {
        let playbook = try Playbook.load(from: Support.shipped, override: Support.override)
        let designer = try #require(playbook.profiles.first { $0.id == "a-living-designer" })
        #expect(designer.kind == .designer)
        #expect(designer.living == true)
    }

    @Test func thePersonalProfileLoadsOnlyWhenItExistsAndIsPersonal() throws {
        let missing = Support.extra.appendingPathComponent("no-such-profile.md")
        #expect(try Playbook.load(from: Support.shipped, personalProfile: missing).personal == nil)

        let personal = try Playbook.load(
            from: Support.shipped, personalProfile: Support.extra.appendingPathComponent("personal.md"))
        #expect(personal.personal?.id == "owner")
        #expect(personal.personal?.kind == .personal)
        #expect(!personal.profiles.contains { $0.id == "owner" })

        let notPersonal = Support.extra.appendingPathComponent("not-personal.md")
        let error = #expect(throws: PlaybookError.self) {
            try Playbook.load(from: Support.shipped, personalProfile: notPersonal)
        }
        #expect(error == .personalProfileKind(path: notPersonal.path))
    }

    @Test func twoProfilesWithOneIDInOneDirectoryAreRefused() throws {
        let shipped = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: shipped) }
        let profile = Support.shipped.appendingPathComponent("profiles/made-up-style.md")
        try Support.copy(profile, to: shipped, as: "profiles/a.md")
        try Support.copy(profile, to: shipped, as: "profiles/b.md")
        let error = #expect(throws: PlaybookError.self) { try Playbook.load(from: shipped) }
        guard case .duplicateProfileID(let path, let id) = error else {
            Issue.record("expected duplicateProfileID, got \(String(describing: error))")
            return
        }
        #expect(path.hasSuffix("/profiles/b.md"))
        #expect(id == "made-up-style")
    }

    @Test func aMalformedEntryNamesItsFileAndLine() throws {
        let text = """
            ---
            title: General
            appliesTo: []
            version: 1
            ---

            ### An entry without a plan

            Principle: Something to say.
            Source: general practice, unverified
            """
        let error = #expect(throws: PlaybookError.self) { try PlaybookFile.parse(text, path: "general.md") }
        #expect(
            error
                == .invalidEntry(
                    path: "general.md", line: 7,
                    message: "the entry 'An entry without a plan' has no 'In a plan:' line"))

        let stray = text.replacingOccurrences(of: "Principle: Something to say.", with: "Something else.")
        let strayError = #expect(throws: PlaybookError.self) { try PlaybookFile.parse(stray, path: "general.md") }
        guard case .invalidEntry(_, let line, _) = strayError else {
            Issue.record("expected invalidEntry, got \(String(describing: strayError))")
            return
        }
        #expect(line == 9)
    }

    @Test func aPlaybookFilesFrontMatterRefusesUnknownKeys() throws {
        let text = """
            ---
            title: General
            appliesTo: []
            version: 1
            audience: everyone
            ---
            """
        let error = #expect(throws: PlaybookError.self) { try PlaybookFile.parse(text, path: "general.md") }
        guard case .frontMatter(let path, _, let message) = error else {
            Issue.record("expected frontMatter, got \(String(describing: error))")
            return
        }
        #expect(path == "general.md")
        #expect(message.contains("/audience"))

        let badRoom = text.replacingOccurrences(
            of: "appliesTo: []\nversion: 1\naudience: everyone", with: "appliesTo: [kitchen]\nversion: 1")
        let roomError = #expect(throws: PlaybookError.self) { try PlaybookFile.parse(badRoom, path: "general.md") }
        guard case .frontMatter(_, _, let roomMessage) = roomError else {
            Issue.record("expected frontMatter, got \(String(describing: roomError))")
            return
        }
        #expect(roomMessage.contains("/appliesTo/0"))
    }

    @Test func everyShippedProfileValidatesAndListsItsWarnings() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        // The first four and the twelve candidates of decision 851, in file-name order.
        #expect(
            playbook.profiles.map(\.id) == [
                "art-deco", "classical-symmetry", "coastal", "eclectic-bohemian", "farmhouse", "industrial", "japandi",
                "mediterranean", "mid-century-modern", "minimalist", "modern", "retro", "rustic", "scandinavian",
                "traditional", "transitional",
            ])
        for profile in playbook.profiles {
            #expect(throws: Never.self) { _ = try profile.validated() }
            #expect(profile.kind != .designer)
            #expect(profile.allowsRugsOffDirections == (profile.id == "eclectic-bohemian"), "\(profile.id)")
            #expect(profile.allowsAngledFurniture == (profile.id == "eclectic-bohemian"), "\(profile.id)")
        }
        #expect(playbook.profile(id: "classical-symmetry")?.kind == .book)
        #expect(playbook.profiles.filter { $0.id != "classical-symmetry" }.allSatisfy { $0.kind == .style })
        #expect(
            playbook.warnings == [
                .profile(
                    origin: .shipped, path: "profiles/eclectic-bohemian.md", id: "eclectic-bohemian",
                    warning: .unsourcedEntries(count: 1))
            ])
    }

    @Test func shippedProfilesCarryTheirTargets() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        func targets(_ id: String) -> [TendencyMeasure: ClosedRange<Double>] {
            let profile = playbook.profiles.first { $0.id == id }
            return (profile?.tendencies ?? []).reduce(into: [:]) {
                $0[$1.measure] = ($1.minimum ?? -.infinity)...($1.maximum ?? .infinity)
            }
        }
        typealias Targets = [TendencyMeasure: ClosedRange<Double>]
        let classical: Targets = [
            .symmetry: 0.85 ... .infinity, .focalAxisOffset: -.infinity...0.15, .naturalFocalZones: 1 ... .infinity,
            .floated: -.infinity...0.34, .tallPiecesAgainstWalls: 1...1,
            .rugs: 1...1, .rugsOffDirections: 0...0, .angledPieces: 0...0, .seatsServed: 0.67 ... .infinity,
        ]
        let midCentury: Targets = [
            .storageWalls: -.infinity...1, .casesUnderWindows: 1 ... .infinity, .naturalFocalZones: 1 ... .infinity,
            .diningGap: 2.0 ... .infinity, .lowness: 0.7 ... .infinity,
        ]
        let japandi: Targets = [
            .openFloor: 0.78 ... .infinity, .lowness: 0.8 ... .infinity,
            .lampsPerTenSquareMeters: -.infinity...1.0, .plants: -.infinity...1, .tallPieces: 0...0,
            .rugs: -.infinity...1,
        ]
        let bohemian: Targets = [
            .openFloor: 0.45...0.75, .symmetry: -.infinity...0.6, .rugs: 2 ... .infinity,
            .rugsOffDirections: 1 ... .infinity, .plants: 3 ... .infinity, .angledPieces: 0.15 ... .infinity,
            .lowness: 0.5 ... .infinity,
        ]
        #expect(targets("classical-symmetry") == classical)
        #expect(targets("mid-century-modern") == midCentury)
        #expect(targets("japandi") == japandi)
        #expect(targets("eclectic-bohemian") == bohemian)
    }

    @Test func noShippedFileOrProfileIsNamedForAPerson() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        #expect(
            playbook.files.map(\.path) == [
                "bedroom.md", "dining-room.md", "general.md", "home-office.md", "living-room.md",
            ])
        for profile in playbook.profiles {
            for name in ["Wharton", "Codman", "Blakeney", "Nelson", "Wright", "Alexander", "Tanizaki", "Koren"] {
                #expect(!profile.title.contains(name), "\(profile.id)")
                #expect(!profile.id.contains(name.lowercased()), "\(profile.id)")
            }
        }
    }

    @Test func locateShippedFindsThePlaybook() throws {
        let directory = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(
            Playbook.locateShipped(environment: ["ATELIER_PLAYBOOK_DIR": directory.path], startingAt: directory)?.path
                == directory.path)
        // From inside `Sources/AtelierCore`, whose `Playbook/` holds code, not a playbook.
        let inside = Support.repositoryPlaybook.deletingLastPathComponent()
            .appendingPathComponent("Sources/AtelierCore")
        #expect(
            Playbook.locateShipped(environment: [:], startingAt: inside)?.standardizedFileURL
                == Support.repositoryPlaybook.standardizedFileURL)
        #expect(Playbook.locateShipped(environment: [:], startingAt: directory) == nil)
    }

    @Test func theStandardOverrideAndPersonalProfileLiveInTheDataDirectory() {
        let environment = ["ATELIER_DATA_DIR": "/tmp/atelier-data"]
        #expect(Playbook.standardOverride(environment: environment).path == "/tmp/atelier-data/playbook")
        #expect(Playbook.standardPersonalProfile(environment: environment).path == "/tmp/atelier-data/profile.md")
        #expect(
            Playbook.standardOverride(environment: [:]).path.hasSuffix("Library/Application Support/Atelier/playbook"))
    }

    @Test func aFrontMatterErrorNamesItsKeysLine() throws {
        let text = """
            ---
            title: General
            appliesTo: [kitchen]
            version: 1
            audience: everyone
            ---
            """
        let error = #expect(throws: PlaybookError.self) { try PlaybookFile.parse(text, path: "general.md") }
        guard case .frontMatter(_, let line, _) = error else {
            Issue.record("expected frontMatter, got \(String(describing: error))")
            return
        }
        // `/appliesTo/0` is the first issue, at the key's line.
        #expect(line == 3)

        let missing = "---\ntitle: General\nappliesTo: []\n---\n"
        let missingError = #expect(throws: PlaybookError.self) { try PlaybookFile.parse(missing, path: "general.md") }
        guard case .frontMatter(_, let missingLine, let message) = missingError else {
            Issue.record("expected frontMatter, got \(String(describing: missingError))")
            return
        }
        #expect(message.contains("version"))
        #expect(missingLine == 1)
    }

    @Test func aNestedFileGivesAWarningRatherThanBeingDropped() throws {
        let shipped = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: shipped) }
        let general = Support.shipped.appendingPathComponent("general.md")
        try Support.copy(general, to: shipped, as: "general.md")
        try Support.copy(general, to: shipped, as: "notes/extra.md")
        try Support.copy(
            Support.shipped.appendingPathComponent("profiles/made-up-style.md"), to: shipped,
            as: "profiles/drafts/made-up-style.md")
        let playbook = try Playbook.load(from: shipped)
        #expect(playbook.files.map(\.path) == ["general.md"])
        #expect(playbook.profiles.isEmpty)
        #expect(
            playbook.warnings == [
                .ignoredFile(origin: .shipped, path: "notes/extra.md"),
                .ignoredFile(origin: .shipped, path: "profiles/drafts/made-up-style.md"),
            ])
        #expect(playbook.warnings.first?.description.contains("not read") == true)
    }

    @Test func aShippedAndAnOverrideProfileAtOnePathAreToldApart() throws {
        let root = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let shipped = root.appendingPathComponent("shipped")
        let override = root.appendingPathComponent("override")
        try Support.copy(Support.shipped.appendingPathComponent("general.md"), to: shipped, as: "general.md")
        try Support.copy(
            Support.shipped.appendingPathComponent("profiles/made-up-style.md"), to: shipped, as: "profiles/style.md")
        // Another profile, with another ID, at the same relative path in the override.
        let other = try String(
            contentsOf: Support.shipped.appendingPathComponent("profiles/made-up-style.md"), encoding: .utf8
        )
        .replacingOccurrences(of: "id: made-up-style", with: "id: other-style")
        .replacingOccurrences(of: "Float the sofa so the group faces the window.", with: "Float it 30 cm out.")
        try FileManager.default.createDirectory(
            at: override.appendingPathComponent("profiles"), withIntermediateDirectories: true)
        try other.write(to: override.appendingPathComponent("profiles/style.md"), atomically: true, encoding: .utf8)

        #expect(
            try Playbook.load(from: shipped, override: root.appendingPathComponent("none")).warnings.map(\.description)
                == ["shipped profiles/style.md (made-up-style): 1 guidance entry cites no source"])
        let error = #expect(throws: PlaybookError.self) { try Playbook.load(from: shipped, override: override) }
        guard case .lint(let findings) = error else {
            Issue.record("expected lint, got \(String(describing: error))")
            return
        }
        #expect(findings.count == 1)
        #expect(findings.first?.path.hasSuffix("/override/profiles/style.md") == true, "\(findings)")
    }

    // MARK: - Learned targets

    /// Writes a made-up `learned.json` holding `tendencies` as accepted targets to a new temporary directory.
    private func writeLearned(
        _ tendencies: [Tendency], declined: [Tendency] = [], version: Int = 1
    ) throws -> URL {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        var learned = LearnedTargets()
        learned.schemaVersion = version
        learned.targets = tendencies.map {
            LearnedTargets.Target(tendency: $0, acceptedAt: date, liked: 6, disliked: 4, roomTypes: [.livingRoom])
        }
        learned.declined = declined.map {
            LearnedTargets.Declined(proposed: $0, sampleCount: 9, declinedAt: date)
        }
        let url = try Support.temporaryDirectory().appendingPathComponent("learned.json")
        try ContractCoding.encoder.encode(learned).write(to: url)
        return url
    }

    private static let lowness = Tendency(measure: .lowness, minimum: 0.6, maximum: nil)

    @Test func noLearnedFileLoadsByteForByteAsBefore() throws {
        let personal = Support.extra.appendingPathComponent("personal.md")
        let missing = Support.extra.appendingPathComponent("no-such-learned.json")
        let before = try Playbook.load(from: Support.shipped, personalProfile: personal)
        let playbook = try Playbook.load(from: Support.shipped, personalProfile: personal, learnedTargets: missing)
        #expect(
            try ContractCoding.encoder.encode(playbook.personal) == ContractCoding.encoder.encode(before.personal))
        #expect(playbook.learned == nil)
        #expect(playbook.handWrittenPersonal == before.personal)
        #expect(playbook.warnings == before.warnings)
        #expect(playbook.personalPath == personal.path)
    }

    @Test func aHandWrittenTargetWins() throws {
        let file = Support.supportRoot.appendingPathComponent("taste/personal-floated.md")
        // Out of the measures' order, which the merge restores.
        let learned = try writeLearned([
            Tendency(measure: .plants, minimum: 1, maximum: nil), Self.lowness,
            Tendency(measure: .floated, minimum: 0.7, maximum: 0.9),
        ])
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        let playbook = try Playbook.load(from: Support.shipped, personalProfile: file, learnedTargets: learned)
        let personal = try #require(playbook.personal)
        #expect(personal.id == "owner")
        #expect(personal.target(.floated) == Tendency(measure: .floated, minimum: 0.5, maximum: nil))
        #expect(personal.target(.lowness)?.minimum == 0.6)
        #expect(personal.tendencies.map(\.measure) == [.floated, .lowness, .plants])
        #expect(playbook.handWrittenPersonal?.tendencies.count == 1)
        #expect(playbook.learned?.targets.count == 3)
        #expect(playbook.personalPath == file.path)
    }

    @Test func learnedTargetsAloneMakeAPersonalProfile() throws {
        let learned = try writeLearned([Self.lowness])
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        let missing = Support.extra.appendingPathComponent("no-such-profile.md")
        let playbook = try Playbook.load(from: Support.shipped, personalProfile: missing, learnedTargets: learned)
        #expect(playbook.personal?.id == "learned-taste")
        #expect(playbook.personal?.kind == .personal)
        #expect(playbook.personal?.title == "Your learned taste")
        #expect(playbook.personal?.tendencies == [Self.lowness])
        #expect(playbook.handWrittenPersonal == nil)
        // What the lint or a warning says of the profile names the file its targets came from.
        #expect(playbook.personalPath == learned.path)
        #expect(PlaybookLint.check(playbook, catalog: .standard, constants: .standard) == [])
    }

    @Test func noTargetsAndNoFileMakeNoPersonalProfile() throws {
        let learned = try writeLearned([], declined: [Self.lowness])
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        let playbook = try Playbook.load(from: Support.shipped, learnedTargets: learned)
        #expect(playbook.personal == nil)
        #expect(playbook.personalPath == nil)
        #expect(playbook.learned?.declined.count == 1)
    }

    /// What is left of `learned.json` once the owner deletes everything: the date alone, and no profile from it.
    @Test func aFileHoldingOnlyADeletionDateMakesNoPersonalProfile() throws {
        var learned = LearnedTargets()
        learned.historyDeletedAt = Date(timeIntervalSince1970: 1_790_000_000)
        let url = try Support.temporaryDirectory().appendingPathComponent("learned.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try ContractCoding.encoder.encode(learned).write(to: url)
        let before = try Playbook.load(from: Support.shipped)
        let playbook = try Playbook.load(from: Support.shipped, learnedTargets: url)
        #expect(playbook.personal == nil)
        #expect(playbook.learned == learned)
        #expect(playbook.warnings == before.warnings)
    }

    /// A learned target that asks for what a rule marks down is left out, and the others are merged (decision 1242).
    @Test func aConflictingLearnedTargetIsSkipped() throws {
        let learned = try writeLearned([
            Tendency(measure: .ceilingLightShare, minimum: nil, maximum: 0), Self.lowness,
        ])
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        let playbook = try Playbook.load(from: Support.shipped, learnedTargets: learned)
        #expect(playbook.personal?.tendencies == [Self.lowness])
        #expect(playbook.learned?.targets.count == 2)
        let skipped = playbook.warnings.compactMap { warning -> (path: String, measure: TendencyMeasure)? in
            guard case .learnedTargetSkipped(let path, let measure, _) = warning else { return nil }
            return (path, measure)
        }
        #expect(skipped.count == 1)
        #expect(skipped.first?.path == learned.path)
        #expect(skipped.first?.measure == .ceilingLightShare)
    }

    /// A target accepted while a count could have a fractional bound is held to the same rule (decision 1671).
    @Test func anAcceptedFractionalCountThatConflictsIsSkipped() throws {
        let learned = try writeLearned([
            Tendency(measure: .rugsOffDirections, minimum: 0.6, maximum: 1), Self.lowness,
        ])
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        let playbook = try Playbook.load(from: Support.shipped, learnedTargets: learned)
        #expect(playbook.personal?.tendencies == [Self.lowness])
        #expect(
            playbook.warnings.contains {
                if case .learnedTargetSkipped(_, .rugsOffDirections, _) = $0 { true } else { false }
            })
    }

    /// With every target skipped there is no personal profile, as with no targets.
    @Test func aConflictingTargetAloneMakesNoPersonalProfile() throws {
        // The bound a fit over readings that are all 0 would give.
        let learned = try writeLearned([Tendency(measure: .ceilingLightShare, minimum: nil, maximum: 1e-9)])
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        let playbook = try Playbook.load(from: Support.shipped, learnedTargets: learned)
        #expect(playbook.personal == nil)
        #expect(playbook.personalPath == nil)
    }

    /// A conflicting target for a measure `profile.md` targets would not be merged anyway, so nothing is said of it.
    @Test func aConflictUnderAHandWrittenTargetIsNotWarnedOf() throws {
        let learned = try writeLearned([Tendency(measure: .ceilingLightShare, minimum: nil, maximum: 0)])
        let folder = learned.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = try String(
            contentsOf: Support.supportRoot.appendingPathComponent("taste/personal-floated.md"), encoding: .utf8
        ).replacingOccurrences(of: "measure: floated", with: "measure: ceilingLightShare")
        let file = folder.appendingPathComponent("profile.md")
        try text.write(to: file, atomically: true, encoding: .utf8)

        let before = try Playbook.load(from: Support.shipped, personalProfile: file)
        let playbook = try Playbook.load(from: Support.shipped, personalProfile: file, learnedTargets: learned)
        #expect(playbook.personal?.target(.ceilingLightShare)?.minimum == 0.5)
        #expect(playbook.personal == before.personal)
        #expect(playbook.learned?.targets.count == 1)
        #expect(playbook.warnings == before.warnings)
    }

    enum BadLearnedFile: CaseIterable {
        case notJSON, newerVersion, minimumAboveMaximum, repeatedMeasure
    }

    @Test(arguments: BadLearnedFile.allCases)
    func aBadLearnedFileIsIgnoredWithAWarning(_ bad: BadLearnedFile) throws {
        let learned =
            switch bad {
            case .notJSON: try writeLearned([])
            case .newerVersion: try writeLearned([Self.lowness], version: 2)
            case .minimumAboveMaximum: try writeLearned([Tendency(measure: .lowness, minimum: 0.9, maximum: 0.6)])
            case .repeatedMeasure: try writeLearned([Self.lowness, Self.lowness])
            }
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        if bad == .notJSON { try Data("not JSON".utf8).write(to: learned) }

        let personal = Support.extra.appendingPathComponent("personal.md")
        let before = try Playbook.load(from: Support.shipped, personalProfile: personal)
        let playbook = try Playbook.load(from: Support.shipped, personalProfile: personal, learnedTargets: learned)
        #expect(playbook.personal == before.personal)
        #expect(playbook.learned == nil)
        let ignored = playbook.warnings.compactMap { warning -> (path: String, reason: String)? in
            guard case .learnedTargetsIgnored(let path, let reason) = warning else { return nil }
            return (path, reason)
        }
        #expect(ignored.map(\.path) == [learned.path])
        #expect(ignored.first?.reason.isEmpty == false)
        if bad == .newerVersion { #expect(ignored.first?.reason.contains("newer") == true) }
        #expect(playbook.warnings.count == before.warnings.count + 1)
    }

    /// Decision 304's rule, that a design profile stands for a shared ID, is the studio's; the loader keeps both.
    @Test func aDesignProfileNamedLikeTheLearnedOneStillWins() throws {
        let learned = try writeLearned([Self.lowness])
        defer { try? FileManager.default.removeItem(at: learned.deletingLastPathComponent()) }
        let override = try Support.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: override) }
        let text = try String(
            contentsOf: Support.shipped.appendingPathComponent("profiles/made-up-style.md"), encoding: .utf8
        ).replacingOccurrences(of: "id: made-up-style", with: "id: learned-taste")
        try FileManager.default.createDirectory(
            at: override.appendingPathComponent("profiles"), withIntermediateDirectories: true)
        try text.write(
            to: override.appendingPathComponent("profiles/learned-taste.md"), atomically: true, encoding: .utf8)

        let playbook = try Playbook.load(from: Support.shipped, override: override, learnedTargets: learned)
        let named = try #require(playbook.profile(id: "learned-taste"))
        #expect(named.kind == .style)
        #expect(named.title != DesignProfile.learnedOnlyTitle)
        #expect(playbook.personal?.id == "learned-taste")
    }

    @Test func theStandardLearnedTargetsLiveInTheDataDirectory() {
        #expect(
            Playbook.standardLearnedTargets(environment: ["ATELIER_DATA_DIR": "/tmp/atelier-data"]).path
                == "/tmp/atelier-data/taste/learned.json")
    }
}
