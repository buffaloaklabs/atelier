import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Testing

@testable import AtelierCLIKit

struct ProfilesCommandTests {
    /// The repository's shipped `Playbook/`.
    private static let shipped = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")

    /// Every shipped profile's ID, in the playbook's order.
    private static var shippedIDs: [String] {
        get throws { try Playbook.load(from: shipped).profiles.map(\.id) }
    }

    /// Runs `atelier profiles <arguments>` with the shipped playbook and an empty data directory, so the owner's
    /// override is never read, and returns its exit status and what it printed.
    private func run(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        let environment = CommandEnvironment(
            variables: ["ATELIER_PLAYBOOK_DIR": Self.shipped.path, "ATELIER_DATA_DIR": try temporaryDirectory().path],
            knownModels: [], resolveModel: { _ in throw ArgumentParser.ValidationError("no models in these tests") })
        var output = ""
        var errors = ""
        let parsed = try ProfilesCommand.parseAsRoot(arguments)
        let status: Int32 = CommandEnvironment.$current.withValue(environment) {
            do {
                switch parsed {
                case let list as ProfilesCommand.List: try list.run(output: &output, errors: &errors)
                case var fit as ProfilesCommand.Fit:
                    fit.fixturesRoot = fixturesRoot
                    try fit.run(output: &output, errors: &errors)
                default: Issue.record("unexpected command \(parsed)")
                }
                return 0
            } catch let exit as ExitCode {
                return exit.rawValue
            } catch {
                Issue.record("unexpected error \(error)")
                return -1
            }
        }
        return (status, output, errors)
    }

    private func shippedProfile(_ id: String) throws -> DesignProfile {
        try #require(try Playbook.load(from: Self.shipped).profile(id: id))
    }

    @Test func listShowsEveryShippedProfile() throws {
        let result = try run(["list"])
        #expect(result.status == 0, "\(result.errors)")
        let headers = result.output.split(separator: "\n").filter { !$0.hasPrefix(" ") }
        let ids = try Self.shippedIDs
        #expect(headers.count == ids.count, "\(result.output)")
        for (header, id) in zip(headers, ids) {
            let profile = try shippedProfile(id)
            #expect(header.hasPrefix(id), "\(header)")
            #expect(header.contains(profile.kind.rawValue) && header.contains(profile.title), "\(header)")
            for tendency in profile.tendencies {
                #expect(result.output.contains(tendency.measure.rawValue), "\(tendency.measure)")
            }
            for warning in profile.warnings {
                #expect(result.output.contains("warning  \(warning)"), "\(warning)")
            }
        }
        #expect(result.output.contains("symmetry at least 0.85"), "\(result.output)")
    }

    @Test func fitPrintsEveryReadingAndTarget() throws {
        let result = try run(["fit", "living-rect", "good", "--profile", "japandi"])
        #expect(result.status == 0, "\(result.errors)")
        let profile = try shippedProfile("japandi")
        let room = try PreparedRoom(FixtureCatalog(root: fixturesRoot).room("living-rect"))
        let layout = try FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "good")
        let fit = ProfileFit.measure(layout, in: room, profile: profile)
        let lines = result.output.split(separator: "\n").map(String.init)
        #expect(
            lines.first?.hasPrefix("japandi (\(profile.title)): \(fit.inside) of \(fit.targeted) targets met")
                == true, "\(result.output)")
        for reading in fit.readings {
            let name = "\(reading.measure.displayName) (\(reading.measure.rawValue))"
            let line = try #require(lines.first { $0.hasPrefix("  \(name) ") }, "\(reading)")
            if let target = reading.target {
                #expect(line.contains(ProfilesCommand.describe(target)), "\(line)")
                #expect(line.contains(reading.inside == true ? "inside" : "outside") || reading.inside == nil)
                if let miss = reading.miss { #expect(line.contains(StyleFitText.miss(miss)), "\(line)") }
            } else {
                #expect(line.contains("no target"), "\(line)")
            }
        }

        let json = try run(["fit", "living-rect", "good", "--profile", "japandi", "--json"])
        let decoded = try ContractCoding.decoder.decode([ProfileFit].self, from: Data(json.output.utf8))
        #expect(decoded == [fit])
    }

    /// A reading that misses its target by less than the numbers show says which side it is on, as the app does
    /// (decisions 1486 and 1523).
    @Test func aMissThatRoundsAwayIsStillSaid() throws {
        func line(_ measure: TendencyMeasure, _ value: Double, minimum: Double?, maximum: Double?, miss: Double) throws
            -> String
        {
            let reading = TendencyReading(
                measure: measure, value: value, target: Tendency(measure: measure, minimum: minimum, maximum: maximum),
                inside: false, miss: miss)
            let table = ProfilesCommand.Fit.table(
                ProfileFit(
                    profileID: "japandi", readings: [reading], inside: 0, targeted: 1, share: 0, miss: miss),
                profile: try shippedProfile("japandi"))
            return try #require(table.split(separator: "\n").last.map(String.init))
        }
        let under = try line(.symmetry, 0.848, minimum: 0.85, maximum: nil, miss: 0.002)
        #expect(under.hasSuffix("  just under 0.85  target at least 0.85  outside  miss under 0.01"), "\(under)")
        let over = try line(.symmetry, 0.752, minimum: 0.45, maximum: 0.75, miss: 0.002)
        #expect(over.hasSuffix("  just over 0.75  target 0.45 to 0.75  outside  miss under 0.01"), "\(over)")
        let count = try line(.plants, 1.499, minimum: 1.5, maximum: nil, miss: 0.001)
        #expect(count.hasSuffix("  just under 1.50  target at least 1.5  outside  miss under 0.01"), "\(count)")
        // One the numbers tell apart is written as it was.
        let plain = try line(.symmetry, 0.84, minimum: 0.85, maximum: nil, miss: 0.01)
        #expect(plain.hasSuffix("  0.84  target at least 0.85  outside  miss 0.01"), "\(plain)")
    }

    @Test func fitWithNoProfilePrintsTheReadingsAlone() throws {
        let result = try run(["fit", "living-rect", "good"])
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.hasPrefix("Readings, no profile:"), "\(result.output)")
        // Each reading in words, as the studio names it, with its ID (decision 292).
        for measure in TendencyMeasure.allCases {
            #expect(result.output.contains("  \(measure.displayName) (\(measure.rawValue)) "), "\(measure)")
        }
        #expect(!result.output.contains("target"))
    }

    @Test func fitWithProfilesAllPrintsOneTablePerProfile() throws {
        let result = try run(["fit", "living-rect", "good", "--profiles", "all"])
        #expect(result.status == 0, "\(result.errors)")
        let headers = result.output.split(separator: "\n").filter { !$0.hasPrefix(" ") && !$0.isEmpty }
        #expect(headers.map { String($0.prefix { $0 != " " }) } == (try Self.shippedIDs), "\(result.output)")
        let json = try run(["fit", "living-rect", "good", "--profiles", "all", "--json"])
        let decoded = try ContractCoding.decoder.decode([ProfileFit].self, from: Data(json.output.utf8))
        #expect(decoded.map(\.profileID) == (try Self.shippedIDs))
    }

    @Test func fitWithAnUnknownProfileExitsTwo() throws {
        let result = try run(["fit", "living-rect", "good", "--profile", "no-such-profile"])
        #expect(result.status == 2)
        #expect(result.errors.contains("no-such-profile"))
        #expect(result.output.isEmpty)
        #expect(throws: (any Error).self) {
            try ProfilesCommand.parseAsRoot(["fit", "living-rect", "good", "--profiles", "some"])
        }
    }

    @Test func listSaysWhatAProfileAllows() throws {
        let result = try run(["list"])
        let lines = result.output.split(separator: "\n").map(String.init)
        let allows = lines.filter { $0.hasPrefix("  allows: ") }
        #expect(
            allows == ["  allows: rugs off the room's directions; furniture on 15° steps and facing its focal point"])
        // The line sits under the one profile that sets both flags.
        let header = try #require(lines.firstIndex { $0.hasPrefix("eclectic-bohemian ") })
        let next = lines[(header + 1)...].firstIndex { !$0.hasPrefix(" ") } ?? lines.endIndex
        #expect(lines[header..<next].contains(allows[0]))
    }
}
