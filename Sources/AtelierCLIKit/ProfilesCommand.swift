import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierStudio
import Foundation

/// `atelier profiles`: the design profiles the playbook loads, and how far a layout sits from each.
public struct ProfilesCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "profiles",
        abstract: "List the design profiles, or measure a layout's fit to them.",
        discussion: """
            Profiles come from the shipped playbook (ATELIER_PLAYBOOK_DIR, else the first Playbook/ directory found by \
            walking up from the current directory) with the owner's override, ATELIER_DATA_DIR/playbook, laid over it.
            """,
        subcommands: [List.self, Fit.self]
    )

    public init() {}

    /// The loaded playbook, or exit 2 with the error on `errors`.
    static func playbook(errors: inout some TextOutputStream) throws -> Playbook {
        do throws(PlaybookError) {
            return try PlaybookCommand.load(CommandEnvironment.current.variables)
        } catch {
            print(error.description, to: &errors)
            throw ExitCode(2)
        }
    }

    /// `at least 0.75`, `at most 1`, `0.45 to 0.7` or `exactly 1`.
    static func describe(_ target: Tendency) -> String {
        switch (target.minimum, target.maximum) {
        case (let minimum?, let maximum?):
            minimum == maximum ? "exactly \(number(minimum))" : "\(number(minimum)) to \(number(maximum))"
        case (let minimum?, nil): "at least \(number(minimum))"
        case (nil, let maximum?): "at most \(number(maximum))"
        case (nil, nil): "any"
        }
    }

    /// A reading's value: a share or density to two decimals, a count as a whole number when it is one.
    static func value(_ value: Double?, of measure: TendencyMeasure) -> String {
        guard let value else { return "n/a" }
        if measure.unit == .count, value == value.rounded() { return String(format: "%.0f", value) }
        return String(format: "%.2f", value)
    }

    /// A reading's value against its target: "just under 0.85" or "just over 0.75" for one outside it that rounds to the
    /// bound it misses, as the studio's `StyleFitText` says it in its own units (decisions 1486 and 1523).
    static func value(of reading: TendencyReading, against target: Tendency) -> String {
        let text = value(reading.value, of: reading.measure)
        guard reading.inside == false, let value = reading.value else { return text }
        func looksEqual(_ limit: Double) -> Bool {
            text == Self.value(limit, of: reading.measure) || number(value) == number(limit)
        }
        if let minimum = target.minimum, value < minimum, looksEqual(minimum) { return "just under \(text)" }
        if let maximum = target.maximum, value > maximum, looksEqual(maximum) { return "just over \(text)" }
        return text
    }

    static func number(_ value: Double) -> String {
        ReportFormatter.number(value)
    }

    /// `atelier profiles list`.
    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "list",
            abstract: "Print each loaded profile's ID, kind, title, targets and warnings.",
            discussion: "Exits 2 when the playbook cannot be loaded."
        )

        func run() throws {
            var output = StandardOutput()
            var errors = StandardError()
            try run(output: &output, errors: &errors)
        }

        func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
            let playbook = try ProfilesCommand.playbook(errors: &errors)
            for profile in playbook.profiles {
                print("\(profile.id)  \(profile.kind.rawValue)  \(profile.title)", to: &output)
                let targets = profile.tendencies.map {
                    "\($0.measure.rawValue) \(ProfilesCommand.describe($0))"
                }
                print("  targets: \(targets.isEmpty ? "none" : targets.joined(separator: ", "))", to: &output)
                var allows: [String] = []
                if profile.allowsRugsOffDirections { allows.append("rugs off the room's directions") }
                if profile.allowsAngledFurniture { allows.append("furniture on 15° steps and facing its focal point") }
                if !allows.isEmpty { print("  allows: \(allows.joined(separator: "; "))", to: &output) }
                for warning in profile.warnings {
                    print("  warning  \(warning)", to: &output)
                }
            }
        }
    }

    /// `atelier profiles fit`.
    struct Fit: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "fit",
            abstract: "Print a layout's tendency readings and, per profile, its targets and how far each is missed.",
            discussion: """
                With no profile, the readings alone. Exits 2 on an unknown profile, or when the room, the layout or \
                the playbook cannot be loaded.
                """
        )

        @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
        var room: String

        @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
        var layout: String

        @Option(
            name: .customLong("profile"),
            help: ArgumentHelp("A profile to measure against; repeatable.", valueName: "id"))
        var profileIDs: [String] = []

        @Option(name: .customLong("profiles"), help: ArgumentHelp("'all': every loaded profile.", valueName: "all"))
        var allProfiles: String?

        @Flag(help: "Print the fits as a JSON array.")
        var json = false

        /// Where fixture names are looked up; tests point it at the repo's fixtures.
        var fixturesRoot: URL?

        private enum CodingKeys: String, CodingKey {
            case room, layout, profileIDs, allProfiles, json
        }

        func validate() throws {
            if let allProfiles, allProfiles != "all" {
                throw ArgumentParser.ValidationError("--profiles takes 'all', not '\(allProfiles)'.")
            }
        }

        func run() throws {
            var output = StandardOutput()
            var errors = StandardError()
            try run(output: &output, errors: &errors)
        }

        func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
            let loader = InputLoader(fixturesRoot: fixturesRoot)
            let loadedRoom: Room
            let loadedLayout: Layout
            do {
                loadedRoom = try loader.room(room)
                loadedLayout = try loader.layout(layout, roomArgument: room, room: loadedRoom)
            } catch {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }
            let prepared: PreparedRoom
            do {
                prepared = try PreparedRoom(loadedRoom)
            } catch {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }

            var profiles: [DesignProfile?] = []
            if allProfiles != nil || !profileIDs.isEmpty {
                let playbook = try ProfilesCommand.playbook(errors: &errors)
                if allProfiles != nil { profiles = playbook.profiles }
                for id in profileIDs where !profiles.contains(where: { $0?.id == id }) {
                    guard let found = playbook.profile(id: id) else {
                        let known = playbook.profiles.map(\.id).joined(separator: ", ")
                        print("No profile with ID '\(id)'; the profiles are \(known).", to: &errors)
                        throw ExitCode(2)
                    }
                    profiles.append(found)
                }
            } else {
                profiles = [nil]
            }

            let readings = TendencyReadings.measure(loadedLayout, in: prepared)
            let fits = profiles.map { ProfileFit.fit(readings, profile: $0, constants: prepared.constants) }
            if json {
                let data: Data
                do {
                    data = try ContractCoding.encoder.encode(fits)
                } catch {
                    print("The fits could not be encoded as JSON: \(error)", to: &errors)
                    throw ExitCode(2)
                }
                print(String(decoding: data, as: UTF8.self), to: &output)
                return
            }
            for (index, (profile, fit)) in zip(profiles, fits).enumerated() {
                if index > 0 { print("", to: &output) }
                print(Self.table(fit, profile: profile), terminator: "", to: &output)
            }
        }

        /// A reading as the table names it: its name in words, as the studio shows it, then its ID, as `--json` and
        /// the profiles' targets write it (decision 292): "Seats with a table and lamp (seatsServed)".
        static func readingName(_ measure: TendencyMeasure) -> String {
            "\(measure.displayName) (\(measure.rawValue))"
        }

        /// One profile's fit, or the readings alone with no profile: a header, then a line per reading.
        static func table(_ fit: ProfileFit, profile: DesignProfile?) -> String {
            var lines: [String] = []
            if let profile {
                let share = fit.share.map { String(format: "%.2f", $0) } ?? "n/a"
                lines.append(
                    "\(profile.id) (\(profile.title)): \(fit.inside) of \(fit.targeted) targets met, share \(share), "
                        + "mean miss \(String(format: "%.2f", fit.miss))")
            } else {
                lines.append("Readings, no profile:")
            }
            let width = TendencyMeasure.allCases.map { Self.readingName($0).count }.max() ?? 0
            for reading in fit.readings {
                let name = Self.readingName(reading.measure).padding(
                    toLength: width, withPad: " ", startingAt: 0)
                let target = profile == nil ? nil : reading.target
                let value =
                    target.map { ProfilesCommand.value(of: reading, against: $0) }
                    ?? ProfilesCommand.value(reading.value, of: reading.measure)
                var line = "  \(name)  \(value)"
                if profile != nil {
                    if let target {
                        line += "  target \(ProfilesCommand.describe(target))"
                        switch reading.inside {
                        case true?: line += "  inside"
                        case false?: line += "  outside"
                        case nil: line += "  nothing to measure"
                        }
                        if let miss = reading.miss { line += "  \(StyleFitText.miss(miss))" }
                    } else {
                        line += "  no target"
                    }
                }
                lines.append(line)
            }
            return lines.joined(separator: "\n") + "\n"
        }
    }
}
