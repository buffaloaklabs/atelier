import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier taste` over made-up ratings, in a temporary data directory (decisions 1248 and 1249).
struct TasteCommandTests {
    private static let start = Date(timeIntervalSince1970: 1_790_000_000)
    private static let caseID = "living-rect--made-up"
    private static let repo = fixturesRoot.deletingLastPathComponent()

    /// Runs `atelier taste <arguments>` with `data` as the data directory, and returns its exit status and what it
    /// printed.
    private func run(
        _ arguments: [String], data: URL
    ) throws -> (status: Int32, output: String, errors: String) {
        let environment = CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_PLAYBOOK_DIR": Self.repo.appending(path: "Playbook").path,
            ], knownModels: [],
            resolveModel: { _ in throw ArgumentParser.ValidationError("no models in these tests") })
        var output = ""
        var errors = ""
        let parsed = try TasteCommand.parseAsRoot(arguments)
        let status: Int32 = CommandEnvironment.$current.withValue(environment) {
            do {
                switch parsed {
                case let command as TasteCommand.ImportEvalRatings: try command.run(output: &output, errors: &errors)
                case let command as TasteCommand.Agreement: try command.run(output: &output, errors: &errors)
                case let command as TasteCommand.Proposals: try command.run(output: &output, errors: &errors)
                default: Issue.record("unexpected command \(parsed)")
                }
                return 0
            } catch {
                return AtelierCommand.exitStatus(for: error)
            }
        }
        return (status, output, errors)
    }

    private func log(in data: URL) -> TasteLog { TasteLog(directory: data.appending(path: "taste")) }

    /// Every file under `data` with its bytes, and every folder.
    private func contents(of data: URL) throws -> [String: Data] {
        var contents: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: data.path) {
            contents[path] = (try? Data(contentsOf: data.appending(path: path))) ?? Data()
        }
        return contents
    }

    // MARK: - A made-up run

    /// A run of one case in `living-rect`, whose outcomes are its fixture layouts `variants`, each under a profile of
    /// that name.
    private func makeRun(in data: URL, variants: [String]) throws -> EvalRunStore {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try fixtures.room("living-rect")
        let evalCase = EvalCase(
            id: Self.caseID, room: "living-rect",
            brief: DesignBrief(
                text: "Made up.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
            minimumSoftScore: 0)
        let store = try EvalRunStore.newRun(in: data, name: "made-up", date: Self.start)
        try store.writeRunInfo(
            RunInfo(
                name: "made-up", startedAt: Self.start, models: ["scripted:one"], cases: [evalCase],
                attachPlanImage: false, status: .completed))
        for variant in variants {
            let layout = try fixtures.layout(room: "living-rect", variant: variant)
            var outcome = CaseOutcome(
                evalCase: evalCase,
                generated: GeneratedLayout(
                    layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout),
                    record: GenerationRecord(
                        model: "scripted:one", path: "direct", startedAt: Self.start, latencySeconds: 1)))
            outcome.profileID = variant
            try store.write(layout: layout, svg: nil, for: outcome)
            try store.append(outcome)
        }
        return store
    }

    private func rating(_ variant: String, _ stars: Int, hour: Double = 0, notes: String = "") -> Rating {
        Rating(
            caseID: Self.caseID, model: "scripted:one", path: "direct", profileID: variant, stars: stars,
            notes: notes, ratedAt: Self.start.addingTimeInterval(hour * 3600))
    }

    private func write(_ ratings: [Rating], to store: EvalRunStore) throws {
        try ContractCoding.encoder.encode(ratings).write(to: store.ratingsURL)
    }

    // MARK: - import-eval-ratings

    @Test func importRecomputesReadingsAndSkipsRepeats() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try makeRun(in: data, variants: ["good", "no-lamps", "style-none"])
        try write(
            [
                rating("good", 4, hour: 1, notes: "Made-up\nnote"), rating("no-lamps", 2), rating("style-none", 0),
            ], to: store)
        let result = try run(["import-eval-ratings", store.root.path], data: data)
        #expect(result.status == 0, "\(result.errors)")
        let name = store.root.lastPathComponent
        #expect(result.output.hasPrefix("Imported 2 ratings from \(name).\n"), "\(result.output)")
        #expect(
            result.output.contains("Skipped: 0 imported already, 1 without stars, 0 whose room or layout is missing"))

        let events = try log(in: data).events().events
        #expect(events.map(\.variant) == ["no-lamps", "good"].map { "\(Self.caseID)|scripted:one|direct|\($0)" })
        let event = try #require(events.last)
        #expect(event.house == TasteHouseKey.evalRuns && event.room == "living-rect")
        #expect(event.date == Self.start.addingTimeInterval(3600))
        guard case .rated(let rated) = event.kind else {
            Issue.record("not a rating")
            return
        }
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(fixtures.room("living-rect"))
        let layout = try fixtures.layout(room: "living-rect", variant: "good")
        #expect(rated.stars == 4 && rated.note == "Made-up note" && rated.evalRun == name)
        #expect(rated.snapshot.readings == TendencyReadings.measure(layout, in: room))

        let again = try run(["import-eval-ratings", store.root.path + "/"], data: data)
        #expect(again.status == 0)
        #expect(again.output.contains("Imported 0 ratings"), "\(again.output)")
        #expect(again.output.contains("Skipped: 2 imported already, 1 without stars, 0 whose"), "\(again.output)")
        #expect(try log(in: data).events().events == events)

        // Rated anew in the report since: one more event, and the later rating wins.
        try write([rating("good", 1, hour: 2), rating("no-lamps", 2)], to: store)
        #expect(try run(["import-eval-ratings", store.root.path], data: data).output.contains("Imported 1 rating "))
        #expect(TasteEvidence.samples(from: try log(in: data).events().events).allSatisfy { $0.verdict == .disliked })
    }

    /// A rating of an outcome the run lacks, and one whose layout file is gone, are counted and not imported.
    @Test func aMissingLayoutIsCounted() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try makeRun(in: data, variants: ["good", "no-lamps"])
        let gone = try #require(store.outcomes().last)
        try FileManager.default.removeItem(at: store.layoutURL(for: gone))
        try write([rating("good", 4), rating("no-lamps", 2), rating("no-such-profile", 5)], to: store)
        let result = try run(["import-eval-ratings", store.root.path], data: data)
        #expect(result.status == 0)
        #expect(result.output.contains("Imported 1 rating from"), "\(result.output)")
        #expect(result.output.contains("2 whose room or layout is missing"), "\(result.output)")
    }

    @Test func importExitsTwoAndWritesNothingOnALoadError() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        #expect(try run(["import-eval-ratings", data.path], data: data).status == 2)
        let store = try makeRun(in: data, variants: ["good", "no-lamps"])
        try write([rating("good", 4), rating("no-lamps", 7)], to: store)
        let wrongStars = try run(["import-eval-ratings", store.root.path], data: data)
        #expect(wrongStars.status == 2 && wrongStars.errors.contains("7 stars"), "\(wrongStars.errors)")
        try Data("not JSON".utf8).write(to: store.ratingsURL)
        #expect(try run(["import-eval-ratings", store.root.path], data: data).status == 2)
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: "taste").path))
    }

    // MARK: - agreement

    @Test func agreementNeedsThreeRatings() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try makeRun(in: data, variants: ["good", "no-lamps", "style-none"])
        try write([rating("good", 4), rating("no-lamps", 2)], to: store)
        _ = try run(["import-eval-ratings", store.root.path], data: data)
        let two = try run(["agreement"], data: data)
        #expect(two.status == 1)
        #expect(two.output.contains("2 rated layouts; a correlation needs 3."), "\(two.output)")
        try write([rating("good", 4), rating("no-lamps", 2), rating("style-none", 3)], to: store)
        _ = try run(["import-eval-ratings", store.root.path], data: data)
        let three = try run(["agreement"], data: data)
        #expect(three.status == 0, "\(three.errors)")
        #expect(three.output.contains("3 layouts, 3 rescored by this build."), "\(three.output)")
        #expect(three.output.contains("lowest first:\n  ρ "), "\(three.output)")
    }

    /// An imported rating is rescored from its run alone, and only while the layout there is the one rated.
    @Test func anImportedRatingIsRescoredFromItsRun() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let variants = ["good", "no-lamps", "style-none"]
        let store = try makeRun(in: data, variants: variants)
        try write(zip(variants, [4, 2, 3]).map { rating($0, $1) }, to: store)
        _ = try run(["import-eval-ratings", store.root.path], data: data)
        let imported = try log(in: data).events().events

        // One layout is written over, so its digest is another's.
        let changed = try #require(store.outcomes().last)
        try FileManager.default.removeItem(at: store.layoutURL(for: changed))
        try FileManager.default.copyItem(
            at: store.layoutURL(for: store.outcomes()[0]), to: store.layoutURL(for: changed))
        #expect(try run(["agreement"], data: data).output.contains("3 layouts, 2 rescored"))

        // The same ratings under names that lead out of `evals/` and back in.
        let other = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: other) }
        try FileManager.default.copyItem(at: data.appending(path: "evals"), to: other.appending(path: "evals"))
        let folder = store.root.lastPathComponent
        for (event, name) in zip(imported, ["../evals/\(folder)", "./\(folder)", "\(folder)/"]) {
            guard case .rated(var rated) = event.kind else { continue }
            rated.evalRun = name
            var event = event
            event.kind = .rated(rated)
            try log(in: other).append(event)
        }
        let escaped = try run(["agreement"], data: other)
        #expect(escaped.status == 0 && escaped.output.contains("3 layouts, 0 rescored"), "\(escaped.output)")
    }

    /// A studio rating's layout is found by its digest, since its event names no variant, in the house it was rated in.
    @Test func aStudioRatingIsRescoredFromTheHouse() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try fixtures.room("living-rect")
        let variants = ["good", "no-lamps", "style-none"]
        func makeHouse(_ folder: URL, name: String) throws -> String {
            let house = try House.openOrCreate(at: folder, name: name)
            let slug = try house.addRoom(room, name: "Made-up room").slug
            let store = try house.store(forRoom: slug)
            for variant in variants.dropLast() {
                try store.addVariant(
                    named: "made-up-\(variant)", layout: try fixtures.layout(room: "living-rect", variant: variant))
            }
            return slug
        }
        let slug = try makeHouse(data.appending(path: "house"), name: "Made-up house")
        let other = data.appending(path: "other-house")
        _ = try makeHouse(other, name: "Another made-up house")
        let rated = try House.open(at: data.appending(path: "house")).store(forRoom: slug)
        for (index, variant) in variants.enumerated() {
            // As the house holds it, which names it; the last is not in the house.
            let layout =
                variant == variants.last
                ? try fixtures.layout(room: "living-rect", variant: variant)
                : try rated.layout(variant: "made-up-\(variant)")
            var snapshot = try TasteSnapshot.make(room: room, layout: layout)
            // As if an earlier build had scored them in the stars' order.
            snapshot.plainScore = Double(index)
            try log(in: data).append(
                TasteEvent(
                    date: Self.start, house: TasteHouseKey.of(houseName: "Made-up house"), room: slug,
                    roomType: .livingRoom,
                    kind: .rated(TasteEvent.Rating(stars: index + 1, note: "", snapshot: snapshot))))
        }
        let before = try contents(of: data)
        let found = try run(["agreement"], data: data)
        #expect(found.status == 0 && found.errors.isEmpty, "\(found.errors)")
        #expect(found.output.contains("3 layouts, 2 rescored"), "\(found.output)")
        let named = try run(["agreement", "--house", data.appending(path: "house").path], data: data)
        #expect(named.output == found.output)

        // Another house's layouts are not this one's, though they are the same; and no house is no failure.
        let elsewhere = try run(["agreement", "--house", other.path], data: data)
        #expect(elsewhere.status == 0 && elsewhere.output.contains("ρ 1.00 (95% 1.00 to 1.00), 3 layouts, 0 rescored"))
        let nowhere = try run(["agreement", "--house", data.appending(path: "no-house").path], data: data)
        #expect(nowhere.status == 0 && nowhere.output == elsewhere.output)
        #expect(nowhere.errors.contains("could not be read as a house") && !nowhere.errors.contains("--house"))
        #expect(try contents(of: data) == before)

        // The ratings' house was not the one read: one line says how to name it, and with the house moved away from
        // the default folder too.
        #expect(elsewhere.errors.contains(other.path) && elsewhere.errors.contains("--house"), "\(elsewhere.errors)")
        #expect(elsewhere.errors.split(separator: "\n").count == 1)
        let moved = data.appending(path: "moved-house")
        try FileManager.default.moveItem(at: data.appending(path: "house"), to: moved)
        let missing = try run(["agreement", "--json"], data: data)
        #expect(missing.errors.contains("--house") && missing.errors.split(separator: "\n").count == 1)
        #expect(!missing.output.contains("--house"))
        #expect(try run(["agreement", "--house", moved.path], data: data).errors.isEmpty)
    }

    /// An eval run's ratings need no house, so nothing asks for one.
    @Test func importedRatingsAskForNoHouseAndPrintAsJSON() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try makeRun(in: data, variants: ["good", "no-lamps", "style-none"])
        try write([rating("good", 4), rating("no-lamps", 2), rating("style-none", 3)], to: store)
        _ = try run(["import-eval-ratings", store.root.path], data: data)
        let result = try run(["agreement", "--json"], data: data)
        #expect(result.status == 0 && result.errors.isEmpty, "\(result.errors)")

        let measured = TasteAgreement.measure(events: try log(in: data).events().events) { _ in nil }
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
        let agreement = try #require(object["agreement"] as? [String: Any])
        #expect(agreement["count"] as? Int == 3 && agreement["recomputed"] as? Int == 3)
        #expect(agreement["rho"] as? Double == (try #require(measured.rho)))
        let interval = try #require(agreement["interval"] as? [String: Any])
        #expect(interval["lower"] as? Double == measured.interval?.lower)
        #expect(interval["upper"] as? Double == measured.interval?.upper)
        let rules = try #require(agreement["rules"] as? [[String: Any]])
        #expect(!rules.isEmpty && rules.compactMap { $0["ruleID"] as? String } == measured.rules.map(\.ruleID))
        #expect(rules.compactMap { $0["rho"] as? Double } == measured.rules.map(\.rho))
        #expect(rules.compactMap { $0["count"] as? Int } == measured.rules.map(\.count))
    }

    @Test func agreementPrintsJSON() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let result = try run(["agreement", "--json"], data: data)
        #expect(result.status == 1)
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
        #expect(object["skippedLines"] as? Int == 0)
        #expect((object["agreement"] as? [String: Any])?["count"] as? Int == 0)
    }

    // MARK: - proposals

    /// Appends made-up ratings, 10 liked and 6 disliked, whose liked layouts float their seats.
    private func rateFloated(in data: URL) throws {
        let liked = [0.6, 0.65, 0.7, 0.7, 0.75, 0.75, 0.8, 0.8, 0.85, 0.9].map { ($0, 5) }
        let disliked = [0, 0.05, 0.1, 0.1, 0.2, 0.7].map { ($0, 1) }
        for (index, (floated, stars)) in (liked + disliked).enumerated() {
            let snapshot = TasteSnapshot(
                digest: "made-up-\(index)", profileID: nil, readings: TendencyReadings([.floated: floated, .rugs: 1]),
                plainScore: 0.5, ruleScores: [:])
            try log(in: data).append(
                TasteEvent(
                    date: Self.start, house: "made-up", room: "made-up", roomType: .bedroom,
                    kind: .rated(TasteEvent.Rating(stars: stars, note: "", snapshot: snapshot))))
        }
    }

    @Test func proposalsPrintTheFitAndWriteNothing() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        try rateFloated(in: data)
        let choices = data.appending(path: "taste/choices.jsonl")
        try (Data(contentsOf: choices) + Data("not an event\n".utf8)).write(to: choices)
        let before = try contents(of: data)
        let result = try run(["proposals"], data: data)
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.hasPrefix("16 rated, 0 kept, 0 discarded.\n1 line of the taste log could not be read"))
        #expect(result.output.contains("Seats floated off the walls (floated): 69% to 81%\n"), "\(result.output)")
        #expect(result.output.contains("10 liked, 6 disliked. Supported: "), "\(result.output)")
        #expect(result.output.contains("Only from bedrooms."), "\(result.output)")
        #expect(result.output.contains("  Rugs (rugs): Your liked layouts show no preference."), "\(result.output)")
        // The other measures are in their own order.
        let places = TendencyMeasure.allCases.filter { $0 != .floated }.compactMap {
            result.output.range(of: "(\($0.rawValue)): ")?.lowerBound
        }
        #expect(places.count == TendencyMeasure.allCases.count - 1 && places == places.sorted())

        let json = try run(["proposals", "--json"], data: data)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.output.utf8)) as? [String: Any])
        #expect((object["proposals"] as? [Any])?.count == 1 && object["skippedLines"] as? Int == 1)
        #expect(try contents(of: data) == before)
    }

    /// The fit is told of the hand-written target, before the merge, and of the declined proposals.
    @Test func proposalsReadTheProfileAndWhatWasDeclined() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        try rateFloated(in: data)
        try FileManager.default.copyItem(
            at: Self.repo.appending(path: "Tests/Support/Playbook/taste/personal-floated.md"),
            to: data.appending(path: "profile.md"))
        let written = try run(["proposals"], data: data)
        #expect(written.output.contains("Your profile says 50% to any. It stays."), "\(written.output)")

        let events = try log(in: data).events().events
        let proposal = try #require(
            TasteFit.fit(
                samples: TasteEvidence.samples(from: events), handEdits: [], handWritten: nil, learned: nil
            ).proposals.first)
        try log(in: data).writeLearned(LearnedTargets().declining(proposal, at: Self.start))
        try FileManager.default.removeItem(at: data.appending(path: "profile.md"))
        let declined = try run(["proposals"], data: data)
        #expect(declined.output.contains("Proposed: nothing yet."), "\(declined.output)")
        #expect(declined.output.contains("(floated): You declined it. It may return at 21 "), "\(declined.output)")

        // A target accepted earlier reaches the personal profile, and is not taken for one written by hand.
        var earlier = proposal
        earlier.proposed = Tendency(measure: .floated, minimum: 0.2, maximum: 0.3)
        try log(in: data).writeLearned(LearnedTargets().accepting(earlier, at: Self.start))
        let accepted = try run(["proposals"], data: data)
        #expect(accepted.output.contains("The target you accepted: 20% to 30%."), "\(accepted.output)")

        // Once the target is the one the fit gives, the measure is listed neither as proposed nor as not proposed.
        try log(in: data).writeLearned(LearnedTargets().accepting(proposal, at: Self.start))
        let same = try run(["proposals"], data: data)
        #expect(same.output.contains("Proposed: nothing yet.") && same.output.contains("(rugs): "), "\(same.output)")
        #expect(!same.output.contains("(floated)"), "\(same.output)")
        #expect(try run(["proposals", "--json"], data: data).output.contains("\"floated\""))
    }

    @Test func readingExitsTwoOnALoadErrorAndCreatesNothing() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        #expect(try run(["proposals"], data: data).status == 0)
        #expect(try run(["agreement"], data: data).status == 1)
        #expect(try contents(of: data).isEmpty)
        // A folder in the log's place.
        try FileManager.default.createDirectory(
            at: data.appending(path: "taste/choices.jsonl"), withIntermediateDirectories: true)
        for command in ["agreement", "proposals"] {
            let result = try run([command], data: data)
            #expect(result.status == 2 && result.errors.contains("could not be read"), "\(result.errors)")
        }
    }

    // MARK: - The guard

    /// The names in `text` with which a test file other than this one would run the command past its helper: the
    /// import's, and `taste` as the first argument of the root command.
    private static func otherRuns(in text: String) throws -> [String] {
        let importing = "import-eval" + "-ratings"
        let asArgument = try Regex(#"AtelierCommand\s*\.\s*\w+\(\s*\[\s*"taste""#)
        return (text.contains(importing) ? [importing] : [])
            + (text.firstMatch(of: asArgument) == nil ? [] : ["taste, through the root command"])
    }

    @Test func theGuardCatchesTheRootCommand() throws {
        let root = "Atelier" + "Command"
        #expect(try Self.otherRuns(in: "try \(root).parseAsRoot([\"taste\", \"agreement\"])").count == 1)
        #expect(try Self.otherRuns(in: "await \(root).start(\n    [\n        \"taste\", \"proposals\",").count == 1)
        #expect(try Self.otherRuns(in: "let arguments = [\"import-eval" + "-ratings\", run.path]").count == 1)
        #expect(try Self.otherRuns(in: "try \(root).parseAsRoot([\"eval\", \"taste\"])").isEmpty)
    }

    /// Every test file that runs the command does it once, in a helper that names the data directory first, and no
    /// test builds a subcommand on its own or reaches the command through the root one.
    @Test func everyTasteCommandTestSetsADataDirectory() throws {
        let tests = Self.repo.appending(path: "Tests")
        let runs = "TasteCommand" + ".parse"
        let subcommands = ["ImportEvalRatings", "Agreement", "Proposals"].flatMap {
            ["TasteCommand" + ".\($0)(", "TasteCommand" + ".\($0).parse"]
        }
        var found: [String] = []
        var running = 0
        for path in try FileManager.default.subpathsOfDirectory(atPath: tests.path) where path.hasSuffix(".swift") {
            let text = try String(contentsOf: tests.appending(path: path), encoding: .utf8)
            for name in subcommands where text.contains(name) { found.append("\(path): \(name)") }
            if !path.hasSuffix("/TasteCommandTests.swift") {
                found += try Self.otherRuns(in: text).map { "\(path): \($0)" }
            }
            let parts = text.components(separatedBy: runs)
            guard parts.count > 1 else { continue }
            running += 1
            if parts.count > 2 { found.append("\(path): runs the command outside its helper") }
            if !parts[0].contains("\"ATELIER_DATA_DIR\"" + ": data.path") { found.append("\(path): no data directory") }
            if !parts[1].contains("CommandEnvironment.$current" + ".withValue(environment)") {
                found.append("\(path): does not bind the environment")
            }
        }
        #expect(running == 1 && found.isEmpty, "\(found)")
    }
}
