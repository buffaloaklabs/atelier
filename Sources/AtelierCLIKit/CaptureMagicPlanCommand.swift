import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension CaptureCommand {
    // MARK: magicplan

    /// `atelier capture magicplan`: the MagicPlan importer from the command line (decision 359).
    public struct Magicplan: ParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "magicplan",
            abstract: "Import the rooms of a MagicPlan plan.xml.",
            discussion: """
                Reads MagicPlan's plan.xml, or the folder holding it, and writes <room-id>.room.json for each room \
                found that validates (with --log, <room-id>.log.json beside it; with --floor, that floor's rooms only). \
                Prints each room's walls, openings, warnings, what is still to supply by hand, the values MagicPlan \
                never had (its defaults, to measure) and, for a room that does not validate, its problems; then \
                MagicPlan's proposals for each door and the room's type, which a person confirms in the studio, and the \
                plan-wide log. Exit 0; 1 when the import fails; 2 on a usage error.
                """
        )

        @Argument(help: "MagicPlan's plan.xml, or the folder holding it.")
        var input: String

        @Option(help: "The folder to write the rooms into.")
        var output: String

        @Flag(help: "Write each room's import log beside it.")
        var log = false

        @Option(help: "Import only the floor of this name.")
        var floor: String?

        public init() {}

        public func run() throws {
            var standardError = StandardError()
            let result: MagicPlanImport
            do {
                result = try MagicPlanImporter(capturedAt: Date()).importPlan(at: URL(fileURLWithPath: input))
            } catch {
                print(error.description, to: &standardError)
                throw ExitCode.failure
            }
            var rooms = result.rooms
            if let floor {
                let floors = Self.floorNames(result)
                guard floors.contains(floor) else {
                    print(
                        "The plan has no floor named \"\(floor)\". Its floors: "
                            + floors.map { "\"\($0)\"" }.joined(separator: ", ") + ".", to: &standardError)
                    throw ExitCode(2)
                }
                rooms = rooms.filter { $0.floor == floor }
            }
            let folder = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var taken = Set<String>()
            for found in rooms {
                let room = found.extracted.room
                var stem = room.id
                var number = 1
                while taken.contains(stem) {
                    number += 1
                    stem = "\(room.id)-\(number)"
                }
                taken.insert(stem)
                for line in Self.lines(found, stem: stem) { print(line) }
                guard found.issues.isEmpty else { continue }
                try ContractCoding.encoder.encode(room).write(
                    to: folder.appending(path: "\(stem).room.json"), options: .atomic)
                if log {
                    try ContractCoding.encoder.encode(found.extracted.log).write(
                        to: folder.appending(path: "\(stem).log.json"), options: .atomic)
                }
            }
            print("Plan:")
            for entry in result.log.entries { print("  \(entry)") }
        }

        /// The floors' names in file order.
        static func floorNames(_ result: MagicPlanImport) -> [String] {
            var names: [String] = []
            for found in result.rooms where !names.contains(found.floor) { names.append(found.floor) }
            return names
        }

        /// What the command prints for one room found.
        static func lines(_ found: MagicPlanImport.Found, stem: String) -> [String] {
            let room = found.extracted.room
            var lines = [
                "",
                "\(room.name) (\(found.floor)): \(room.walls.count) walls, \(room.openings.count) openings, ceiling "
                    + "\(Length.feetAndInches(room.ceilingHeight)) (\(found.ceilingSource))"
                    + (found.issues.isEmpty ? " -> \(stem).room.json" : ""),
            ]
            for opening in room.openings {
                lines.append(
                    "  \(opening.id): \(opening.kind.rawValue) on \(opening.wallID), "
                        + "\(Length.feetAndInches(opening.width)) wide, sill "
                        + "\(Length.feetAndInches(opening.sillHeight)), \(Length.feetAndInches(opening.height)) tall")
            }
            if !found.issues.isEmpty {
                lines.append("  Does not validate, so it is not written; fix it in the studio's import:")
                lines += found.issues.map { "    - \($0)" }
            }
            let warnings = found.extracted.log.warnings
            if !warnings.isEmpty {
                lines.append("  \(warnings.count) warning(s):")
                lines += warnings.map { "    \($0)" }
            }
            lines += CaptureCommand.Extract.gapSummary(room).map { "  " + $0 }
            if !found.unconfirmed.isEmpty {
                lines.append("  Unconfirmed (MagicPlan never had a value; measure it):")
                lines += found.unconfirmed.map { "    - " + unconfirmedText($0, in: room) }
            }
            if let type = found.proposals.roomType {
                lines.append("  Proposed by MagicPlan: the room's type, \(RoomTypeText.name(type).lowercased())")
            }
            for (id, swing) in found.proposals.swings.sorted(by: { $0.key < $1.key }) {
                lines.append("  Proposed by MagicPlan: \(id) \(DoorText.describe(swing).lowercased())")
            }
            return lines
        }

        static func unconfirmedText(_ value: UnconfirmedValue, in room: Room) -> String {
            switch value {
            case .ceiling:
                "ceiling height \(Length.feetAndInches(room.ceilingHeight))"
            case .sill(let id):
                "\(id) sill \(room.opening(id).map { Length.feetAndInches($0.sillHeight) } ?? "?")"
            case .height(let id):
                "\(id) height \(room.opening(id).map { Length.feetAndInches($0.height) } ?? "?")"
            }
        }
    }

    // MARK: synthesize-magicplan

    /// `atelier capture synthesize-magicplan`: a made-up `plan.xml` of fixture rooms (decision 359).
    public struct SynthesizeMagicplan: ParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "synthesize-magicplan",
            abstract: "Write a made-up MagicPlan plan.xml of fixture rooms, to try the import without MagicPlan.",
            discussion: """
                With --after, writes a made-up pair of plans of one rectangular fixture room such as living-rect: the \
                room as it is to --output, and to --after the plan after the owner corrected it in MagicPlan, with a \
                wall moved, a wall split, the ceiling raised, a window moved, a window removed, a door added, a \
                fireplace and a radiator placed and two pieces of furniture, the uids kept, for trying an update \
                (capture magicplan --update).
                """
        )

        @Option(name: .customLong("room"), help: "A fixture room's name, such as living-rect. Repeatable.")
        var rooms: [String] = []

        @Option(help: "The folder to write plan.xml into.")
        var output: String

        @Flag(help: "Add the real file's traps: repeated rooms, wall items among the doors, shared doors and more.")
        var traps = false

        @Option(help: "Also write the room's made-up after plan into this folder; needs exactly one --room.")
        var after: String?

        @Option(help: "The fixtures directory; found from ATELIER_FIXTURES_DIR or the current directory when omitted.")
        var fixtures: String?

        public init() {}

        public func validate() throws {
            guard !rooms.isEmpty else { throw ValidationError("Pass at least one --room.") }
            if after != nil {
                guard rooms.count == 1 else { throw ValidationError("--after takes exactly one --room.") }
                guard !traps else { throw ValidationError("--after cannot be used with --traps.") }
            }
        }

        public func run() throws {
            let catalog = try fixtures.map { FixtureCatalog(root: URL(fileURLWithPath: $0)) } ?? FixtureCatalog()
            let fixtureRooms = try rooms.map { try catalog.room($0).validated() }
            if let after {
                let pair: (before: SyntheticMagicPlanExport, after: SyntheticMagicPlanExport)
                do {
                    pair = try SyntheticMagicPlanUpdate.pair(of: fixtureRooms[0])
                } catch {
                    var standardError = StandardError()
                    print(error.description, to: &standardError)
                    throw ExitCode(2)
                }
                try pair.before.write(to: URL(fileURLWithPath: output))
                try pair.after.write(to: URL(fileURLWithPath: after))
                print("Wrote a made-up MagicPlan plan.xml of \(rooms[0]) to \(output) and its after plan to \(after)")
                return
            }
            let export =
                traps
                ? SyntheticMagicPlanExport.withTraps(fixtureRooms) : SyntheticMagicPlanExport.row(of: fixtureRooms)
            let folder = URL(fileURLWithPath: output)
            try export.write(to: folder)
            print("Wrote a made-up MagicPlan plan.xml of \(rooms.joined(separator: ", ")) to \(folder.path)")
        }
    }
}
