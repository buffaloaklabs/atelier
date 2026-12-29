import AtelierCore
import Foundation

/// A plan's fixed objects that are chosen together: a run of cabinets, or one object alone (decision 1374).
public struct FeatureProposalGroup: Sendable, Equatable, Identifiable {
    /// The run's ID, else the proposal's.
    public var id: String
    /// "Base cabinets along wall-2: 5, 9′ 6″, with 3 wall cabinets", or the one proposal's words.
    public var title: String
    /// In run order.
    public var proposalIDs: [String]

    public init(id: String, title: String, proposalIDs: [String]) {
        self.id = id
        self.title = title
        self.proposalIDs = proposalIDs
    }
}

/// The fixed objects a plan places in a room, grouped and in words, for the studio and the command line.
public enum FeatureProposalGroups {
    /// The placed proposals by run (`CabinetRuns`), then each other placed one alone, then the unplaced ones, each part
    /// in the plan's order; a run stands where its first member in the plan does.
    public static func groups(of reading: FeatureReading, in room: Room) -> [FeatureProposalGroup] {
        groups(of: reading.proposals, in: room)
    }

    /// The same for some of a plan's `proposals`.
    public static func groups(of proposals: [FeatureProposal], in room: Room) -> [FeatureProposalGroup] {
        let placed = proposals.filter { $0.placement == .placed }
        let byID = Dictionary(placed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let order = Dictionary(placed.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let features = placed.map { proposal in
            var feature = proposal.feature
            feature.id = proposal.id
            return feature
        }
        let first = { (run: CabinetRun) in run.memberIDs.compactMap { order[$0] }.min() ?? 0 }
        let runs = CabinetRuns.find(among: features, walls: room.walls).sorted { first($0) < first($1) }
        let inRuns = Set(runs.flatMap(\.memberIDs))
        let alone =
            placed.filter { !inRuns.contains($0.id) } + proposals.filter { $0.placement != .placed }
        return runs.map { run in
            FeatureProposalGroup(
                id: run.id, title: title(of: run, members: run.memberIDs.compactMap { byID[$0] }, in: room),
                proposalIDs: run.memberIDs)
        } + alone.map { FeatureProposalGroup(id: $0.id, title: $0.words, proposalIDs: [$0.id]) }
    }

    /// One line for a proposal: its words and where it lands (`RoomUpdateText.place`), then what was assumed
    /// (`assumed(_:)`), and "matched by name". One that is not placed says why it cannot be brought in.
    public static func line(for proposal: FeatureProposal, in room: Room) -> String {
        guard proposal.placement == .placed else {
            return "\(proposal.words): \(RoomUpdateText.whyNotBroughtIn(proposal.placement))"
        }
        var parts = ["\(proposal.words) \(RoomUpdateText.place(of: proposal.feature, in: room))"]
        parts += assumed(proposal)
        if let note = RoomUpdateText.matchNote(proposal) { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    /// What a placed proposal has that the plan does not say, for the Add sheet and an update's review alike: "slid 0′ 1″
    /// back inside", "height to confirm", "hung at 4′ 6″, to confirm".
    static func assumed(_ proposal: FeatureProposal) -> [String] {
        var parts: [String] = []
        if let slid = proposal.slid { parts.append("slid \(Length.feetAndInches(slid)) back inside") }
        if !proposal.heightFromFile { parts.append("height to confirm") }
        if let elevation = proposal.feature.elevation {
            parts.append("hung at \(Length.feetAndInches(elevation)), to confirm")
        }
        return parts
    }

    /// What a run is called: the cabinets standing on the floor, or the hung ones when there are no others, along their
    /// walls, how many and how long; then what hangs over them.
    private static func title(of run: CabinetRun, members: [FeatureProposal], in room: Room) -> String {
        guard members.count > 1 else { return members.first?.words ?? run.id }
        let features = members.map(\.feature)
        let hung = features.filter(\.hangs)
        let standing = features.filter { !$0.hangs }
        let counted = standing.isEmpty ? hung : standing
        let names = RoomUpdateText.list(counts(of: counted).map { words(for: $0.kind, count: $0.count) })
        var title = names.prefix(1).uppercased() + names.dropFirst()
        if !run.wallIDs.isEmpty { title += " along \(RoomUpdateText.walls(run.wallIDs, of: room))" }
        // Shelving is a mass noun, so its number needs one of its own.
        let tally = "\(counted.count)" + (counted.allSatisfy { $0.kind == .shelving } ? " sets" : "")
        title += ": " + (counted.count > 1 ? "\(tally), " : "") + Length.feetAndInches(run.length)
        if !standing.isEmpty && !hung.isEmpty {
            title +=
                ", with "
                + RoomUpdateText.list(counts(of: hung).map { number($0.count, of: $0.kind) })
        }
        return title
    }

    /// How many features there are of each kind, in the kinds' order.
    static func counts(of features: [FixedFeature]) -> [(kind: FixedFeature.Kind, count: Int)] {
        FixedFeature.Kind.allCases.compactMap { kind in
            let count = features.filter { $0.kind == kind }.count
            return count == 0 ? nil : (kind, count)
        }
    }

    /// So many of a kind: "3 base cabinets", "1 set of built-in shelves".
    static func number(_ count: Int, of kind: FixedFeature.Kind) -> String {
        kind == .shelving
            ? "\(count) set\(count == 1 ? "" : "s") of built-in shelves" : "\(count) \(words(for: kind, count: count))"
    }

    /// One of a kind with its article: "a base cabinet", "an island", "built-in shelving".
    static func aWords(for kind: FixedFeature.Kind) -> String {
        let word = words(for: kind, count: 1)
        return switch kind {
        case .shelving: word
        case .island, .outlet: "an \(word)"
        case .other: "an\(word)"
        default: "a \(word)"
        }
    }

    /// The kind in lowercase words, for `count` of them: "base cabinets", "built-in shelving". `number(_:of:)` says a
    /// number with it.
    static func words(for kind: FixedFeature.Kind, count: Int) -> String {
        let word =
            switch kind {
            case .fireplace: "fireplace"
            case .radiator: "radiator"
            case .builtIn: "built-in"
            case .column: "column"
            case .closet: "closet"
            case .vent: "vent"
            case .outlet: "outlet"
            case .other: "other fixed object"
            case .baseCabinet: "base cabinet"
            case .wallCabinet: "wall cabinet"
            case .tallCabinet: "tall cabinet"
            case .island: "island"
            case .shelving: "built-in shelving"
            }
        return count == 1 || kind == .shelving ? word : word + "s"
    }
}
