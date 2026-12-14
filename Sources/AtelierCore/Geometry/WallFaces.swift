import Foundation

/// One rectangle of a wall's inside face, in the wall's own terms (decision 840).
public struct WallFace: Sendable, Equatable {
    /// Meters along the wall from its `start`.
    public var along: ClosedRange<Double>
    /// Meters above the floor.
    public var height: ClosedRange<Double>

    public init(along: ClosedRange<Double>, height: ClosedRange<Double>) {
        self.along = along
        self.height = height
    }
}

/// A wall's inside face around its openings, and where an image stretched over the wall is sampled (decision 840).
/// Geometry only: it names no finish, so the headset and the export can share it without reading one.
public enum WallFaces {
    /// The wall's rectangle over `extent` along it (default: its length) and from 0 to `height`, less each of its
    /// openings' gaps grown by `margin` on every side (a sill at the floor stays at the floor), as rectangles that do
    /// not overlap, sorted by `along` then `height`. `extent` may pass 0 and the wall's length, as a panel that meets
    /// its neighbor in a corner does. Nothing thinner than a micrometer is returned, and a wall that is all opening
    /// has no face.
    public static func rectangles(
        of wall: Wall, in room: Room, height: Double, margin: Double, extent: ClosedRange<Double>? = nil
    ) -> [WallFace] {
        let span = extent ?? 0...wall.length
        let tiny = 1e-6
        guard span.upperBound - span.lowerBound > tiny, height > tiny else { return [] }
        let gaps: [(along: ClosedRange<Double>, height: ClosedRange<Double>)] = room.openings
            .filter { $0.wallID == wall.id }
            .compactMap { opening in
                let low = max(span.lowerBound, opening.offset - margin)
                let high = min(span.upperBound, opening.offset + opening.width + margin)
                let bottom = max(0, opening.sillHeight > tiny ? opening.sillHeight - margin : 0)
                let top = min(height, opening.sillHeight + opening.height + margin)
                guard high - low > tiny, top - bottom > tiny else { return nil }
                return (low...high, bottom...top)
            }
        // Cut the wall into vertical slabs at every gap's edge; in each, the heights no gap covers are wall.
        var cuts = Set([span.lowerBound, span.upperBound])
        for gap in gaps {
            cuts.insert(gap.along.lowerBound)
            cuts.insert(gap.along.upperBound)
        }
        let edges = cuts.sorted()
        var slabs: [(along: ClosedRange<Double>, heights: [ClosedRange<Double>])] = []
        for (low, high) in zip(edges, edges.dropFirst()) where high - low > tiny {
            let middle = (low + high) / 2
            let covering = gaps.filter { $0.along.lowerBound < middle && $0.along.upperBound > middle }
                .map(\.height).sorted { $0.lowerBound < $1.lowerBound }
            var heights: [ClosedRange<Double>] = []
            var cursor = 0.0
            for covered in covering {
                if covered.lowerBound - cursor > tiny { heights.append(cursor...covered.lowerBound) }
                cursor = max(cursor, covered.upperBound)
            }
            if height - cursor > tiny { heights.append(cursor...height) }
            slabs.append((low...high, heights))
        }
        // Join neighboring slabs' rectangles of the same heights, so a plain stretch of wall is one face.
        var faces: [WallFace] = []
        var open: [ClosedRange<Double>: ClosedRange<Double>] = [:]  // heights → along so far
        for slab in slabs {
            var next: [ClosedRange<Double>: ClosedRange<Double>] = [:]
            for heights in slab.heights {
                if let running = open.removeValue(forKey: heights),
                    abs(running.upperBound - slab.along.lowerBound) < tiny
                {
                    next[heights] = running.lowerBound...slab.along.upperBound
                } else {
                    next[heights] = slab.along
                }
            }
            for (heights, along) in open { faces.append(WallFace(along: along, height: heights)) }
            open = next
        }
        for (heights, along) in open { faces.append(WallFace(along: along, height: heights)) }
        return faces.sorted {
            ($0.along.lowerBound, $0.height.lowerBound) < ($1.along.lowerBound, $1.height.lowerBound)
        }
    }

    /// Where the unturned image is sampled at a point of the wall, the image stretched over the wall's whole rectangle
    /// and reading unmirrored from inside the room (decision 824): `u` = 1 − along / length (0 at the wall's `end`,
    /// on the left of someone facing it), `v` = height / wallHeight, each clamped to 0…1, then
    /// `coordinate(u:v:quarterTurns:)`.
    public static func st(along: Double, height: Double, length: Double, wallHeight: Double, quarterTurns: Int)
        -> (s: Double, t: Double)
    {
        let u = length > 0 ? min(1, max(0, 1 - along / length)) : 0
        let v = wallHeight > 0 ? min(1, max(0, height / wallHeight)) : 0
        return coordinate(u: u, v: v, quarterTurns: quarterTurns)
    }

    /// `(u, v)` is a point on the surface, (0, 0) its bottom left and (1, 1) its top right as the image should read;
    /// the result is where to sample the unturned image, with (0, 0) its bottom left, for the image turned
    /// `quarterTurns` clockwise (decision 824). One turn gives `(1 - v, u)`.
    public static func coordinate(u: Double, v: Double, quarterTurns: Int) -> (s: Double, t: Double) {
        var s = u
        var t = v
        for _ in 0..<(((quarterTurns % 4) + 4) % 4) {
            (s, t) = (1 - t, s)
        }
        return (s, t)
    }
}
