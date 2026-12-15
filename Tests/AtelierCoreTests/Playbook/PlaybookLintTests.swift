import AtelierCore
import Foundation
import Testing

struct PlaybookLintTests {
    typealias Support = PlaybookTestSupport

    private func lint(_ playbook: Playbook) -> [PlaybookLintFinding] {
        PlaybookLint.check(playbook, catalog: .standard, constants: .standard)
    }

    @Test(arguments: [
        "Keep 18 inches between the sofa and the table.",
        "A coffee table about two-thirds of the sofa's length.",
        "Leave about 45 cm behind the chair.",
        "A dozen lamps for a large room.",
        "Hang art one foot above the sofa.",
    ])
    func noEntryStatesANumber(text: String) throws {
        let playbook = PlaybookTestSupport.playbook(principle: text)
        let findings = PlaybookLint.check(playbook, catalog: .standard, constants: .standard)
        #expect(findings.count == 1)
        #expect(findings.first?.path == "general.md")
    }

    @Test func aFindingNamesTheFileTheEntryAndTheWords() throws {
        let findings = lint(Support.playbook(principle: "A coffee table about two-thirds of the sofa's length."))
        let finding = try #require(findings.first)
        #expect(finding.path == "general.md")
        #expect(finding.entry == "a-made-up-entry")
        #expect(finding.field == "principle")
        #expect(finding.kind == .numberWord)
        #expect(finding.words == "two-thirds of")
        #expect(finding.description.contains("general.md"))
        #expect(finding.description.contains("a-made-up-entry"))
        #expect(finding.description.contains("'two-thirds of'"))

        let digit = try #require(lint(Support.playbook(principle: "Keep 18 inches between them.")).first)
        #expect(digit.kind == .digit)
        #expect(digit.words == "18 inches")
    }

    @Test func theLineIsNamedWhenTheEntryCameFromAFile() throws {
        let error = #expect(throws: PlaybookError.self) {
            try Playbook.load(from: Support.supportRoot.appendingPathComponent("lint-failing"))
        }
        guard case .lint(let findings) = error else {
            Issue.record("expected lint, got \(String(describing: error))")
            return
        }
        #expect(findings.count == 1)
        #expect(findings.first?.path.hasSuffix("lint-failing/general.md") == true)
        #expect(findings.first?.line == 7)
        #expect(error?.description.contains("general.md:7") == true)
    }

    @Test func numberWordsWithUnitsAreCaught() {
        for text in [
            "Leave half a meter behind the chair.",
            "Three feet of floor in front of the dresser.",
            "Turn the chair a quarter of a turn.",
            "Allow twice as many feet behind it.",
            "Keep twenty percent of the floor clear.",
            "A third of the room stays open.",
            "Hang it about one foot up.",
            "Double the inches behind it.",
        ] {
            #expect(lint(Support.playbook(principle: text)).map(\.kind) == [.numberWord], "\(text)")
        }
        for text in [
            "A third chair goes by the window.",
            "One focus for the group.",
            "Seats close enough to talk, facing each other.",
            "A double bed against the wall.",
            "Leave the floor ahead of the door clear, the depth of a step.",
        ] {
            #expect(lint(Support.playbook(principle: text)).isEmpty, "\(text)")
        }
        // Four words apart is past the reach.
        #expect(lint(Support.playbook(principle: "Two chairs face each other across the table of oak.")).isEmpty)
    }

    @Test func thePlanLineAndProfileGuidanceAreCheckedToo() {
        let plan = lint(Support.playbook(principle: "A plain principle.", inPlan: "Leave 3 feet."))
        #expect(plan.map(\.field) == ["inPlan"])
        let profile = ProfileTestSupport.profile(
            arrangement: [GuidanceEntry(text: "Float the sofa 30 cm off the wall.", sourceID: nil)],
            avoid: [GuidanceEntry(text: "Lamps more than six feet apart.", sourceID: nil)])
        let playbook = Playbook(files: [], profiles: [profile], personal: nil, warnings: [])
        let findings = lint(playbook)
        #expect(findings.map(\.kind) == [.digit, .numberWord])
        #expect(findings.map(\.entry) == ["arrangement 1", "avoid 1"])
        #expect(findings.allSatisfy { $0.path == "profiles/test-style.md" })

        let personal = Playbook(files: [], profiles: [], personal: profile, warnings: [])
        #expect(lint(personal).count == 2)

        let coveringProfile = ProfileTestSupport.profile(
            coveringGuidance: [
                GuidanceEntry(text: "Mount rods 4 inches above the frame.", sourceID: nil),
                GuidanceEntry(text: "Hang drapery two feet past the casing.", sourceID: nil),
            ])
        let coveringFindings = lint(Playbook(files: [], profiles: [coveringProfile], personal: nil, warnings: []))
        #expect(coveringFindings.map(\.kind) == [.digit, .numberWord])
        #expect(coveringFindings.map(\.entry) == ["covering guidance 1", "covering guidance 2"])
        #expect(coveringFindings.allSatisfy { $0.field == "text" && $0.path == "profiles/test-style.md" })

        let personalCoverings = Playbook(files: [], profiles: [], personal: coveringProfile, warnings: [])
        #expect(lint(personalCoverings).count == 2)
    }

    @Test func aPlaceholderMustNameARealThreshold() {
        #expect(lint(Support.playbook(principle: "A table {threshold:coffeeTableGap/gap} from the sofa.")).isEmpty)
        #expect(
            lint(Support.playbook(principle: "Never under {threshold:coffeeTableGap/gap/acceptable}.")).isEmpty)
        for text in [
            "A table {threshold:coffeeTableGap/width} from the sofa.",
            "A table {threshold:sofaGap/gap} from the sofa.",
            "A table {threshold:coffeeTableGap/gap/ideal} from the sofa.",
            "A table {threshold:coffeeTableGap} from the sofa.",
            // `doorApproachClear`'s depth declares only an acceptable range.
            "A door kept {threshold:doorApproachClear/clearDepth} clear.",
        ] {
            let findings = lint(Support.playbook(principle: text))
            #expect(findings.map(\.kind) == [.unknownThreshold], "\(text)")
        }
        // Digits inside a placeholder are not the entry's own.
        let walkway = "Keep {threshold:primaryWalkway/walkwayBetweenEntries} open."
        #expect(lint(Support.playbook(principle: walkway)).isEmpty)
    }

    @Test func anUnknownRuleInRulesIsCaught() throws {
        let playbook = Support.playbook(entries: [
            Support.entry("Known rules", ruleIDs: ["coffeeTableGap", "rugSizing"]),
            Support.entry("An unknown rule", ruleIDs: ["coffeeTableGap", "sofaGap"]),
        ])
        let findings = lint(playbook)
        #expect(findings.count == 1)
        let finding = try #require(findings.first)
        #expect(finding.kind == .unknownRule)
        #expect(finding.entry == "an-unknown-rule")
        #expect(finding.words == "sofaGap")
    }

    @Test func theShippedPlaybookPassesItsLint() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        #expect(lint(playbook) == [])
        #expect(playbook.files.count == 5)
        #expect(playbook.profiles.count == 16)
    }

    @Test func everyShippedEntryCitesASourceAndNamesItsRules() throws {
        let playbook = try Playbook.load(from: Support.repositoryPlaybook)
        var withRules = 0
        for file in playbook.files {
            #expect(!file.entries.isEmpty, "\(file.path)")
            for entry in file.entries {
                if case .cited(let citation) = entry.source {
                    #expect(!citation.isEmpty, "\(file.path) \(entry.id)")
                }
                if !entry.ruleIDs.isEmpty { withRules += 1 }
            }
        }
        #expect(withRules >= 20)
        for profile in playbook.profiles {
            #expect(profile.arrangement.count >= 3, "\(profile.id)")
            #expect(profile.avoid.count >= 2, "\(profile.id)")
            #expect(profile.schemaVersion == 2, "\(profile.id)")
            let coveringGuidance = profile.coveringGuidance ?? []
            #expect((2...4).contains(coveringGuidance.count), "\(profile.id)")
            #expect(coveringGuidance.allSatisfy { $0.sourceID != nil }, "\(profile.id)")
        }
    }

    @Test func titlesAndSummariesAreLintedWithTheirFile() throws {
        let title = lint(Support.playbook(entries: [Support.entry("Keep 18 inches behind the sofa")]))
        #expect(title.map(\.field) == ["title"])
        #expect(title.first?.path == "general.md")
        #expect(title.first?.entry == "keep-18-inches-behind-the-sofa")

        var file = Support.playbook(principle: "A plain principle.")
        file.files[0].title = "Rooms over twelve feet wide"
        #expect(lint(file).map { [$0.entry, $0.field] } == [["file", "title"]])

        var profile = ProfileTestSupport.profile()
        profile.summary = "A style that likes to float it 30 cm off the wall."
        let profiles = lint(Playbook(files: [], profiles: [profile], personal: nil, warnings: []))
        #expect(profiles.map { [$0.entry, $0.field] } == [["profile", "summary"]])
        #expect(profiles.first?.path == "profiles/test-style.md")

        var titled = ProfileTestSupport.profile()
        titled.title = "Two feet from the wall"
        let personal = lint(
            Playbook(files: [], profiles: [], personal: titled, warnings: [], personalPath: "/data/profile.md"))
        #expect(personal.map { [$0.path, $0.field] } == [["/data/profile.md", "title"]])
    }

    @Test func moreWaysOfWritingANumberAreCaught() {
        for text in [
            "Leave two ft behind the chair.",
            "About ten cm of floor.",
            "Keep five mm between them.",
            "A rug three yards long.",
            "Set it twenty-five centimeters out.",
            "Leave thirty inches clear.",
            "A gap of ninety millimeters.",
            "A hundred meters away.",
            "Hang it a foot above the sofa.",
            "Keep it an inch from the wall.",
            "Leave a yard behind it.",
            "A third of the wall stays bare.",
            "Two thirds of the floor stays open.",
        ] {
            #expect(lint(Support.playbook(principle: text)).map(\.kind) == [.numberWord], "\(text)")
        }
        for text in [
            "Put the bed on one side of the room.",
            "Stand at the foot of the bed.",
            "A piece of wood or stone.",
            "One of the walls holds the shelves.",
        ] {
            #expect(lint(Support.playbook(principle: text)).isEmpty, "\(text)")
        }
    }
}
