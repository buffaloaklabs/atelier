import Foundation

/// What rests on what, read the same way by `windowBlocking` and by repair.
public enum Resting {
    /// Each surface item (not a ceiling light) that rests on another item, and that item: among the floor and surface
    /// items (not rugs or ceiling lights) whose top lies within `tolerance` of its elevation and whose footprint overlaps
    /// its own, the one whose footprint overlaps it most, a tie within 1e-9 m² going to the lower ID. A surface item may
    /// rest on another surface item, so a stack is followed through `supports` until it reaches a floor item.
    public static func supports(of items: [PlacedItem], tolerance: Double) -> [String: String] {
        var result: [String: String] = [:]
        for rider in items where rider.mount == .surface && rider.kind != .ceilingLight {
            let shape = rider.footprint.shape
            var best: (id: String, overlap: Double)?
            for support in items
            where support.id != rider.id && support.kind != .rug && support.kind != .ceilingLight
                && (support.mount == .floor || support.mount == .surface)
                && abs(support.elevation + support.size.height - rider.elevation) <= tolerance + 1e-9
            {
                let overlap = Polygon(vertices: support.footprint.corners).clipped(to: shape).area
                guard overlap > 1e-9 else { continue }
                if let current = best,
                    overlap < current.overlap - 1e-9
                        || (abs(overlap - current.overlap) <= 1e-9 && support.id > current.id)
                {
                    continue
                }
                best = (support.id, overlap)
            }
            if let best { result[rider.id] = best.id }
        }
        return result
    }

    /// The items resting on `itemID`, directly or through other riders, in layout order: what `EditApplier` and repair
    /// carry with it (`RepairSession.stacks`), so a caller's reading of a locked rider matches theirs. A cycle of
    /// supports, which two thin surface items can form, is followed once (decision 495).
    public static func riders(of itemID: String, in layout: Layout, tolerance: Double) -> [String] {
        RepairSession.stacks(in: layout, tolerance: tolerance).carried[itemID] ?? []
    }
}
