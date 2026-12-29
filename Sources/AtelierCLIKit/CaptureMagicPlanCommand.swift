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
                Prints each room's walls, openings, floor type, warnings, what is still to supply by hand, the \
                values MagicPlan never had (its defaults, to measure) and, for a room that does not validate, its problems; then \
                MagicPlan's proposals for each door and the room's type, which a person confirms in the studio, and the \
                plan-wide log. Under a room it lists the closets its doors open into, each also written as a room of its \
                own; with --attach-closets each is written inside its room's file instead (decision 1325). It lists the \
                fixed objects MagicPlan places in the room, such as cabinets, by run, and where each lands; the files \
                hold none of them unless --accept-features brings in the recommended ones (decision 1374), into the \
                closet for one that --attach-closets writes inside its room (decision 1819). Exit 0; 1 when the import fails; 2 on a usage error.

                With --update and --house, updates instead the rooms the house already holds from an earlier MagicPlan \
                import (decisions 1041 to 1050): each found room matched by its MagicPlan room ID, else by the import \
                that added it, else named with --room and --found, prints the review (walls, ceiling, openings, closets, fixed \
                objects, pieces, answers carried and dropped, finishes and what happens to each layout) and, without \
                --dry-run, applies it: the room replaced in place, a layout that no longer passes repaired into a new \
                variant beside the old, the room's furniture added to the catalog. Fixed objects are brought in only \
                with --accept-features, and so are those that came from MagicPlan and are gone from the plan taken out \
                of the room, unless a layout faces one or cannot be read; without it the command says which it would \
                take out, and leaves them. A cabinet you removed or changed in Drawing Room stays so: the flag does not \
                bring back one you removed, nor any new one while part of the room's history cannot be read, and leaves \
                one you changed even when it is gone from the plan; with --take-magicplan too, one you changed takes \
                MagicPlan's place and size. Where a value, a floor or a closet's shape you set and MagicPlan's conflict, the \
                command keeps yours unless --take-magicplan is given, and prints each; the app's review instead selects \
                MagicPlan's when MagicPlan changed its own, a floor aside, so a --dry-run may differ from what the review \
                proposes. A room matched only by name is updated only with --room naming it or --accept-name-matches. \
                Exit 0 when updated or nothing to update, and for a --dry-run that says an update would be refused \
                (decision 1464); 1 when an update is refused or fails; 2 on a usage error.

                In an update, a closet you never changed follows the plan, with its doors. With --accept-closets, new closets \
                are added and those gone from the plan are taken out. A new closet that an earlier plan had is added too, \
                even one you removed from the room since, but not one that is a room of its own in the house. The flag \
                keeps a closet with something in it, one that a layout which cannot be read may use, and one whose shape \
                may be yours. \
                Without it the command says which closets it would add and take out. A closet with no place left in the \
                updated room, because its door is gone for example, is removed and named with or without the flag. If \
                its shape may be yours, or MagicPlan's ceiling would give it a place where yours does not, the room is \
                not updated instead. Then --take-magicplan may give the \
                closet a place, or review the update in Drawing Room, where removing it is a choice (decision 1464).
                """
        )

        @Argument(help: "MagicPlan's plan.xml, or the folder holding it.")
        var input: String

        @Option(help: "The folder to write the rooms into.")
        var output: String?

        @Flag(help: "Write each room's import log beside it.")
        var log = false

        @Flag(help: "Write each closet MagicPlan names inside the file of the room it opens from, not as its own room.")
        var attachClosets = false

        @Option(help: "Import only the floor of this name.")
        var floor: String?

        @Flag(help: "Update the house's rooms from the plan instead of writing room files; needs --house.")
        var update = false

        @Option(help: "The house folder whose rooms --update updates.")
        var house: String?

        @Option(help: "With --update, update only this house room (its slug).")
        var room: String?

        @Option(help: "With --room, the found room to update it from when nothing matches it on its own.")
        var found: String?

        @Flag(help: "With --update, print the review and write nothing.")
        var dryRun = false

        @Flag(
            help: """
                Bring in the recommended fixed objects: cabinets, and those MagicPlan names exactly, a closet's into the \
                closet. With --update, also take out those gone from the plan.
                """)
        var acceptFeatures = false

        @Flag(
            help: """
                With --update, add the closets that are new in the plan, and those an earlier plan had that the room \
                does not, and take out the empty ones gone from it whose shape is MagicPlan's.
                """)
        var acceptClosets = false

        @Flag(
            help: """
                With --update, take MagicPlan's number, floor or closet shape where it conflicts with yours; without \
                it, yours are kept.
                """)
        var takeMagicplan = false

        @Flag(help: "With --update, apply rooms matched only by name, as well as those matched by MagicPlan's room ID.")
        var acceptNameMatches = false

        public init() {}

        public func validate() throws {
            if update {
                guard house != nil else { throw ValidationError("--update needs --house.") }
                guard output == nil else { throw ValidationError("--update writes into --house, not --output.") }
                guard !log else { throw ValidationError("--log writes beside --output, which --update does not use.") }
                guard !attachClosets else {
                    throw ValidationError(
                        "--attach-closets cannot be used with --update; --accept-closets adds the plan's new closets.")
                }
            } else {
                for (isSet, name) in [
                    (house != nil, "--house"), (room != nil, "--room"), (found != nil, "--found"),
                    (dryRun, "--dry-run"), (takeMagicplan, "--take-magicplan"),
                    (acceptNameMatches, "--accept-name-matches"), (acceptClosets, "--accept-closets"),
                ] where isSet {
                    throw ValidationError("\(name) needs --update.")
                }
                guard output != nil else { throw ValidationError("Pass --output, or --update with --house.") }
            }
            if found != nil && room == nil { throw ValidationError("--found needs --room.") }
        }

        public func run() throws {
            if update {
                try runUpdate()
                return
            }
            guard let output else { throw ExitCode(2) }
            var standardError = StandardError()
            let result: MagicPlanImport
            let planXML: Data
            do {
                planXML = try MagicPlanImporter.planData(at: URL(fileURLWithPath: input))
                result = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: planXML)
            } catch {
                print(error.description, to: &standardError)
                throw ExitCode.failure
            }
            var indices = Array(result.rooms.indices)
            if let floor {
                let floors = Self.floorNames(result)
                guard floors.contains(floor) else {
                    print(
                        "The plan has no floor named \"\(floor)\". Its floors: "
                            + floors.map { "\"\($0)\"" }.joined(separator: ", ") + ".", to: &standardError)
                    throw ExitCode(2)
                }
                indices = indices.filter { result.rooms[$0].floor == floor }
            }
            let folder = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let features = FeaturesInRooms(
                result.rooms, readings: FeatureReading.read(planXML: planXML, rooms: result.rooms),
                accepting: acceptFeatures)
            let closets = attachClosets ? ClosetsInRooms(features) : nil
            var taken = Set<String>()
            var written: [Int] = []
            for index in indices {
                var found = features.rooms[index]
                // A closet written inside its rooms keeps its name taken, so the other files are named alike either way.
                var stem = found.extracted.room.id
                var number = 1
                while taken.contains(stem) {
                    number += 1
                    stem = "\(found.extracted.room.id)-\(number)"
                }
                taken.insert(stem)
                if let room = closets?.rooms[index] { found.extracted.room = room }
                let parents = closets?.parents[index]
                for line in Self.lines(found, stem: stem, insideRooms: parents) { Self.output(line) }
                for reason in closets?.refusals[index] ?? [] { Self.output("  \(reason)") }
                let isWritten = found.issues.isEmpty && parents == nil
                let builtIns =
                    closets?.builtIns[index].map { FeaturesInRooms.lines($0.features, brought: $0.brought) }
                    ?? features.lines(for: index, isWritten: isWritten)
                for line in builtIns { Self.output(line) }
                guard isWritten else { continue }
                written.append(index)
                try ContractCoding.encoder.encode(found.extracted.room).write(
                    to: folder.appending(path: "\(stem).room.json"), options: .atomic)
                if log {
                    try ContractCoding.encoder.encode(found.extracted.log).write(
                        to: folder.appending(path: "\(stem).log.json"), options: .atomic)
                }
            }
            Self.output("Plan:")
            for entry in result.log.entries { Self.output("  \(entry)") }
            if let hint = features.hint(for: written + indices.filter { closets?.parents[$0] != nil }) {
                Self.output(hint)
            }
        }

        /// `--update`: matches, reviews and (without `--dry-run`) applies each room's update.
        func runUpdate() throws {
            var standardError = StandardError()
            let houseURL = URL(fileURLWithPath: house ?? "")
            let target: House
            do {
                target = try House.open(at: houseURL)
            } catch {
                print(error.description, to: &standardError)
                throw ExitCode.failure
            }
            let library = ImportLibrary(house: target)
            let source = URL(fileURLWithPath: input)
            // A dry run reads the plan into a record kept in memory; an update stores it as every import is stored.
            var record: ImportRecord
            var planXML: Data?
            do {
                if dryRun {
                    let read = try RoomImport.read(source)
                    guard read.kind == .magicPlan else {
                        print("The file is not a MagicPlan plan.", to: &standardError)
                        throw ExitCode.failure
                    }
                    record = ImportRecord(
                        id: "dry-run", kind: .magicPlan, sourcePath: source.path, importedAt: Date(), log: read.log,
                        rooms: read.rooms)
                    planXML = read.files.first?.data
                } else {
                    record = try library.create(from: source)
                    guard record.kind == .magicPlan else {
                        print("The file is not a MagicPlan plan.", to: &standardError)
                        throw ExitCode.failure
                    }
                }
            } catch let error as RoomImportError {
                print(error.description, to: &standardError)
                throw ExitCode.failure
            } catch let error as ImportLibraryError {
                print(error.description, to: &standardError)
                throw ExitCode.failure
            }
            if let floor {
                let floors = Set(record.rooms.compactMap(\.floor))
                guard floors.contains(floor) else {
                    print(
                        "The plan has no floor named \"\(floor)\". Its floors: "
                            + floors.sorted().map { "\"\($0)\"" }.joined(separator: ", ") + ".", to: &standardError)
                    throw ExitCode(2)
                }
            }
            let records = library.records().records.filter { $0.id != record.id } + [record]
            let rooms = RoomUpdateMatcher.updatableRooms(house: target, records: records)
            var matches = RoomUpdateMatcher.matches(record: record, rooms: rooms, records: records).filter {
                floor == nil || record.rooms[$0.foundIndex].floor == floor
            }
            if let room {
                guard rooms.contains(where: { $0.slug == room }) else {
                    print("The house has no room \"\(room)\" imported from MagicPlan.", to: &standardError)
                    throw ExitCode(2)
                }
                matches = matches.filter { $0.slug == room }
                if matches.isEmpty {
                    guard let found else {
                        print(
                            "No found room matches \(room) on its own; name the one to update it from with --found.",
                            to: &standardError)
                        throw ExitCode(2)
                    }
                    guard
                        let index = record.rooms.indices.first(where: {
                            record.rooms[$0].name == found && !record.rooms[$0].isAdded
                                && (floor == nil || record.rooms[$0].floor == floor)
                        })
                    else {
                        print("The plan has no room named \"\(found)\" to update from.", to: &standardError)
                        throw ExitCode(2)
                    }
                    matches = [RoomUpdateMatch(foundIndex: index, slug: room, how: .chosen)]
                }
            }
            guard !matches.isEmpty else {
                print("Nothing to update: no found room matches a room of the house.")
                return
            }
            var failed = false
            for match in matches {
                // A match by name is applied only when --room names it or --accept-name-matches says so (decision 1058).
                if match.how == .importRecord && room == nil && !acceptNameMatches {
                    print("")
                    print(
                        "\(record.rooms[match.foundIndex].name) matches \(match.slug) only by name; skipped. Name it with "
                            + "--room \(match.slug), or pass --accept-name-matches.")
                    continue
                }
                var choices = RoomUpdateChoices(
                    gone: acceptFeatures ? .remove : .leave, bringsClosets: acceptClosets,
                    bringsClosetsLeftOut: acceptClosets)
                let review: RoomUpdateReview
                do throws(RoomUpdateError) {
                    // Fixed objects only with --accept-features, then the recommended ones (decision 1056); every
                    // conflicting value and closet shape is the owner's unless --take-magicplan (decisions 1052 and
                    // 1464). One the owner removed, or may have, or that would stand in one they added is left out, and
                    // one they changed is theirs unless both are given (decisions 1726 to 1728).
                    let first = try RoomUpdater.review(
                        record: record, match: match, house: target, choices: choices, checkingLayouts: false,
                        planXML: planXML)
                    choices.features = Dictionary(
                        first.plan.parts.flatMap { part in
                            part.proposals.map { proposal in
                                let isYours = part.uncheckedFeatures[proposal.id].map(\.isYours)
                                return (
                                    proposal.id,
                                    acceptFeatures && proposal.isRecommended
                                        && isYours.map { $0 && takeMagicplan } ?? true
                                )
                            }
                        },
                        uniquingKeysWith: { first, _ in first })
                    choices.keepOld = Dictionary(
                        first.plan.conflicts.map { ($0.value, !takeMagicplan) }, uniquingKeysWith: { first, _ in first }
                    )
                    // The owner's floor stays by default (decision 1388).
                    choices.keepOldFloor = takeMagicplan ? false : nil
                    // Every closet, since keeping one's shape may bring up a conflict the first review did not have.
                    for closet in first.plan.before.closets ?? [] {
                        choices.keepOldShape[closet.id] = !takeMagicplan
                        choices.keepOld[.closetCeiling(closetID: closet.id)] = !takeMagicplan
                    }
                    review = try RoomUpdater.review(
                        record: record, match: match, house: target, choices: choices, planXML: planXML)
                } catch {
                    print("", to: &standardError)
                    print("\(match.slug): \(error.description)", to: &standardError)
                    failed = true
                    continue
                }
                for line in Self.reviewLines(review) { Self.output(line) }
                for line in RoomUpdateText.whoseStands(
                    review.plan, otherwise: "--take-magicplan takes MagicPlan's")
                {
                    Self.output("  \(line)")
                }
                for line in Self.removalLines(review.plan, dryRun: dryRun) { Self.output(line) }
                guard review.canApply else {
                    for line in Self.refusalLines(review.plan, dryRun: dryRun) { Self.errorOutput(line) }
                    // A dry run refuses nothing.
                    if !dryRun { failed = true }
                    continue
                }
                guard !dryRun else { continue }
                do throws(RoomUpdateError) {
                    let outcome = try RoomUpdater.apply(review, house: target)
                    var line = "  Updated \(outcome.slug); the earlier room is kept as \(outcome.beforeFile)"
                    if !outcome.addedVariants.isEmpty {
                        line += "; added \(outcome.addedVariants.joined(separator: ", "))"
                    }
                    if outcome.piecesAdded > 0 { line += "; \(outcome.piecesAdded) piece(s) added to the catalog" }
                    print(line + ".")
                    for warning in outcome.warnings { print("  Warning: \(warning)", to: &standardError) }
                } catch {
                    Self.errorOutput("  Not updated: \(error.description)")
                    failed = true
                }
            }
            if failed { throw ExitCode.failure }
        }

        /// Prints a line of a plan's rooms or of an update's review; a test binds its own.
        @TaskLocal static var output: @Sendable (String) -> Void = { print($0) }

        /// Prints a line on why a room's update is refused, on standard error; a test binds its own.
        @TaskLocal static var errorOutput: @Sendable (String) -> Void = { line in
            var standardError = StandardError()
            print(line, to: &standardError)
        }

        /// Why a room is not updated, or would not be when this is a dry run, and what the owner can do about it.
        static func refusalLines(_ plan: RoomUpdatePlan, dryRun: Bool) -> [String] {
            let why = RoomUpdateText.whyUpdateIsOff(plan).first ?? "the updated room would not validate."
            var lines = ["  \(dryRun ? "An update would refuse this room" : "Not updated"): \(why)"]
            if !plan.blockedClosets.isEmpty {
                lines.append("  This command does not remove such a closet; review the update in Drawing Room.")
            }
            if plan.conflicts.contains(where: \.keepsOld) || plan.closetConflicts.contains(where: \.keepsOld) {
                lines.append(
                    "  --take-magicplan takes MagicPlan's value where yours is kept, which may let this room update.")
            }
            return lines
        }

        /// What an update takes out, for a dry run, and what it leaves that --accept-features and --accept-closets
        /// would do.
        static func removalLines(_ plan: RoomUpdatePlan, dryRun: Bool) -> [String] {
            var lines: [String] = []
            if dryRun, let removals = RoomUpdateText.wouldRemove(plan) { lines.append("  \(removals).") }
            if let left = RoomUpdateText.leftThoughGone(plan) {
                lines.append("  Run again with --accept-features to remove \(left).")
            }
            if let kept = RoomUpdateText.keptOverMagicPlans(plan) {
                lines.append(
                    "  Kept \(kept) as you set it. Run again with --accept-features and --take-magicplan to take "
                        + "MagicPlan's.")
            }
            if let left = RoomUpdateText.leftClosets(plan) {
                lines.append("  Run again with --accept-closets to \(left).")
            }
            return lines
        }

        /// The review of one room's update, as the command prints it.
        static func reviewLines(_ review: RoomUpdateReview) -> [String] {
            var lines = ["", RoomUpdateText.title(review), RoomUpdateText.match(review)]
            for section in RoomUpdateText.sections(review) {
                let label = section.label.padding(toLength: 10, withPad: " ", startingAt: 0)
                for (index, part) in section.parts.enumerated() {
                    lines.append("  " + (index == 0 ? label : String(repeating: " ", count: 10)) + part)
                }
            }
            return lines
        }

        /// The fixed objects of a plan's rooms, brought in for `--accept-features` (decision 1374).
        struct FeaturesInRooms {
            /// The rooms found, each with its recommended fixed objects when they are accepted.
            var rooms: [MagicPlanImport.Found]
            var readings: [FeatureReading]
            /// The proposals brought in, by the room's index; `nil` when they are not accepted.
            var accepted: [Int: Set<String>]?
            /// Why a room took none, in words, by its index.
            var refusals: [Int: String] = [:]

            /// A room that does not validate is not written, so it takes none; one that would not validate with them
            /// stays as it was.
            init(_ found: [MagicPlanImport.Found], readings: [FeatureReading], accepting: Bool) {
                rooms = found
                self.readings = readings
                guard accepting else { return }
                var accepted: [Int: Set<String>] = [:]
                for (index, reading) in readings.enumerated() where found[index].issues.isEmpty {
                    let chosen = Set(reading.proposals.filter(\.isRecommended).map(\.id))
                    guard !chosen.isEmpty else { continue }
                    let (room, issues) = reading.adding(chosen, to: found[index].extracted.room).normalized()
                    if let first = issues.first {
                        refusals[index] = first.description
                    } else {
                        rooms[index].extracted.room = room
                        accepted[index] = chosen
                    }
                }
                self.accepted = accepted
            }

            /// "Fixed objects:", then each group and its proposals; nothing for a room without any. A room that gets no
            /// file of its own (`isWritten` false) brings none in.
            func lines(for index: Int, isWritten: Bool = true) -> [String] {
                let brought = accepted.map { isWritten ? $0[index] ?? [] : [] }
                var lines = Self.lines(readings[index], in: rooms[index].extracted.room, brought: brought)
                if let reason = refusals[index] { lines.append("    Not brought in: \(reason)") }
                return lines
            }

            /// The same for a closet written inside its room's file, with what stayed out of it and why.
            static func lines(_ features: ClosetFeatures, brought: Set<String>?) -> [String] {
                lines(features.reading, in: features.room, brought: brought)
            }

            /// `brought` is `nil` when none were asked for.
            private static func lines(_ reading: FeatureReading, in room: Room, brought: Set<String>?) -> [String] {
                guard !reading.proposals.isEmpty else { return [] }
                let byID = Dictionary(reading.proposals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                var lines = [
                    "  Fixed objects"
                        + (brought.map { ", \($0.count) of \(reading.proposals.count) brought in" } ?? "") + ":"
                ]
                for group in FeatureProposalGroups.groups(of: reading, in: room) {
                    let isRun = group.proposalIDs.count > 1
                    if isRun { lines.append("    \(group.title)") }
                    for proposal in group.proposalIDs.compactMap({ byID[$0] }) {
                        var line = FeatureProposalGroups.line(for: proposal, in: room)
                        if let brought, proposal.placement == .placed, !brought.contains(proposal.id) {
                            line += ": \(RoomUpdateText.whyNotBroughtIn(proposal.placement))"
                        }
                        lines.append((isRun ? "      " : "    ") + line)
                    }
                }
                lines += RoomUpdateText.notBroughtOver(wallMounted: reading.wallMounted, others: reading.others)
                    .map { "    " + $0 }
                return lines
            }

            /// What `--accept-features` would bring into the rooms at `indices`; `nil` when it was given or would bring
            /// in nothing.
            func hint(for indices: [Int]) -> String? {
                let count = indices.map { readings[$0].proposals.filter(\.isRecommended).count }.reduce(0, +)
                guard accepted == nil, count > 0 else { return nil }
                return "Run again with --accept-features to bring in \(count) fixed object\(count == 1 ? "" : "s")."
            }
        }

        /// The closets of a plan's rooms put inside them, for `--attach-closets` (decision 1325).
        struct ClosetsInRooms {
            /// Each room that took a closet, by its index in the plan, with its closets.
            var rooms: [Int: Room] = [:]
            /// The closets that get no file of their own, each with the names of the rooms that took it.
            var parents: [Int: [String]] = [:]
            /// Why a room did not take a closet, or a closet its built-ins, in words, by the room's index.
            var refusals: [Int: [String]] = [:]
            /// What the plan has in each closet that gets no file of its own, as the first room that took it has it, and
            /// what was brought in; `nil` when none was asked for.
            var builtIns: [Int: (features: ClosetFeatures, brought: Set<String>?)] = [:]

            /// Attaches every proposal MagicPlan names a closet to its room, as `addCloset` would. A room that does not
            /// validate is not written, so it takes none. A closet every one of whose rooms took it gets no file, unless
            /// none of those rooms gets one either: two closets that open into each other must not both vanish.
            /// With the recommended fixed objects accepted, each is built into the closet (decision 1819); a closet the
            /// room does not take with them goes in without, and the room says why.
            init(_ inRooms: FeaturesInRooms) {
                let found = inRooms.rooms
                var hosts: [Int: [(index: Int, took: Bool)]] = [:]
                for index in found.indices {
                    var room = found[index].extracted.room
                    for proposal in found[index].adjoining where proposal.recognized {
                        let name =
                            proposal.closet.name
                            ?? (found.indices.contains(proposal.foundIndex)
                                ? found[proposal.foundIndex].extracted.room.name : "A closet")
                        let features =
                            found.indices.contains(proposal.foundIndex)
                            ? ClosetFeatures(
                                inRooms.readings[proposal.foundIndex],
                                of: found[proposal.foundIndex].extracted.room, as: proposal,
                                of: found[index].extracted.room, parentReading: inRooms.readings[index]) : nil
                        var brought = inRooms.accepted.map { _ in features?.recommendedIDs ?? [] }
                        var reason: String?
                        if found[index].issues.isEmpty {
                            do throws(RoomAnswerError) {
                                let bare = room
                                do {
                                    let closet = try proposal.closet.holding(brought ?? [], of: features, in: bare)
                                    room = try bare.answering(.addCloset(closet, door: nil))
                                } catch {
                                    room = try bare.answering(.addCloset(proposal.closet, door: nil))
                                    refusals[index, default: []].append(
                                        ClosetText.builtInsNotTaken(name, reason: String(describing: error)))
                                    brought = []
                                }
                                rooms[index] = room
                            } catch {
                                reason = error.description
                            }
                        } else {
                            reason = "\(room.name) does not validate."
                        }
                        if let reason {
                            refusals[index, default: []].append(ClosetText.notAttached(name, reason: reason))
                        }
                        if reason == nil, builtIns[proposal.foundIndex] == nil, let features {
                            builtIns[proposal.foundIndex] = (features, brought)
                        }
                        hosts[proposal.foundIndex, default: []].append((index, reason == nil))
                    }
                }
                var inside = Set(hosts.filter { $0.value.allSatisfy(\.took) }.keys)
                for index in inside.sorted() where hosts[index]!.allSatisfy({ inside.contains($0.index) }) {
                    inside.remove(index)
                }
                builtIns = builtIns.filter { inside.contains($0.key) }
                for index in inside { parents[index] = hosts[index]!.map { found[$0.index].extracted.room.name } }
            }
        }

        /// The floors' names in file order.
        static func floorNames(_ result: MagicPlanImport) -> [String] {
            var names: [String] = []
            for found in result.rooms where !names.contains(found.floor) { names.append(found.floor) }
            return names
        }

        /// What the command prints for one room found; `insideRooms` names the rooms whose files hold it as a closet when
        /// it gets no file of its own.
        static func lines(_ found: MagicPlanImport.Found, stem: String, insideRooms: [String]? = nil) -> [String] {
            let room = found.extracted.room
            var lines = [
                "",
                "\(room.name) (\(found.floor)): \(room.walls.count) walls, \(room.openings.count) openings, ceiling "
                    + "\(Length.feetAndInches(room.ceilingHeight)) (\(found.ceilingSource))"
                    + (found.issues.isEmpty && insideRooms == nil ? " -> \(stem).room.json" : ""),
            ]
            lines += (insideRooms ?? []).map { "  " + ClosetText.closetOf($0) }
            // A closet written inside another room's file has no finish there.
            if insideRooms == nil, let floor = FinishText.importedFloor(room.surfaces?.floor) {
                lines.append("  \(floor)")
            }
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
            lines += found.adjoining.filter(\.recognized).map { "  " + ClosetText.foundRow($0, in: room) }
            // The importer notes a closet no door leads to; it is said here once, not again as a warning.
            let isUnconnected = { (entry: ExtractionLog.Entry) in entry.message == ClosetText.unconnectedNote }
            if found.extracted.log.entries.contains(where: isUnconnected) {
                lines.append("  " + ClosetText.unconnectedNote)
            }
            let warnings = found.extracted.log.warnings.filter { !isUnconnected($0) }
            if !warnings.isEmpty {
                lines.append("  \(warnings.count) warning(s):")
                lines += warnings.map { "    \($0)" }
            }
            // Only a room with a file of its own has gaps to fill in it.
            if found.issues.isEmpty && insideRooms == nil {
                lines += CaptureCommand.Extract.gapSummary(room).map { "  " + $0 }
            }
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
            case .closetCeiling(let id):
                "\(id) ceiling height \(room.closet(id).map { Length.feetAndInches($0.ceilingHeight) } ?? "?")"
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
                (capture magicplan --update). With --cabinets too, the pair has a cabinet that stays, one moved, \
                one gone and one new, in place of the cabinets --cabinets adds to one plan. With --closets and no \
                --room, the pair is of a made-up suite instead: one closet moved, one made deeper, one gone and one \
                new, and with --cabinets, built-ins in two of them. With --several-rooms, both plans are of a floor \
                of four such rooms, three of them changed.
                """
        )

        @Option(name: .customLong("room"), help: "A fixture room's name, such as living-rect. Repeatable.")
        var rooms: [String] = []

        @Option(help: "The folder to write plan.xml into.")
        var output: String

        @Flag(help: "Add the real file's traps: repeated rooms, wall items among the doors, shared doors and more.")
        var traps = false

        @Flag(
            help: """
                Add a reach-in closet behind the first bedroom's first closet door, as MagicPlan draws one. With --after, \
                write a made-up suite with closets instead.
                """)
        var closets = false

        @Flag(
            help: """
                Add made-up kitchen cabinets to the first room, along its longest wall without an opening: five base \
                cabinets, three wall cabinets, an island and an object named only by an ID.
                """)
        var cabinets = false

        @Option(
            help:
                "Also write the room's made-up after plan into this folder; needs exactly one --room, or --closets and none."
        )
        var after: String?

        @Flag(help: "With --after, write a floor of four rooms, each like the --room, of which one does not change.")
        var severalRooms = false

        @Option(help: "The fixtures directory; found from ATELIER_FIXTURES_DIR or the current directory when omitted.")
        var fixtures: String?

        public init() {}

        public func validate() throws {
            guard !closets || !traps else { throw ValidationError("--closets cannot be used with --traps.") }
            if severalRooms {
                guard after != nil else { throw ValidationError("--several-rooms needs --after.") }
                guard !closets, !cabinets else {
                    throw ValidationError("--several-rooms cannot be used with --closets or --cabinets.")
                }
            }
            if closets, after != nil {
                guard rooms.isEmpty else {
                    throw ValidationError("--closets with --after writes a made-up suite, so it takes no --room.")
                }
                return
            }
            guard !rooms.isEmpty else { throw ValidationError("Pass at least one --room.") }
            if after != nil {
                guard rooms.count == 1 else { throw ValidationError("--after takes exactly one --room.") }
                guard !traps else { throw ValidationError("--after cannot be used with --traps.") }
            }
        }

        public func run() throws {
            if closets, let after {
                let pair = SyntheticMagicPlanUpdate.closetPair(cabinets: cabinets)
                try pair.before.write(to: URL(fileURLWithPath: output))
                try pair.after.write(to: URL(fileURLWithPath: after))
                print("Wrote a made-up MagicPlan plan.xml of a suite to \(output) and its after plan to \(after)")
                return
            }
            let catalog = try fixtures.map { FixtureCatalog(root: URL(fileURLWithPath: $0)) } ?? FixtureCatalog()
            let fixtureRooms = try rooms.map { try catalog.room($0).validated() }
            if let after {
                let pair: (before: SyntheticMagicPlanExport, after: SyntheticMagicPlanExport)
                do {
                    pair =
                        severalRooms
                        ? try SyntheticMagicPlanUpdate.severalRooms(of: fixtureRooms[0])
                        : try SyntheticMagicPlanUpdate.pair(of: fixtureRooms[0], cabinets: cabinets)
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
            var export =
                if traps {
                    SyntheticMagicPlanExport.withTraps(fixtureRooms)
                } else if closets {
                    SyntheticMagicPlanExport.withClosets(fixtureRooms)
                } else {
                    SyntheticMagicPlanExport.row(of: fixtureRooms)
                }
            if cabinets {
                do {
                    try export.addCabinets()
                } catch {
                    throw ValidationError("\(rooms[0]): \(error.description)")
                }
            }
            let folder = URL(fileURLWithPath: output)
            try export.write(to: folder)
            print("Wrote a made-up MagicPlan plan.xml of \(rooms.joined(separator: ", ")) to \(folder.path)")
        }
    }
}
