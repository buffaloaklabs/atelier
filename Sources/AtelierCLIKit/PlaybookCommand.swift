import ArgumentParser
import AtelierCore
import Foundation

/// `atelier playbook`: check the design playbook, and show what of it goes into a prompt.
public struct PlaybookCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "playbook",
        abstract: "Check the design playbook, or show the selection a prompt carries.",
        discussion: """
            The shipped playbook is ATELIER_PLAYBOOK_DIR, else the first Playbook/ directory found by walking up from \
            the current directory. The owner's override is ATELIER_DATA_DIR/playbook, the personal profile \
            ATELIER_DATA_DIR/profile.md and the learned targets that fill what it leaves out \
            ATELIER_DATA_DIR/taste/learned.json, each read when it exists.
            """,
        subcommands: [Check.self, Select.self]
    )

    public init() {}

    /// The shipped playbook with the owner's override, personal profile and learned targets, as the environment names
    /// them.
    static func load(_ variables: [String: String]) throws(PlaybookError) -> Playbook {
        guard let shipped = Playbook.locateShipped(environment: variables) else {
            throw .unreadable(
                path: "Playbook/", message: "no Playbook/ directory found; set ATELIER_PLAYBOOK_DIR or run in the repo")
        }
        return try Playbook.load(
            from: shipped, override: Playbook.standardOverride(environment: variables),
            personalProfile: Playbook.standardPersonalProfile(environment: variables),
            learnedTargets: Playbook.standardLearnedTargets(environment: variables))
    }

    /// `atelier playbook check`.
    struct Check: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "check",
            abstract: "Load the shipped playbook and the override, and print every warning and lint finding.",
            discussion: "Exits 0 when the playbook is clean, 1 on a lint finding and 2 when it cannot be loaded."
        )

        func run() throws {
            var output = StandardOutput()
            var errors = StandardError()
            try run(output: &output, errors: &errors)
        }

        func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
            let playbook: Playbook
            do throws(PlaybookError) {
                playbook = try PlaybookCommand.load(CommandEnvironment.current.variables)
            } catch .lint(let findings) {
                for finding in findings { print(finding.description, to: &errors) }
                print(findings.count == 1 ? "1 lint finding." : "\(findings.count) lint findings.", to: &errors)
                throw ExitCode.failure
            } catch {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }
            for warning in playbook.warnings {
                print("warning  \(warning)", to: &output)
            }
            let files = playbook.files.count == 1 ? "1 file" : "\(playbook.files.count) files"
            let profiles = playbook.profiles.count == 1 ? "1 profile" : "\(playbook.profiles.count) profiles"
            let personal = playbook.personal.map { ", the personal profile '\($0.id)'" } ?? ""
            print("\(files), \(profiles)\(personal); no lint findings.", to: &output)
        }
    }

    /// `atelier playbook select`.
    struct Select: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "select",
            abstract: "Print the playbook selection for a room type and profile, with its estimated tokens."
        )

        @Argument(
            help: ArgumentHelp(
                "The room type: \(RoomType.allCases.map(\.rawValue).joined(separator: ", ")).",
                valueName: "room-type"))
        var roomType: String

        @Option(help: "The ID of the profile to select under.")
        var profile: String?

        @Option(help: "The token budget.")
        var budget: Int = PlaybookSelection.defaultBudgetTokens

        func validate() throws {
            guard RoomType(rawValue: roomType) != nil else {
                throw ArgumentParser.ValidationError(
                    "'\(roomType)' is not a room type; use one of "
                        + RoomType.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            guard budget >= 0 else {
                throw ArgumentParser.ValidationError("--budget must be 0 or more, not \(budget).")
            }
        }

        func run() throws {
            var output = StandardOutput()
            var errors = StandardError()
            try run(output: &output, errors: &errors)
        }

        func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
            let playbook: Playbook
            do throws(PlaybookError) {
                playbook = try PlaybookCommand.load(CommandEnvironment.current.variables)
            } catch {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }
            var chosen: DesignProfile?
            if let profile {
                guard let found = playbook.profile(id: profile) else {
                    let known = playbook.profiles.map(\.id).joined(separator: ", ")
                    print("No profile with ID '\(profile)'; the profiles are \(known).", to: &errors)
                    throw ExitCode(2)
                }
                chosen = found
            }
            let selection = PlaybookSelection.select(
                from: playbook, roomType: RoomType(rawValue: roomType) ?? .other, profile: chosen,
                budgetTokens: budget)
            print(selection.text(constants: .standard, catalog: .standard), to: &output)
            let left = selection.trimmed == 1 ? "1 entry left out" : "\(selection.trimmed) entries left out"
            print("Estimated tokens: \(selection.estimatedTokens) of \(budget); \(left).", to: &output)
        }
    }
}
