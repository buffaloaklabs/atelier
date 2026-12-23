import AtelierCore
import Foundation

/// Cabinets of one run that a room's text gives one line (decision 1368): side by side in a straight line, of one kind,
/// and the same height and distance from the floor as printed. The members fill its `box`, to `joinTolerance`.
struct CabinetStretch {
    /// The members, in the run's order.
    private(set) var members: [FixedFeature]
    /// The smallest box around the members, facing as the first does.
    private(set) var box: OrientedBox

    private init(_ feature: FixedFeature) {
        members = [feature]
        box = feature.footprint
    }

    /// The stretches of the room's cabinet runs, each member of a run in one of them.
    static func find(in room: Room) -> [CabinetStretch] {
        var stretches: [CabinetStretch] = []
        for run in CabinetRuns.find(in: room) {
            var ofRun: [CabinetStretch] = []
            for member in run.memberIDs.compactMap(room.fixedFeature) {
                if let index = ofRun.indices.first(where: { ofRun[$0].adding(member) != nil }),
                    let longer = ofRun[index].adding(member)
                {
                    ofRun[index] = longer
                } else {
                    ofRun.append(CabinetStretch(member))
                }
            }
            stretches += ofRun
        }
        return stretches
    }

    /// The walls the members' backs lie on, in room order.
    func wallIDs(in room: Room) -> [String] {
        let runs = CabinetRuns.find(among: members, walls: room.walls)
        let found = Set(runs.flatMap(\.wallIDs))
        return room.walls.map(\.id).filter(found.contains)
    }

    /// The members' IDs in words, in number order when they differ only in number: "a-1 to a-4" for three or more
    /// numbered one after another, else each one.
    var names: String {
        let ids = members.map(\.id)
        let numbered = ids.compactMap { id -> (id: String, prefix: Substring, number: Int)? in
            guard let dash = id.lastIndex(of: "-"), let number = Int(id[id.index(after: dash)...]) else { return nil }
            return (id, id[..<dash], number)
        }
        .sorted { $0.number < $1.number }
        guard numbered.count == ids.count, let first = numbered.first, let last = numbered.last,
            numbered.allSatisfy({ $0.prefix == first.prefix })
        else { return PromptFormat.list(ids) }
        let consecutive = zip(numbered, numbered.dropFirst()).allSatisfy { $1.number == $0.number + 1 }
        return ids.count > 2 && consecutive ? "\(first.id) to \(last.id)" : PromptFormat.list(numbered.map(\.id))
    }

    /// This stretch with `feature` at one of its ends, or `nil` when it is unlike the members, apart from them, or not
    /// in line with the first at the front and the back: measured against the box, small differences would add up.
    private func adding(_ feature: FixedFeature) -> CabinetStretch? {
        let like = members[0]
        guard feature.kind == like.kind, feature.blocksFloor == like.blocksFloor,
            PromptFormat.number(feature.height) == PromptFormat.number(like.height),
            PromptFormat.number(feature.bottom) == PromptFormat.number(like.bottom),
            feature.footprint.forward.dot(box.forward) > 0.9
        else { return nil }
        let tolerance = CabinetRuns.joinTolerance + 1e-9
        let across = (extent(of: box, along: box.right), extent(of: feature.footprint, along: box.right))
        let line = extent(of: like.footprint, along: box.forward)
        let deep = (extent(of: box, along: box.forward), extent(of: feature.footprint, along: box.forward))
        guard across.1.lowerBound - across.0.upperBound <= tolerance,
            across.0.lowerBound - across.1.upperBound <= tolerance,
            abs(line.lowerBound - deep.1.lowerBound) <= tolerance,
            abs(line.upperBound - deep.1.upperBound) <= tolerance
        else { return nil }
        let left = min(across.0.lowerBound, across.1.lowerBound)
        let right = max(across.0.upperBound, across.1.upperBound)
        let back = min(deep.0.lowerBound, deep.1.lowerBound)
        let front = max(deep.0.upperBound, deep.1.upperBound)
        var longer = self
        longer.members.append(feature)
        longer.box.center = box.right * ((left + right) / 2) + box.forward * ((back + front) / 2)
        longer.box.width = right - left
        longer.box.depth = front - back
        return longer
    }

    /// How far a box reaches along a unit direction through the room's origin.
    private func extent(of box: OrientedBox, along direction: Vec2) -> ClosedRange<Double> {
        let along = box.corners.map { $0.dot(direction) }
        return (along.min() ?? 0)...(along.max() ?? 0)
    }
}
