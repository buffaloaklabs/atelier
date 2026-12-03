import AtelierCore
import Foundation

/// One variant of a room being edited: every edit goes through `EditApplier`, is saved with its `HistoryEntry` and is
/// checked again in full, and undo and redo restore the stored layouts (decision 253).
///
/// - Every commit (an applied edit, a replacement, an undo or a redo) reads the variant from the store first and throws
///   `changedOnDisk` unless the file still holds the layout this session last read or saved, so it never overwrites
///   someone else's change. It then saves the layout and appends one history line per operation.
/// - A refused or invalid edit writes nothing and pushes no step.
/// - On any thrown error the session is as it was before the call. When the history cannot be appended after the
///   layout was saved, the earlier layout is saved back before throwing; if that fails too, the file holds the new
///   layout and the next commit throws `changedOnDisk`, so the caller opens the variant again.
/// - Undo does not replay an inverse operation: `EditApplier` cannot invert exactly (a turn snaps, riders take their own
///   yaws, a removal takes riders). Each step keeps the layouts before and after, and undo and redo restore them,
///   recording what they changed as `LayoutDiff` operations with actor `user`. The history is a record of changes,
///   not a replay log.
/// - A session made with `init(layout:variant:room:profile:)` has no store and saves nothing.
///
/// Evaluating the full report costs tens of milliseconds in a large room, so a caller on the main actor runs commits
/// off it (decision 250).
public struct EditSession: Sendable {
    /// The most undo steps kept; the oldest is dropped past it.
    public static let maximumUndoSteps = 200

    public let variant: String
    public let room: PreparedRoom
    public let profile: DesignProfile?
    public private(set) var layout: Layout
    /// `.full`, under `profile`.
    public private(set) var report: RuleReport

    let store: ProjectStore?
    /// The layout the store's file held when this session last read or saved it.
    private var persisted: Layout
    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    /// `maximumUndoSteps`, smaller in tests.
    var undoLimit = EditSession.maximumUndoSteps

    /// One undoable change: the layouts on either side of it.
    private struct Step: Sendable {
        var name: String
        var before: Layout
        var after: Layout
    }

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }
    /// "Move armchair-1", "Repair", … for the Edit menu; `nil` when there is nothing to undo or redo.
    public var undoName: String? { undoSteps.last?.name }
    public var redoName: String? { redoSteps.last?.name }

    /// Reads the variant from `store` (validated) and evaluates it.
    public static func open(
        store: ProjectStore, variant: String, room: PreparedRoom, profile: DesignProfile?
    ) throws(EditSessionError) -> EditSession {
        let layout: Layout
        do {
            layout = try store.layout(variant: variant)
        } catch {
            throw .store(error)
        }
        return EditSession(layout: layout, variant: variant, room: room, profile: profile, store: store)
    }

    /// A session that saves nothing, for previews and tests.
    public init(layout: Layout, variant: String, room: PreparedRoom, profile: DesignProfile?) {
        self.init(layout: layout, variant: variant, room: room, profile: profile, store: nil)
    }

    private init(layout: Layout, variant: String, room: PreparedRoom, profile: DesignProfile?, store: ProjectStore?) {
        self.variant = variant
        self.room = room
        self.profile = profile
        self.layout = layout
        self.store = store
        persisted = layout
        report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
    }

    /// What `operation` would make of the current layout; changes nothing.
    public func preview(_ operation: EditOperation) -> EditResult {
        EditApplier.apply([operation], to: layout, in: room, profile: profile)
    }

    /// Applies one operation; on success saves the layout, appends one `HistoryEntry` holding `operation`, pushes an
    /// undo step and clears redo.
    public mutating func apply(
        _ operation: EditOperation, actor: HistoryEntry.Actor = .user, at date: Date = Date()
    ) throws(EditSessionError) -> EditOutcome {
        let result = preview(operation)
        if let refusal = result.refused.first { return .refused(refusal) }
        guard let edited = result.layout else { return .invalid(result.issues) }
        let delta = try commit(edited, operations: [operation], actor: actor, at: date)
        push(Step(name: EditSession.stepName(operation), before: delta.previous, after: edited))
        return .applied(delta.change)
    }

    /// Replaces the layout with `layout` (validated), such as a repair's result, as one undoable step named `name`;
    /// history records `LayoutDiff.operations(from:to:)`, one entry each, with `actor`. A layout equal to the current
    /// one changes nothing and pushes no step.
    public mutating func replace(
        with layout: Layout, named name: String, actor: HistoryEntry.Actor, at date: Date = Date()
    ) throws(EditSessionError) -> EditOutcome {
        let valid: Layout
        do {
            valid = try layout.validated(in: room.room)
        } catch {
            return .invalid(error.issues)
        }
        guard valid != self.layout else { return .applied(ReportDelta(before: report, after: report)) }
        let operations = LayoutDiff.operations(from: self.layout, to: valid)
        let delta = try commit(valid, operations: operations, actor: actor, at: date)
        push(Step(name: name, before: delta.previous, after: valid))
        return .applied(delta.change)
    }

    /// Restores the layout before the last step, saves it, and records the diff with actor `.user`. `false` when there
    /// is nothing to undo.
    @discardableResult
    public mutating func undo(at date: Date = Date()) throws(EditSessionError) -> Bool {
        guard let step = undoSteps.last else { return false }
        _ = try commit(step.before, operations: LayoutDiff.operations(from: layout, to: step.before), at: date)
        undoSteps.removeLast()
        redoSteps.append(step)
        return true
    }

    /// Restores the layout after the last undone step, saves it, and records the diff with actor `.user`. `false` when
    /// there is nothing to redo.
    @discardableResult
    public mutating func redo(at date: Date = Date()) throws(EditSessionError) -> Bool {
        guard let step = redoSteps.last else { return false }
        _ = try commit(step.after, operations: LayoutDiff.operations(from: layout, to: step.after), at: date)
        redoSteps.removeLast()
        undoSteps.append(step)
        return true
    }

    // MARK: Committing

    /// Saves `next`, records `operations` and makes `next` the session's layout with its full report. Everything that
    /// can throw happens before the session changes.
    private mutating func commit(
        _ next: Layout, operations: [EditOperation], actor: HistoryEntry.Actor = .user, at date: Date
    ) throws(EditSessionError) -> (previous: Layout, change: ReportDelta) {
        if let store { try persist(next, operations: operations, actor: actor, at: date, in: store) }
        let nextReport = RuleCatalog.standard.evaluate(prepared: room, layout: next, mode: .full, profile: profile)
        let change = ReportDelta(before: report, after: nextReport)
        let previous = layout
        layout = next
        report = nextReport
        persisted = next
        return (previous, change)
    }

    private func persist(
        _ next: Layout, operations: [EditOperation], actor: HistoryEntry.Actor, at date: Date, in store: ProjectStore
    ) throws(EditSessionError) {
        let current: Layout
        do throws(ProjectStoreError) {
            current = try store.layout(variant: variant)
        } catch {
            throw .store(error)
        }
        guard current == persisted else { throw .changedOnDisk(variant: variant) }
        do throws(ProjectStoreError) {
            try store.save(layout: next, variant: variant)
        } catch {
            throw .store(error)
        }
        do throws(ProjectStoreError) {
            for operation in operations {
                try store.append(
                    HistoryEntry(timestamp: date, variant: variant, operation: operation, actor: actor))
            }
        } catch {
            // Put the earlier layout back, so the file matches the session that is left as it was.
            try? store.save(layout: persisted, variant: variant)
            throw .store(error)
        }
    }

    private mutating func push(_ step: Step) {
        undoSteps.append(step)
        if undoSteps.count > undoLimit { undoSteps.removeFirst(undoSteps.count - undoLimit) }
        redoSteps.removeAll()
    }

    /// "Move armchair-1", "Add lamp-2", … for the Edit menu.
    static func stepName(_ operation: EditOperation) -> String {
        switch operation {
        case .move(let itemID, _): "Move \(itemID)"
        case .rotate(let itemID, _): "Rotate \(itemID)"
        case .remove(let itemID): "Remove \(itemID)"
        case .lock(let itemID): "Lock \(itemID)"
        case .unlock(let itemID): "Unlock \(itemID)"
        case .resize(let itemID, _): "Resize \(itemID)"
        case .place(let item): "Add \(item.id)"
        case .swap(let itemID, _): "Swap \(itemID)"
        case .add(let item): "Add \(item.id)"
        case .restyle: "Restyle"
        case .changeZoneIntent(let zoneID, _): "Change \(zoneID)"
        case .tryAlternative: "Try an Alternative"
        }
    }
}

/// What one edit made of the session.
public enum EditOutcome: Sendable, Equatable {
    /// Saved and checked again; the delta from the report before.
    case applied(ReportDelta)
    /// `EditApplier` refused it; nothing changed.
    case refused(RefusedEdit)
    /// The edited layout does not validate; nothing changed.
    case invalid([ValidationIssue])
}

public enum EditSessionError: Error, Sendable, Equatable, CustomStringConvertible {
    case store(ProjectStoreError)
    /// The variant's file no longer holds the layout this session last saved or read.
    case changedOnDisk(variant: String)

    public var description: String {
        switch self {
        case .store(let error):
            error.description
        case .changedOnDisk(let variant):
            "Variant '\(variant)' changed on disk since it was opened; open it again to see the change."
        }
    }
}
