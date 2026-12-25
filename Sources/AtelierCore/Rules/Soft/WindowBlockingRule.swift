import Foundation

/// No floor item whose top, with what stands on it, is higher than a window's sill plus 0.10 m stands within 0.30 m in
/// front of the window. Pass or fail per window.
///
/// A floor item's top is the highest top among it and the items resting on it, directly or through others, as
/// `Resting.supports` reads them, the reading repair uses to carry a rider: a surface item (not a ceiling light) rests on
/// the floor or surface item whose top lies within `restingTolerance` of its elevation and whose footprint overlaps its
/// own most. So a TV on a low stand is one tall piece, and a lamp on a side table counts with the table (fix rounds 2
/// and 3 of Task 6). A failing finding names each stack, "tv-1 on tv-stand-1", and holds its riders with its floor item.
///
/// Two readings stay as they are (fix round 3): only a floor item's footprint is tested against the window's zone, so a
/// rider overhanging into the zone from a floor item outside it is not counted; and an item more than `restingTolerance`
/// above the top of what is under it rests on nothing, so a TV floating over its stand is not counted with the stand.
public struct WindowBlockingRule: DesignRule {
    public let id: RuleID = "windowBlocking"
    public let name = "Windows unblocked"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "Tall furniture against a window blocks light and the view, and so does a TV or a lamp standing on a low piece."

    public init() {}

    /// The area before `window` where nothing may rise past its sill: `depth` deep inside the room across its width,
    /// clipped to the room outline and to the window's side of any partition across it. `nil` when the window names no
    /// wall of `room`.
    public static func zone(of window: Opening, in room: Room, depth: Double) -> Polygon? {
        window.approachFloor(in: room, depth: depth)
    }

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let windows = context.room.openings.filter { $0.kind == .window }
        guard !windows.isEmpty else { return [notApplicable("No windows.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        let stacks = Self.stacks(of: context.layout, tolerance: constants.restingTolerance)
        let byID = Dictionary(context.layout.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return windows.compactMap { window in
            guard let area = context.prepared.windowZones[window.id] else { return nil }
            let limit = window.sillHeight + constants.windowSillAllowance
            let blocking = context.floorItems.filter { item in
                (stacks[item.id]?.top ?? 0) > limit + 1e-9 && area.clipped(to: item.footprint.shape).area > 1e-9
            }
            guard let tallest = blocking.map({ stacks[$0.id]?.top ?? 0 }).max() else {
                return judged(true, "Nothing tall stands in front of \(window.id).", openingIDs: [window.id])
            }
            let support = Resting.supports(of: context.layout.items, tolerance: constants.restingTolerance)
            let names = blocking.map {
                Self.stackName($0, riders: stacks[$0.id]?.riders ?? [], support: support, byID: byID)
            }
            .joined(separator: ", ")
            let stackItems = blocking.flatMap { item in
                [item] + (stacks[item.id]?.riders ?? []).compactMap { byID[$0] }
            }
            return judged(
                false, "\(names) rises \(feetAndInches(tallest - window.sillHeight)) above the sill of \(window.id).",
                itemIDs: stackItems.map(\.id), openingIDs: [window.id],
                measurements: [
                    RuleMeasurement(
                        key: "heightOverSill", name: "height over the sill", value: tallest - window.sillHeight,
                        unit: .meters,
                        acceptable: -Double.infinity...constants.windowSillAllowance)
                ],
                overlays: [Overlay(.path(area.vertices), kind: .clearance)]
                    + stackItems.map { Overlay(.shape($0.footprint.shape), kind: .violation) })
        }
    }
}

extension WindowBlockingRule {
    /// Each floor item's top together with everything resting on it, directly or through other items, and those
    /// riders, lowest first (by elevation, then ID), by the floor item's ID.
    static func stacks(of layout: Layout, tolerance: Double) -> [String: (top: Double, riders: [String])] {
        let support = Resting.supports(of: layout.items, tolerance: tolerance)
        var stacks: [String: (top: Double, riders: [String])] = [:]
        for item in layout.items where item.mount == .floor {
            stacks[item.id] = (item.elevation + item.size.height, [])
        }
        let riders = layout.items.filter { support[$0.id] != nil }.sorted {
            ($0.elevation, $0.id) < ($1.elevation, $1.id)
        }
        for item in riders {
            var base = support[item.id]
            var seen: Set<String> = [item.id]
            while let id = base, seen.insert(id).inserted {
                if let stack = stacks[id] {
                    stacks[id] = (max(stack.top, item.elevation + item.size.height), stack.riders + [item.id])
                }
                base = support[id]
            }
        }
        return stacks
    }

    /// A stack's name: "tv-1 on tv-stand-1", "book-1 and table-lamp-1 on side-table-1", "vase-1 on book-1 on
    /// side-table-1". Items are named by their `name`.
    static func stackName(
        _ item: PlacedItem, riders: [String], support: [String: String], byID: [String: PlacedItem]
    ) -> String {
        func label(_ id: String, depth: Int) -> String {
            let name = byID[id]?.name ?? id
            let above = riders.filter { support[$0] == id }
            guard !above.isEmpty, depth < riders.count else { return name }
            return above.map { label($0, depth: depth + 1) }.joined(separator: " and ") + " on " + name
        }
        return label(item.id, depth: 0)
    }

    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "heightOverSill", unit: .meters, acceptable: -Double.infinity...c.windowSillAllowance,
                constants: ["windowSillAllowance"])
        ]
    }

    public var constantsRead: [String] {
        ["windowZoneDepth", "windowSillAllowance", "restingTolerance"]
    }
}
