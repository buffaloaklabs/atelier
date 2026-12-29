import Foundation

/// The line paid generations wait in (decision 611): at most `limit` run at once, and the rest start in the order the
/// owner confirmed them as places come free. Nothing is reserved or submitted for one waiting in line, so taking it out
/// costs nothing.
public struct GenerationLine<ID: Hashable & Sendable>: Sendable, Equatable {
    /// Eight: Tripo runs ten 3D generations at once for an account, by its docs, and refuses more; two are left for one
    /// it still runs that Drawing Room no longer waits for, and for the command line (decision 1897).
    public static var standardLimit: Int { 8 }

    /// Three product pages at once, so no store is asked for many together (decision 1231).
    public static var pageLimit: Int { 3 }

    public let limit: Int
    public private(set) var running: [ID] = []
    public private(set) var waiting: [ID] = []

    public init(limit: Int = GenerationLine.standardLimit) {
        self.limit = max(1, limit)
    }

    /// Asks for a place for `id`: `true` when it may start now, `false` when it waits in line. Asking again for an ID
    /// already running or waiting changes nothing.
    public mutating func request(_ id: ID) -> Bool {
        if running.contains(id) { return true }
        if waiting.contains(id) { return false }
        guard running.count < limit else {
            waiting.append(id)
            return false
        }
        running.append(id)
        return true
    }

    /// Ends `id`'s generation, or takes it out of line, and returns the IDs that may start now, oldest first.
    public mutating func finish(_ id: ID) -> [ID] {
        running.removeAll { $0 == id }
        waiting.removeAll { $0 == id }
        var started: [ID] = []
        while running.count < limit, !waiting.isEmpty {
            let next = waiting.removeFirst()
            running.append(next)
            started.append(next)
        }
        return started
    }

    /// `id`'s place in line, from 1, or `nil` when it is not waiting.
    public func position(of id: ID) -> Int? {
        waiting.firstIndex(of: id).map { $0 + 1 }
    }
}
