import AtelierCore
import Foundation

/// One step of a layout's history: the lines of `history.jsonl` written together, which share a timestamp (decision
/// 622).
public struct HistoryStep: Sendable, Equatable, Identifiable {
    /// The number of the step's newest line in the file, which stays the same as the file grows.
    public var id: Int
    public var date: Date
    /// Who made it: a person, the designer or the search behind Repair and Improve.
    public var actor: HistoryEntry.Actor
    /// The owner's words, when the designer conversation made the step (decision 1202).
    public var request: String?
    /// What the step changed, in the order written.
    public var changes: [HistoryEntry.Change]
    /// Whether the step was an undo, a redo or a restore (decision 1773).
    public var reversal: HistoryEntry.Reversal?
    /// The step an undo took back or a redo made again; `nil` for any other step, and for one that cannot be told.
    public var reversed: Reversed?

    /// What an undo took back or a redo made again.
    public enum Reversed: Sendable, Equatable {
        case edit([HistoryEntry.Change])
        case restore
    }

    public init(
        id: Int, date: Date, actor: HistoryEntry.Actor, request: String? = nil, changes: [HistoryEntry.Change],
        reversal: HistoryEntry.Reversal? = nil, reversed: Reversed? = nil
    ) {
        self.id = id
        self.date = date
        self.actor = actor
        self.request = request
        self.changes = changes
        self.reversal = reversal
        self.reversed = reversed
    }

    /// Whether the step edited the layout, and did not change its room.
    public var editsLayout: Bool {
        changes.allSatisfy { if case .edit = $0 { true } else { false } }
    }
}

/// The newest steps of one layout's history, read from its room's `history.jsonl` (decisions 1525 and 1526).
///
/// A layout's steps are the edits of that layout and the changes of its room (the room's type, an answer, an update from
/// a newer plan) whichever layout was open when they were made, since a room's change is every layout's. What was
/// written before the layout was made is left out, so a layout never shows the steps of a deleted one that had its name;
/// the room update that made the layout is its first step.
public struct LayoutHistory: Sendable, Equatable {
    /// How many steps are read at first, and how many more each time the owner asks.
    public static let pageSize = 20
    /// The most steps ever read, as many as an `EditSession` can undo.
    public static let maximumSteps = 200
    /// How many lines are decoded for each step asked for: a layout with few steps of its own in a room with a long
    /// history stops here and not at the file's first line.
    static let linesPerStep = 50

    /// Newest first.
    public var steps: [HistoryStep]
    /// Whether the file holds older lines than those read, which may be this layout's.
    public var hasEarlier: Bool
    /// The lines among those read that a newer version of Drawing Room wrote. They may be any layout's.
    public var newerLines: Int
    /// The lines among those read that do not decode.
    public var unreadableLines: Int

    public init(steps: [HistoryStep], hasEarlier: Bool = false, newerLines: Int = 0, unreadableLines: Int = 0) {
        self.steps = steps
        self.hasEarlier = hasEarlier
        self.newerLines = newerLines
        self.unreadableLines = unreadableLines
    }

    /// Reads the newest `limit` steps of `variant` in `store`, at most `maximumSteps`. Reading stops at the step after
    /// them or after `limit * linesPerStep` lines, whichever comes first, a step begun always read whole, and at once
    /// when the task is canceled. Throws only when the file itself cannot be read.
    public static func read(
        variant: String, in store: ProjectStore, limit: Int = pageSize
    ) throws(ProjectStoreError) -> LayoutHistory {
        let limit = min(limit, maximumSteps)
        // With no manifest to say when the layout was made, everything under its name is shown.
        let created = (try? store.manifest())?.variants.first { $0.name == variant }?.createdAt
        var history = LayoutHistory(steps: [])
        // The entry last added to the step being gathered; the next older line joins the step when written with it.
        var last: HistoryEntry?
        var visited = 0
        // The steps with a line this build cannot read somewhere between them and the step before.
        var afterGap: Set<Int> = []
        try store.visitHistoryFromNewest { number, line in
            if Task.isCancelled { return false }
            if case .entry(let entry) = line, let last, isSameStep(last, entry) {
                history.steps[history.steps.count - 1].changes.insert(entry.change, at: 0)
                return true
            }
            guard visited < limit * linesPerStep else {
                history.hasEarlier = true
                return false
            }
            visited += 1
            if case .entry = line {} else if let step = history.steps.last { afterGap.insert(step.id) }
            switch line {
            case .newer: history.newerLines += 1
            case .unreadable: history.unreadableLines += 1
            case .entry(let entry):
                guard belongs(entry, to: variant, created: created) else { return true }
                guard history.steps.count < limit else {
                    history.hasEarlier = true
                    return false
                }
                last = entry
                history.steps.append(
                    HistoryStep(
                        id: number, date: entry.timestamp, actor: entry.actor, request: entry.request?.words,
                        changes: [entry.change], reversal: entry.reversal))
            }
            return true
        }
        history.steps.matchReversals(afterGap: afterGap)
        return history
    }

    private static func belongs(_ entry: HistoryEntry, to variant: String, created: Date?) -> Bool {
        if entry.roomUpdate?.addedVariants.contains(variant) == true { return true }
        if let created, entry.timestamp < created { return false }
        return entry.operation == nil || entry.variant == variant
    }

    /// Whether two neighboring lines were written as one step.
    private static func isSameStep(_ first: HistoryEntry, _ second: HistoryEntry) -> Bool {
        first.timestamp == second.timestamp && first.variant == second.variant && first.actor == second.actor
            && first.request == second.request && first.reversal == second.reversal
            && (first.operation == nil) == (second.operation == nil)
    }
}
