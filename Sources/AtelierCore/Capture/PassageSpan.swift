import Foundation

/// A stretch of a wall where there is, or may be, a passage (an open archway): `offset` meters from the wall's start
/// to the passage's near edge, `width` meters wide.
///
/// Vision Pro captures have no passage classification, so an archway reaches extraction only as a gap between two
/// wall planes on one line. The extractor closes it as wall and lists it in `ExtractionLog.possiblePassages`; the
/// user confirms it by adding it with `ExtractedRoom.addingPassages(_:)` (`atelier capture extract --passage`).
public struct PassageSpan: Codable, Sendable, Equatable, CustomStringConvertible {
    public var wallID: String
    public var offset: Double
    public var width: Double

    public init(wallID: String, offset: Double, width: Double) {
        self.wallID = wallID
        self.offset = offset
        self.width = width
    }

    /// Parses `<wall-id>:<offset>:<width>`, in meters, as `atelier capture extract --passage` takes it. One trailing
    /// period or comma, as copied from the end of a sentence, is ignored.
    public init?(argument: String) {
        var text = Substring(argument.trimmingCharacters(in: .whitespaces))
        if let last = text.last, last == "." || last == "," {
            text = text.dropLast()
        }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, let offset = Double(parts[1]), let width = Double(parts[2]),
            offset.isFinite, width.isFinite
        else { return nil }
        self.init(wallID: String(parts[0]), offset: offset, width: width)
    }

    /// The `<wall-id>:<offset>:<width>` form, to the millimeter.
    public var argument: String {
        wallID + String(format: ":%.3f:%.3f", offset, width)
    }

    public var description: String { argument }

    /// True when `other` is on the same wall and covers at least half of this span.
    func overlapsMostly(_ other: PassageSpan) -> Bool {
        wallID == other.wallID
            && min(offset + width, other.offset + other.width) - max(offset, other.offset) >= width / 2
    }

    /// A passage that cannot be added to the room.
    public struct Invalid: Error, Sendable, Equatable, CustomStringConvertible {
        public var message: String

        public init(_ message: String) {
            self.message = message
        }

        public var description: String { message }
    }
}

extension ExtractedRoom {
    /// The room with `passages` added as `.passage` openings from the floor to the wall's full height, each logged as
    /// added by hand. Throws when a passage names no wall of the room, does not fit within its wall, or leaves the
    /// room invalid (for example by overlapping another opening).
    public func addingPassages(_ passages: [PassageSpan]) throws(PassageSpan.Invalid) -> ExtractedRoom {
        var room = self.room
        var log = self.log
        for passage in passages {
            guard let wall = room.wall(passage.wallID) else {
                throw PassageSpan.Invalid(
                    "passage \(passage) names \(passage.wallID), but the room's walls are "
                        + room.walls.map(\.id).joined(separator: ", "))
            }
            guard passage.offset >= 0, passage.width > 0, passage.offset + passage.width <= wall.length + 1e-9 else {
                throw PassageSpan.Invalid(
                    "passage \(passage) does not fit on \(wall.id), which is "
                        + String(
                            format: "%.3f m long; the offset must be at least 0, the width more than 0, ", wall.length)
                        + "and offset plus width at most the wall's length")
            }
            var number = 1
            while room.opening("passage-\(number)") != nil {
                number += 1
            }
            let opening = Opening(
                id: "passage-\(number)", kind: .passage, wallID: wall.id, offset: passage.offset, width: passage.width,
                sillHeight: 0, height: wall.height, origin: .annotated)
            room.openings.append(opening)
            // A possible passage this covers is resolved: no longer listed, and its warning becomes a note.
            let resolved = (log.possiblePassages ?? []).filter { $0.overlapsMostly(passage) }
            log.possiblePassages = log.possiblePassages?.filter { !$0.overlapsMostly(passage) }
            for span in resolved {
                for index in log.entries.indices
                where log.entries[index].level == .warning && log.entries[index].message.hasPrefix("possible passage")
                    && log.entries[index].message.contains(span.argument)
                {
                    log.entries[index].level = .info
                    let message = log.entries[index].message
                    let observed = message.components(separatedBy: " If it is an open archway").first ?? message
                    log.entries[index].message = observed + " Added by hand as \(opening.id)."
                }
            }
            log.entries.append(
                .info(
                    opening.id,
                    "added by hand on \(wall.id), "
                        + String(format: "%.3f m from its start, %.3f m wide", passage.offset, passage.width),
                    value: passage.width))
        }
        do {
            room = try room.validated()
        } catch {
            throw PassageSpan.Invalid("the room with the added passage(s) is invalid, \(error)")
        }
        return ExtractedRoom(room: room, log: log)
    }
}
