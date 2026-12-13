import Foundation

/// The sizes the solver tries for an item of a design intent.
public enum SizeChooser {
    /// The step sizes are rounded to: 0.05 m (about 2″), a size a catalog would list. Source: the plan (Task 8).
    public static let step = 0.05

    /// Up to three sizes inside the intent's ranges, largest first: the largest whose width fits the longest of
    /// `slots` (the widest when none of them holds the smallest width, or when there are none), the middle, and the
    /// smallest. Width, depth and height run from their largest to their smallest together. Each dimension is rounded
    /// to `step` and kept inside its range; a range too narrow to hold a multiple of the step keeps its own bound.
    /// Duplicates are left out.
    ///
    /// With `lowFirst` (a profile that leans low, `prefersLow(_:)`), every size takes the lowest height in its range,
    /// and the footprints are the same as without it: no size trades a smaller footprint for a taller piece, so a
    /// footprint the room forces never costs the profile its lean (decision 850).
    public static func sizes(for item: ItemIntent, slots: [WallSlot], lowFirst: Bool = false) -> [ItemSize] {
        let longest = slots.map(\.length).max()
        let widthCap = longest.flatMap { $0 >= item.widthRange.min - 1e-9 ? $0 : nil } ?? item.widthRange.max
        let largest = ItemSize(
            width: rounded(min(item.widthRange.max, widthCap), in: item.widthRange, direction: .down),
            depth: rounded(item.depthRange.max, in: item.depthRange, direction: .down),
            height: rounded(item.heightRange.max, in: item.heightRange, direction: .down))
        let smallest = ItemSize(
            width: rounded(item.widthRange.min, in: item.widthRange, direction: .up),
            depth: rounded(item.depthRange.min, in: item.depthRange, direction: .up),
            height: rounded(item.heightRange.min, in: item.heightRange, direction: .up))
        let middle = ItemSize(
            width: rounded((largest.width + smallest.width) / 2, in: item.widthRange, direction: .nearest),
            depth: rounded((largest.depth + smallest.depth) / 2, in: item.depthRange, direction: .nearest),
            height: rounded((largest.height + smallest.height) / 2, in: item.heightRange, direction: .nearest))
        var ordered = [largest, middle, smallest]
        if lowFirst {
            for index in ordered.indices { ordered[index].height = smallest.height }
        }
        var result: [ItemSize] = []
        for size in ordered where !result.contains(size) {
            result.append(size)
        }
        return result
    }

    /// Whether `profile` leans low, so every size takes the lowest height: its `selection.heightBias` is `low`, or
    /// its `lowness` target's minimum is above 0.5. `false` with no profile.
    public static func prefersLow(_ profile: DesignProfile?) -> Bool {
        guard let profile else { return false }
        return profile.selection.heightBias == .low || (profile.target(.lowness)?.minimum ?? 0) > 0.5
    }

    /// The sizes for a table that `chairs` go `around`: `sizes(for:slots:)`'s depths and heights, each with the
    /// narrowest width in the table's range that gives the long side the chairs need (`seatingLength`), so the table is
    /// chosen for the chairs it must seat before any chair is placed. A wider table leaves the chairs no more room at a
    /// table in a room and takes floor from the walkways around it. For each depth the width that seats them at a
    /// chair's width plus `gap` comes first, and then, when the range holds it, the width that seats them at `pitch`
    /// (`diningChairPitch`, the book's optimal place setting): the book's pitch spaces chairs around a table that fits,
    /// and is not a reason to choose a longer one, and the search favors the size listed first (decision 274). When
    /// the range cannot hold a length, the size takes the range's largest width, and the chairs that do not fit are
    /// left out. Duplicates are left out.
    public static func tableSizes(
        for table: ItemIntent, chairs: [ItemIntent], slots: [WallSlot], gap: Double, pitch: Double = 0,
        lowFirst: Bool = false
    ) -> [ItemSize] {
        var result: [ItemSize] = []
        for size in sizes(for: table, slots: slots, lowFirst: lowFirst) {
            let roomy = seatingLength(chairs: chairs, tableDepth: size.depth, gap: gap, pitch: pitch)
            let tight = seatingLength(chairs: chairs, tableDepth: size.depth, gap: gap)
            let lengths = roomy <= table.widthRange.max + 1e-9 ? [tight, roomy] : [tight]
            for needed in lengths {
                var sized = size
                sized.width = rounded(
                    min(max(needed, table.widthRange.min), table.widthRange.max), in: table.widthRange,
                    direction: .up)
                if sized.width < needed - 1e-9 { sized.width = table.widthRange.max }
                if !result.contains(sized) { result.append(sized) }
            }
        }
        return result
    }

    /// The long side a table `tableDepth` deep needs to seat `chairs` around it with `gap` between neighbors, each as
    /// wide as the widest its range allows (the size the search tries first): as many chairs at each end as its depth
    /// holds with `gap` clear of the corner chairs (`(depth − gap) / (width + gap)`, rounded down), the rest split over
    /// the two long sides, each side `k × (width + gap)` for its `k` chairs. That is the length `around`'s even plan
    /// needs, since it seats `length / (width + gap)` chairs to a side, rounded down, each in the middle of its share;
    /// `k × width + (k − 1) × gap`, one gap shorter, seated one chair fewer.
    ///
    /// Every member counts as a chair as wide as the widest its range allows, whatever its kind: every recorded
    /// `around` is dining chairs at a dining table, so a member of another kind (a bench along one side) is parked
    /// until one is written.
    ///
    /// With a `pitch` above a chair's width plus `gap`, each chair takes `pitch` instead of `width + gap`: the length
    /// that seats them at the book's optimal place setting (decision 274).
    public static func seatingLength(chairs: [ItemIntent], tableDepth: Double, gap: Double, pitch: Double = 0) -> Double
    {
        guard let width = chairs.map(\.widthRange.max).max(), !chairs.isEmpty else { return 0 }
        let seat = max(width + gap, pitch)
        // The tolerance is inside the quotient, so a depth that holds exactly one chair counts it.
        let perEnd = max(0, Int(((tableDepth - gap) / seat + 1e-9).rounded(.down)))
        let onLong = max(chairs.count - 2 * perEnd, 0)
        let perSide = (onLong + 1) / 2
        guard perSide > 0 else { return 0 }
        return Double(perSide) * seat
    }

    /// Up to three sizes for a rug that serves `members` (placed items, each with the legs its `onRug` relation asks
    /// for), smallest first: the smallest rectangle `rugFrame(for:serving:constants:)` gives with
    /// `containmentTolerance` more on every side, so no reading sits a hair short of its ideal, then the middle and the
    /// largest of the intent's ranges. Rounded up to `step` and kept inside the ranges, and turned a quarter when the
    /// rectangle fits the ranges only that way. Empty when no member stands on the rug (all are `off`, or none is
    /// given).
    public static func rugSizes(
        for rug: ItemIntent,
        serving members: [(item: PlacedItem, legs: Relationship.RugLegs)],
        constants: RuleConstants = .standard
    ) -> [ItemSize] {
        guard var frame = rugFrame(for: rug, serving: members, constants: constants) else { return [] }
        frame.across += 2 * constants.containmentTolerance
        frame.along += 2 * constants.containmentTolerance
        let widthRange = frame.turned ? rug.depthRange : rug.widthRange
        let depthRange = frame.turned ? rug.widthRange : rug.depthRange
        let height = rounded(rug.heightRange.min, in: rug.heightRange, direction: .up)
        func size(across: Double, along: Double) -> ItemSize {
            let u = rounded(across, in: widthRange, direction: .up)
            let v = rounded(along, in: depthRange, direction: .up)
            return frame.turned
                ? ItemSize(width: v, depth: u, height: height) : ItemSize(width: u, depth: v, height: height)
        }
        let wideAcross = max(frame.across, widthRange.max)
        let wideAlong = max(frame.along, depthRange.max)
        var result: [ItemSize] = []
        for candidate in [
            size(across: frame.across, along: frame.along),
            size(across: (frame.across + wideAcross) / 2, along: (frame.along + wideAlong) / 2),
            size(across: wideAcross, along: wideAlong),
        ] where !result.contains(candidate) {
            result.append(candidate)
        }
        return result
    }

    /// The members of every `onRug` relation for the rug `rugID` in `relationships` that stand in `placed`, each with
    /// its relation's legs, in relation order.
    public static func rugMembers(of rugID: String, in relationships: [Relationship], placed: [PlacedItem])
        -> [(item: PlacedItem, legs: Relationship.RugLegs)]
    {
        relationships.flatMap { relationship -> [(item: PlacedItem, legs: Relationship.RugLegs)] in
            guard case .onRug(let ids, let rug, let legs) = relationship, rug == rugID else { return [] }
            return ids.compactMap { id in placed.first { $0.id == id }.map { ($0, legs) } }
        }
    }

    /// The rectangle a rug must cover to meet `rugSizing`'s ideal for `members`, in the frame of the first member that
    /// stands on it: its center, its yaw (that member's, or a quarter turn more when `turned`), and its extent across
    /// and along that member's frame. For `all`, every footprint on it, with a dining table's every side
    /// `rugPastDiningTableIdeal` inside its edge and a bed's sides `rugPastBedIdeal`; for `front`, each front edge
    /// `rugUnderSeatIdeal` onto it, with a sofa's ends `rugPastSofaIdeal` inside and a bed's sides from its middle to
    /// its foot `rugPastBedIdeal` inside. `turned` when the extents fit the intent's ranges only a quarter turned. `nil`
    /// when no member stands on the rug.
    public static func rugFrame(
        for rug: ItemIntent,
        serving members: [(item: PlacedItem, legs: Relationship.RugLegs)],
        constants c: RuleConstants = .standard
    ) -> (center: Vec2, yawDegrees: Double, across: Double, along: Double, turned: Bool)? {
        let standing = members.filter { $0.legs != .off }
        guard let anchor = standing.first?.item else { return nil }
        let u = anchor.footprint.right
        let v = anchor.footprint.forward
        var points: [Vec2] = []
        for (member, legs) in standing {
            let box = member.footprint
            switch legs {
            case .all:
                let margin: (side: Double, ends: Double) =
                    switch member.kind {
                    case .diningTable: (c.rugPastDiningTableIdeal.lowerBound, c.rugPastDiningTableIdeal.lowerBound)
                    case .bed: (c.rugPastBedIdeal.lowerBound, 0)
                    default: (0, 0)
                    }
                points +=
                    box.expanded(front: margin.ends, back: margin.ends, left: margin.side, right: margin.side)
                    .corners
            case .front:
                let under = c.rugUnderSeatIdeal.lowerBound
                let past = member.kind.isSofa ? c.rugPastSofaIdeal.lowerBound : 0
                let front = box.frontEdge
                for (corner, outward) in [(front.a, -box.right), (front.b, box.right)] {
                    points.append(corner - box.forward * under + outward * past)
                    points.append(corner + outward * past)
                }
                if member.kind == .bed {
                    let side = c.rugPastBedIdeal.lowerBound
                    points += [box.leftEdge.midpoint - box.right * side, box.rightEdge.midpoint + box.right * side]
                }
            case .off:
                continue
            }
        }
        let across = points.map { $0.dot(u) }
        let along = points.map { $0.dot(v) }
        guard let minU = across.min(), let maxU = across.max(), let minV = along.min(), let maxV = along.max() else {
            return nil
        }
        let center = u * ((minU + maxU) / 2) + v * ((minV + maxV) / 2)
        let width = maxU - minU
        let depth = maxV - minV
        let fits = rug.widthRange.max >= width - 1e-9 && rug.depthRange.max >= depth - 1e-9
        let fitsTurned = rug.widthRange.max >= depth - 1e-9 && rug.depthRange.max >= width - 1e-9
        return (center, anchor.yawDegrees, width, depth, !fits && fitsTurned)
    }

    enum Rounding {
        case up
        case down
        case nearest
    }

    /// `value` rounded to a multiple of `step` in `direction` and kept inside `range`; when no multiple lies in the
    /// range, the range's bound nearest `value`.
    static func rounded(_ value: Double, in range: LengthRange, direction: Rounding) -> Double {
        let scaled = value / step
        let steps: Double =
            switch direction {
            case .up: (scaled - 1e-9).rounded(.up)
            case .down: (scaled + 1e-9).rounded(.down)
            case .nearest: scaled.rounded()
            }
        let candidate = (steps * step * 1e6).rounded() / 1e6
        if candidate >= range.min - 1e-9 && candidate <= range.max + 1e-9 { return candidate }
        let lowest = ((range.min / step - 1e-9).rounded(.up) * step * 1e6).rounded() / 1e6
        let highest = ((range.max / step + 1e-9).rounded(.down) * step * 1e6).rounded() / 1e6
        if lowest <= highest {
            return min(max(candidate, lowest), highest)
        }
        return min(max(value, range.min), range.max)
    }
}
