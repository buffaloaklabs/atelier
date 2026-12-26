import AtelierCore
import Foundation

/// One variant of a room being edited: every edit goes through `EditApplier`, is saved with its `HistoryEntry` and is
/// checked again in full, and undo and redo restore the stored layouts (decision 253).
///
/// - Every commit (an applied edit, a replacement, an undo or a redo) saves as a compare-and-swap, and throws
///   `changedOnDisk` unless the file still holds the layout this session last read or saved, so it never overwrites
///   someone else's change (decision 750). It then appends one history line per operation.
/// - A refused or invalid edit writes nothing and pushes no step.
/// - After the save, the session reads the layout back and keeps that as its layout and as what the file holds: the
///   store keeps dates to the millisecond, so a layout made now (a solver's `createdAt`) is stored a little rounded.
/// - On any thrown error the session is as it was before the call. When the layout cannot be read back or the history
///   cannot be appended after the save, the earlier layout is saved back and the error thrown; any history lines
///   already appended for the commit stay. When the earlier layout cannot be saved back either, the edit is on disk
///   and the error is `unconfirmedSave`: the caller opens the variant again.
/// - Undo does not replay an inverse operation: `EditApplier` cannot invert exactly (a turn snaps, riders take their
///   own yaws, a removal takes riders). Each step keeps the layouts before and after, and undo and redo restore them,
///   recording what they changed as `LayoutDiff` operations with actor `user`, each line marked `undo` or `redo`
///   (`HistoryEntry.reversal`; decision 1773). The history is a record of changes,
///   not a replay log.
/// - Restore to Here (`restore(toStepAt:at:)`; decision 1772) keeps whole layouts for the same reason: the session holds
///   the layout each of its commits left, undo and redo included, by the time of its history lines, as many as it has
///   undo steps, and puts one back as an ordinary step. A step made before the session was opened is not held: its line
///   says what changed and not what the layout was.
/// - The profile follows the layout: it is the one of `profiles` whose ID the layout's `provenance.profileID` names,
///   else `nil`, so a layout naming a profile the session was not given is judged as none. A `setProfile` edit, and an
///   undo or redo across one, rescores the layout under the profile it then names (decision 285).
/// - The room's type is changed here too (decision 287), as one undoable step on the variant being edited, "Change Room
///   Type", so the Edit menu's Undo reaches it where it reaches every other edit. It writes `room.json` through
///   `ProjectStore.setRoomType`, which refuses when the file holds another type than this session's room, then appends
///   a room-type history line naming this variant (decision 290); undo and redo append one too, each recording the
///   change it made. Undo and redo write the type back only while the room still holds the type the step left (a
///   compare-and-swap); a step the room has moved past is dropped with `droppedStepNotice`, writing nothing.
/// - A room-type step belongs to the room, not the variant (decision 291): every open session of the room holds it on
///   its undo stack, in the order the person made it among that session's own steps, so Undo in any variant reaches
///   it. The session that changes, undoes, redoes or drops the step reports it as a `RoomTypeEvent`
///   (`takeRoomTypeEvent()`), and the caller hands it to the room's other sessions (`adopt(_:)`): a change or redo
///   puts the step on their undo stacks, an undo or a drop takes it off. Only the session that undid a step can redo
///   it, and the caller may hand that redo to the session of the variant that made the step (`handOverRedo(of:)`,
///   `takeRedo(_:)`; decision 330). A session opened later takes the steps of one already open
///   (`seedRoomTypeSteps(_:)`).
/// - A session made with `init(layout:variant:room:profiles:)` has no store and saves nothing.
///
/// Evaluating the full report costs tens of milliseconds in a large room, so a caller on the main actor runs commits
/// off it (decision 250).
public struct EditSession: Sendable {
    /// The most undo steps kept; the oldest is dropped past it.
    public static let maximumUndoSteps = 200

    public let variant: String
    public private(set) var room: PreparedRoom
    /// The profiles a layout's style may name: the playbook's, for the studio.
    public private(set) var profiles: [DesignProfile]
    /// The one of `profiles` the layout names; `nil` when it names none, or one not in `profiles`.
    public private(set) var profile: DesignProfile?
    public private(set) var layout: Layout
    /// `.full`, under `profile`.
    public private(set) var report: RuleReport

    let store: ProjectStore?
    /// The layout the store's file held when this session last read or saved it.
    private var persisted: Layout
    /// The layout the store's file held when this session last read or saved it: a file that still holds it was not
    /// changed by anyone else, which is how the window tells its own save from another Mac's (decision 754).
    public var persistedLayout: Layout { persisted }
    private var undoSteps: [Step] = []
    private var redoSteps: [Step] = []
    /// The layouts this session's commits left, oldest first, at most `undoLimit` of them.
    private var leftLayouts: [(time: Int64, layout: Layout)] = []
    /// `maximumUndoSteps`, smaller in tests.
    var undoLimit = EditSession.maximumUndoSteps

    /// One undoable change: the layouts on either side of it, or a change of the room's type.
    private enum Step: Sendable {
        case layout(name: String, before: Layout, after: Layout)
        case roomType(RoomTypeStep)

        var roomTypeStep: RoomTypeStep? {
            if case .roomType(let step) = self { step } else { nil }
        }

        /// The layout an undo (or, with `undoing` false, a redo) of the step restores; `nil` for a room-type step.
        func restored(undoing: Bool) -> Layout? {
            guard case .layout(_, let before, let after) = self else { return nil }
            return undoing ? before : after
        }

        var name: String {
            switch self {
            case .layout(let name, _, _): name
            case .roomType: EditSession.roomTypeStepName
            }
        }
    }

    /// The Edit menu's name for a change of the room's type.
    public static let roomTypeStepName = "Change Room Type"

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }
    /// "Move armchair-1", "Repair", "Change Room Type", … for the Edit menu; `nil` when there is nothing to undo or
    /// redo.
    public var undoName: String? { undoSteps.last?.name }
    public var redoName: String? { redoSteps.last?.name }
    /// The room-type step Undo would take back next; `nil` when the next undo is a layout step or there is none.
    public var nextUndoRoomTypeStep: RoomTypeStep? { undoSteps.last?.roomTypeStep }
    /// The room-type step Redo would write again next; `nil` when the next redo is a layout step or there is none.
    public var nextRedoRoomTypeStep: RoomTypeStep? { redoSteps.last?.roomTypeStep }

    /// Reads the variant from `store` (validated) and evaluates it.
    public static func open(
        store: ProjectStore, variant: String, room: PreparedRoom, profiles: [DesignProfile]
    ) throws(EditSessionError) -> EditSession {
        let layout: Layout
        do {
            layout = try store.layout(variant: variant)
        } catch {
            throw .store(error)
        }
        return EditSession(layout: layout, variant: variant, room: room, profiles: profiles, store: store)
    }

    /// A session that saves nothing, for previews and tests.
    public init(layout: Layout, variant: String, room: PreparedRoom, profiles: [DesignProfile]) {
        self.init(layout: layout, variant: variant, room: room, profiles: profiles, store: nil)
    }

    private init(
        layout: Layout, variant: String, room: PreparedRoom, profiles: [DesignProfile], store: ProjectStore?
    ) {
        self.variant = variant
        self.room = room
        self.profiles = profiles
        let profile = EditSession.profile(for: layout, in: profiles)
        self.profile = profile
        self.layout = layout
        self.store = store
        persisted = layout
        report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
    }

    /// What `operation` would make of the current layout; changes nothing. A person's turn keeps the yaw asked
    /// (`turnsFreely`, decision 1398), and a person's move may put an item in a closet (decision 1325).
    public func preview(_ operation: EditOperation) -> EditResult {
        applying([operation], request: nil)
    }

    /// The `ignoreFinding` for `identity` as the session's report reads it now, with `note`, made at `date`: a finding
    /// already ignored, or one that came back worse, takes its new note and the value it has now (decision 1404). `nil`
    /// when the finding is gone or cannot be ignored.
    public func ignoreOperation(for identity: FindingIdentity, note: String?, at date: Date) -> EditOperation? {
        guard let finding = report.finding(identity),
            let ignore = IgnoredFinding(
                finding, identity: identity,
                problems: FindingProblems.problems(of: finding, identity: identity, in: room, layout: layout),
                note: note, at: date)
        else { return nil }
        return .ignoreFinding(ignore)
    }

    /// What `operations` make of the current layout. A step that carries a designer conversation's `request` takes its
    /// yaws as `EditResolver` did, the nearest each item may take, so keeping a proposal gives the layout shown;
    /// decision 1398's free turns are for a person's own. Both may leave an item standing in a closet (decision 1325):
    /// a request's edit of a closet's item is the owner's.
    private func applying(_ operations: [EditOperation], request: EditRequestRecord?) -> EditResult {
        EditApplier.apply(
            operations, to: layout, in: room, profile: profile, turnsFreely: request == nil, placesInClosets: true,
            placesAgain: request != nil)
    }

    /// Applies one operation; on success saves the layout, appends one `HistoryEntry` holding `operation` (and
    /// `request`, when the step came from the designer conversation; decision 1202), pushes an undo step and clears
    /// redo. An edit that leaves the layout as it is writes nothing and pushes no step (decision 1773).
    public mutating func apply(
        _ operation: EditOperation, actor: HistoryEntry.Actor = .user, at date: Date = Date(),
        request: EditRequestRecord? = nil
    ) throws(EditSessionError) -> EditOutcome {
        let result = applying([operation], request: request)
        if let refusal = result.refused.first { return .refused(refusal) }
        guard let edited = result.layout else { return .invalid(result.issues) }
        guard edited != layout else { return .applied(ReportDelta(before: report, after: report)) }
        let commit = try commit(edited, operations: [operation], actor: actor, at: date, request: request)
        push(.layout(name: EditSession.stepName(operation), before: commit.previous, after: commit.committed))
        return .applied(commit.change)
    }

    /// Applies several operations as one undoable step named `name`, all or nothing (decision 622): when any is
    /// refused the first refusal is returned and nothing is written, and when the result does not validate, its
    /// issues. On success it saves the layout, appends one `HistoryEntry` per operation, all with one timestamp, as
    /// `replace` records a repair, and pushes one step, so one undo restores every item. One operation is `apply`'s,
    /// unless a `request` came with it: its step keeps `name`, as "Swap sofa-1" for one `setPiece` (decision 1214).
    /// A `request` is carried on every line of the step (decision 1202).
    public mutating func apply(
        _ operations: [EditOperation], named name: String, actor: HistoryEntry.Actor = .user, at date: Date = Date(),
        request: EditRequestRecord? = nil
    ) throws(EditSessionError) -> EditOutcome {
        if operations.count == 1, request == nil { return try apply(operations[0], actor: actor, at: date) }
        let result = applying(operations, request: request)
        if let refusal = result.refused.first { return .refused(refusal) }
        guard let edited = result.layout else { return .invalid(result.issues) }
        guard edited != layout else { return .applied(ReportDelta(before: report, after: report)) }
        let commit = try commit(edited, operations: operations, actor: actor, at: date, request: request)
        push(.layout(name: name, before: commit.previous, after: commit.committed))
        return .applied(commit.change)
    }

    /// Replaces the layout with `layout` (validated), such as a repair's result, as one undoable step named `name`;
    /// history records `LayoutDiff.operations(from:to:)`, one entry each, with `actor`. A layout equal to the current
    /// one changes nothing and pushes no step.
    public mutating func replace(
        with layout: Layout, named name: String, actor: HistoryEntry.Actor, at date: Date = Date()
    ) throws(EditSessionError) -> EditOutcome {
        try replace(with: layout, named: name, actor: actor, at: date, reversal: nil)
    }

    private mutating func replace(
        with layout: Layout, named name: String, actor: HistoryEntry.Actor, at date: Date,
        reversal: HistoryEntry.Reversal?
    ) throws(EditSessionError) -> EditOutcome {
        let valid: Layout
        do {
            valid = try layout.validated(in: room.room)
        } catch {
            return .invalid(error.issues)
        }
        guard valid != self.layout else { return .applied(ReportDelta(before: report, after: report)) }
        let operations = LayoutDiff.operations(from: self.layout, to: valid)
        let commit = try commit(valid, operations: operations, actor: actor, at: date, reversal: reversal)
        push(.layout(name: name, before: commit.previous, after: commit.committed))
        return .applied(commit.change)
    }

    /// Set by an undo or redo that dropped a step the room no longer matches or allows, saying so; `nil` after any other
    /// undo or redo.
    public private(set) var droppedStepNotice: String?

    /// The notice of an undo that dropped a stale room-type step.
    public static let staleUndoNotice = "The room's type has changed since; nothing to undo."
    /// The notice of a redo that dropped a stale room-type step.
    public static let staleRedoNotice = "The room's type has changed since; nothing to redo."

    /// The notice of an undo that dropped a step whose layout the room no longer allows (decision 1562).
    public static let unfitUndoNotice = "The room has changed since, so that step can't be undone. It was skipped."
    /// The notice of a redo that dropped such a step.
    public static let unfitRedoNotice = "The room has changed since, so that step can't be redone. It was skipped."

    /// Whether `layout` still validates in the session's room, as a save requires.
    private func roomAllows(_ layout: Layout) -> Bool {
        (try? layout.validated(in: room.room)) != nil
    }

    /// Drops the next layout step when the room no longer allows the layout it restores, such as a covering proposed on
    /// a door that has lost its glass, with the layout steps after it that the room does not allow either or that would
    /// now change nothing. Writes nothing, and says so in `droppedStepNotice`. `false`, dropping nothing, when the room
    /// allows the step (decision 1562).
    private mutating func dropUnfitSteps(undoing: Bool) -> Bool {
        let steps: WritableKeyPath<EditSession, [Step]> = undoing ? \.undoSteps : \.redoSteps
        guard let first = self[keyPath: steps].last?.restored(undoing: undoing), !roomAllows(first)
        else { return false }
        self[keyPath: steps].removeLast()
        while let next = self[keyPath: steps].last?.restored(undoing: undoing),
            !roomAllows(next) || LayoutDiff.operations(from: layout, to: next).isEmpty
        {
            self[keyPath: steps].removeLast()
        }
        droppedStepNotice = undoing ? EditSession.unfitUndoNotice : EditSession.unfitRedoNotice
        return true
    }

    /// Restores the layout before the last step, saves it, and records the diff with actor `.user`. `false` when there
    /// is nothing to undo. A room-type step writes its earlier type only while the room still holds the type it set;
    /// when the room holds another (changed since in another variant, or on disk), the step is dropped, writing
    /// nothing, the session takes the room's type, and `droppedStepNotice` says so, so the steps beneath stay
    /// reachable. A layout step the room no longer allows is dropped likewise (decision 1562).
    @discardableResult
    public mutating func undo(at date: Date = Date()) throws(EditSessionError) -> Bool {
        droppedStepNotice = nil
        guard let step = undoSteps.last else { return false }
        if dropUnfitSteps(undoing: true) { return true }
        switch step {
        case .layout(_, let before, _):
            _ = try commit(
                before, operations: LayoutDiff.operations(from: layout, to: before), at: date, reversal: .undo)
        case .roomType(let change):
            guard try swapRoomType(to: change.before, expecting: change.after, at: date, reversal: .undo) else {
                undoSteps.removeLast()
                droppedStepNotice = EditSession.staleUndoNotice
                roomTypeEvent = .dropped(change, now: room.room.roomType)
                return true
            }
            roomTypeEvent = .undone(change)
        }
        undoSteps.removeLast()
        redoSteps.append(step)
        return true
    }

    /// Restores the layout after the last undone step, saves it, and records the diff with actor `.user`. `false` when
    /// there is nothing to redo. A room-type step writes its later type only while the room still holds the type it
    /// replaced; otherwise it is dropped as `undo` drops one, as is a layout step the room no longer allows.
    @discardableResult
    public mutating func redo(at date: Date = Date()) throws(EditSessionError) -> Bool {
        droppedStepNotice = nil
        guard let step = redoSteps.last else { return false }
        if dropUnfitSteps(undoing: false) { return true }
        switch step {
        case .layout(_, _, let after):
            _ = try commit(
                after, operations: LayoutDiff.operations(from: layout, to: after), at: date, reversal: .redo)
        case .roomType(let change):
            guard try swapRoomType(to: change.after, expecting: change.before, at: date, reversal: .redo) else {
                redoSteps.removeLast()
                droppedStepNotice = EditSession.staleRedoNotice
                roomTypeEvent = .dropped(change, now: room.room.roomType)
                return true
            }
            roomTypeEvent = .changed(change)
        }
        redoSteps.removeLast()
        undoSteps.append(step)
        return true
    }

    // MARK: Going back to a step

    /// The Edit menu's name for a layout put back as it stood after an earlier step.
    public static let restoreStepName = "Restore Earlier Layout"

    /// The layout as it stood after the step of this session whose history lines are dated `date`; `nil` for a step the
    /// session did not make, or made too many steps ago.
    public func layout(afterStepAt date: Date) -> Layout? {
        let time = EditSession.historyTime(date)
        return leftLayouts.last { $0.time == time }?.layout
    }

    /// Puts the layout back as it stood after the step dated `date`, as one undoable step named `restoreStepName` that
    /// history records by what it changes, marked `restore` (decisions 1772 and 1773). The room is left as it is, and no
    /// line is taken from the history. `.invalid`, writing nothing, when the room has changed so that the layout no
    /// longer fits it; `nil`, writing nothing, when the session does not hold that layout.
    public mutating func restore(
        toStepAt date: Date, at now: Date = Date()
    ) throws(EditSessionError) -> EditOutcome? {
        guard let earlier = layout(afterStepAt: date) else { return nil }
        return try replace(with: earlier, named: EditSession.restoreStepName, actor: .user, at: now, reversal: .restore)
    }

    /// A date as a history line keeps it, in milliseconds.
    private static func historyTime(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    // MARK: The room's type

    /// Gives the room the type `roomType` as one undoable step, "Change Room Type": writes it to `room.json` and
    /// appends its history line when the session has a store, then rescores the layout, so anything that reads the
    /// type reads the new one. `nil`, and no step, when the room already has that type. Throws
    /// `.store(.roomTypeChanged)` when the file holds another type than this session's room.
    public mutating func setRoomType(_ roomType: RoomType, at date: Date = Date()) throws(EditSessionError)
        -> EditOutcome?
    {
        let before = room.room.roomType
        guard roomType != before else { return nil }
        let change = try commitRoomType(roomType, expecting: before, at: date)
        let step = RoomTypeStep(before: before, after: roomType, variant: variant)
        push(.roomType(step))
        roomTypeEvent = .changed(step)
        return .applied(change)
    }

    /// What the last change, undo, redo or drop of a room-type step did, until taken; for the room's other sessions.
    private var roomTypeEvent: RoomTypeEvent?

    /// The room-type event of the calls since the last take, and clears it: the caller hands it to every other open
    /// session of the room through `adopt(_:)`.
    public mutating func takeRoomTypeEvent() -> RoomTypeEvent? {
        defer { roomTypeEvent = nil }
        return roomTypeEvent
    }

    /// Takes a room-type event of another session of the same room: the room gets the type it left, and the step goes
    /// on this session's undo stack (a change or a redo, clearing any room-type step waiting to be redone here, which
    /// it supersedes) or comes off it (an undo or a drop). Layout steps are untouched, nothing is saved, and the layout
    /// is rescored when the type changes.
    public mutating func adopt(_ event: RoomTypeEvent) {
        switch event {
        case .changed(let step):
            adoptRoomType(step.after)
            undoSteps.removeAll { $0.roomTypeStep?.id == step.id }
            redoSteps.removeAll { $0.roomTypeStep != nil }
            undoSteps.append(.roomType(step))
            trimUndo()
        case .undone(let step):
            adoptRoomType(step.before)
            undoSteps.removeAll { $0.roomTypeStep?.id == step.id }
        case .dropped(let step, let roomType):
            adoptRoomType(roomType)
            undoSteps.removeAll { $0.roomTypeStep?.id == step.id }
            redoSteps.removeAll { $0.roomTypeStep?.id == step.id }
        }
    }

    /// Gives up the room-type step `step` waiting to be redone here, the last one undone, so the session of the
    /// variant that made it can take it (`takeRedo(_:)`; decision 330). `false`, and nothing changed, when it is not
    /// the step on top of the redo stack.
    @discardableResult
    public mutating func handOverRedo(of step: RoomTypeStep) -> Bool {
        guard redoSteps.last?.roomTypeStep?.id == step.id else { return false }
        redoSteps.removeLast()
        return true
    }

    /// Puts the room-type step `step`, undone in another session of the room, on this session's redo stack, so Redo
    /// here writes it again (decision 330). The room already holds its `before`, which the undo's event gave here.
    public mutating func takeRedo(_ step: RoomTypeStep) {
        redoSteps.append(.roomType(step))
    }

    /// The room-type steps on the undo stack, oldest first, for a session of the room opened later.
    public var roomTypeSteps: [RoomTypeStep] {
        undoSteps.compactMap(\.roomTypeStep)
    }

    /// Gives a session just opened the room's undoable room-type steps (`roomTypeSteps` of a session already open), so
    /// Undo reaches them here too. Nothing once the session has steps of its own.
    public mutating func seedRoomTypeSteps(_ steps: [RoomTypeStep]) {
        guard undoSteps.isEmpty, redoSteps.isEmpty else { return }
        undoSteps = steps.map { .roomType($0) }
        trimUndo()
    }

    /// Takes a type another session of the same room wrote: the room gets `roomType` and the layout is rescored, with
    /// nothing saved and no step pushed.
    public mutating func adoptRoomType(_ roomType: RoomType) {
        guard roomType != room.room.roomType else { return }
        room = room.withRoomType(roomType)
        report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
    }

    /// Takes a room that changed by an answer (decision 363): the session's prepared room becomes `room`, its layout is
    /// checked against it and rescored, with nothing saved and no step pushed. Throws `.store(.invalid(…))` when the
    /// layout does not validate in it, leaving the session as it was.
    public mutating func adoptRoom(_ next: PreparedRoom) throws(EditSessionError) {
        do {
            _ = try layout.validated(in: next.room)
        } catch {
            throw .store(.invalid(file: "designs/\(variant).json", reason: error.description))
        }
        room = next
        report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
    }

    /// Takes the profiles of a playbook read again (decision 1250): the layout is rescored when the profile it names
    /// changed, with nothing saved and no step pushed, so undo and redo go on as they were.
    public mutating func adoptProfiles(_ next: [DesignProfile]) {
        profiles = next
        let nextProfile = EditSession.profile(for: layout, in: next)
        guard nextProfile != profile else { return }
        profile = nextProfile
        report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
    }

    /// A compare-and-swap of the room's type for undo and redo: writes `roomType` when the room holds `expected` and
    /// returns `true`; returns `false`, writing nothing, when it holds another type, which the session then takes.
    private mutating func swapRoomType(
        to roomType: RoomType, expecting expected: RoomType, at date: Date, reversal: HistoryEntry.Reversal
    ) throws(EditSessionError) -> Bool {
        do throws(EditSessionError) {
            _ = try commitRoomType(roomType, expecting: expected, at: date, reversal: reversal)
            return true
        } catch .store(.roomTypeChanged(_, let found)) {
            if let found = RoomType(rawValue: found) { adoptRoomType(found) }
            return false
        }
    }

    /// Writes `roomType` when the room holds `expected` (the file, with a store; the session's room, without) and
    /// appends its history line, then rescores; everything that can throw happens first. Throws
    /// `.store(.roomTypeChanged)` when it holds another. When the line cannot be appended, the earlier type is written
    /// back and the error thrown, or `unconfirmedSave` when that fails too, as a layout's commit does.
    private mutating func commitRoomType(
        _ roomType: RoomType, expecting expected: RoomType, at date: Date, reversal: HistoryEntry.Reversal? = nil
    ) throws(EditSessionError) -> ReportDelta {
        if let store {
            do throws(ProjectStoreError) {
                try store.setRoomType(roomType, expecting: expected)
            } catch {
                throw .store(error)
            }
            do throws(ProjectStoreError) {
                try store.append(
                    HistoryEntry(
                        timestamp: date, variant: variant, roomType: RoomTypeChange(from: expected, to: roomType),
                        actor: .user, reversal: reversal))
            } catch {
                let failure = error
                do throws(ProjectStoreError) {
                    try store.setRoomType(expected, expecting: roomType)
                } catch _ {
                    throw .unconfirmedSave(failure)
                }
                throw .store(failure)
            }
        } else if room.room.roomType != expected {
            throw .store(.roomTypeChanged(expected: expected.rawValue, found: room.room.roomType.rawValue))
        }
        let next = room.withRoomType(roomType)
        let nextReport = RuleCatalog.standard.evaluate(prepared: next, layout: layout, mode: .full, profile: profile)
        let change = ReportDelta(before: report, after: nextReport)
        room = next
        report = nextReport
        return change
    }

    // MARK: Committing

    /// Saves `next`, records `operations` and makes the layout as stored the session's layout, with its full report.
    /// Everything that can throw happens before the session changes.
    private mutating func commit(
        _ next: Layout, operations: [EditOperation], actor: HistoryEntry.Actor = .user, at date: Date,
        request: EditRequestRecord? = nil, reversal: HistoryEntry.Reversal? = nil
    ) throws(EditSessionError) -> (previous: Layout, committed: Layout, change: ReportDelta) {
        var committed = next
        if let store {
            committed = try persist(
                next, operations: operations, actor: actor, at: date, request: request, reversal: reversal, in: store)
        }
        let nextProfile = EditSession.profile(for: committed, in: profiles)
        let nextReport = RuleCatalog.standard.evaluate(
            prepared: room, layout: committed, mode: .full, profile: nextProfile)
        let change = ReportDelta(before: report, after: nextReport)
        let previous = layout
        layout = committed
        profile = nextProfile
        report = nextReport
        persisted = committed
        leftLayouts.append((EditSession.historyTime(date), committed))
        if leftLayouts.count > undoLimit { leftLayouts.removeFirst(leftLayouts.count - undoLimit) }
        return (previous, committed, change)
    }

    /// Saves `next` and appends the history; returns the layout as the store now holds it.
    private func persist(
        _ next: Layout, operations: [EditOperation], actor: HistoryEntry.Actor, at date: Date,
        request: EditRequestRecord?, reversal: HistoryEntry.Reversal?, in store: ProjectStore
    ) throws(EditSessionError) -> Layout {
        // A compare-and-swap in the store, under its lock, so nothing can save between the check and the write
        // (decision 750).
        do throws(ProjectStoreError) {
            try store.save(layout: next, variant: variant, expecting: persisted)
        } catch .layoutChanged {
            throw .changedOnDisk(variant: variant)
        } catch {
            throw .store(error)
        }
        do throws(ProjectStoreError) {
            let stored = try store.layout(variant: variant)
            // One write for the step's lines, so a failure records none of them (decision 625).
            try store.append(
                operations.map {
                    HistoryEntry(
                        timestamp: date, variant: variant, operation: $0, actor: actor, request: request,
                        reversal: reversal)
                })
            return stored
        } catch {
            // Put the earlier layout back, so the file matches the session that is left as it was.
            let failure = error
            do throws(ProjectStoreError) {
                try store.save(layout: persisted, variant: variant)
            } catch _ {
                throw .unconfirmedSave(failure)
            }
            throw .store(failure)
        }
    }

    /// The one of `profiles` that `layout`'s provenance names; `nil` when it names none or one not among them.
    public static func profile(for layout: Layout, in profiles: [DesignProfile]) -> DesignProfile? {
        guard let id = layout.provenance.profileID else { return nil }
        return profiles.first { $0.id == id }
    }

    private mutating func push(_ step: Step) {
        undoSteps.append(step)
        trimUndo()
        redoSteps.removeAll()
    }

    private mutating func trimUndo() {
        if undoSteps.count > undoLimit { undoSteps.removeFirst(undoSteps.count - undoLimit) }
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
        case .setProfile: "Change Style"
        case .setPiece(let itemID, let piece):
            piece == nil ? "Clear Piece from \(itemID)" : "Choose Piece for \(itemID)"
        case .setSurfaces: "Proposed Finishes"
        case .setCoverings: "Proposed Coverings"
        case .ignoreFinding(let ignore): "Ignore \(RuleCatalog.displayName(of: ignore.identity.ruleID))"
        case .restoreFinding(let identity): "Restore \(RuleCatalog.displayName(of: identity.ruleID))"
        case .setZonePurpose(let zoneID, let purpose): "Set \(zoneID) to \(purposeName(purpose))"
        case .stand(let itemID, let supportID, _): "Stand \(itemID) on \(supportID ?? "the Floor")"
        case .setSeatHeight(let itemID, _): "Set Seat Height of \(itemID)"
        }
    }

    /// A zone purpose as a step's name shows it: "Reading", "Media".
    static func purposeName(_ purpose: ZonePurpose) -> String {
        purpose.rawValue.prefix(1).uppercased() + purpose.rawValue.dropFirst()
    }
}

/// A change of the room's type as an undo step, which every open session of the room holds (decision 291).
public struct RoomTypeStep: Sendable, Equatable {
    /// Tells the step apart from another change between the same two types.
    public let id: UUID
    public let before: RoomType
    public let after: RoomType
    /// The variant whose session made the change, which an undo or redo elsewhere shows (decision 330); `nil` when
    /// unknown.
    public let variant: String?

    public init(id: UUID = UUID(), before: RoomType, after: RoomType, variant: String? = nil) {
        self.id = id
        self.before = before
        self.after = after
        self.variant = variant
    }
}

/// What a session did to a room-type step, for the room's other sessions to take (`EditSession.adopt(_:)`).
public enum RoomTypeEvent: Sendable, Equatable {
    /// The step was made or redone: the room holds its `after`.
    case changed(RoomTypeStep)
    /// The step was undone: the room holds its `before`.
    case undone(RoomTypeStep)
    /// The step was dropped as stale, writing nothing: the room holds `now`.
    case dropped(RoomTypeStep, now: RoomType)

    /// The step the event is about.
    public var step: RoomTypeStep {
        switch self {
        case .changed(let step), .undone(let step), .dropped(let step, _): step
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
    /// The edit is on disk, but its history was not recorded in full and the earlier layout could not be put back:
    /// open the variant again. The error is the one that stopped the history.
    case unconfirmedSave(ProjectStoreError)

    public var description: String {
        switch self {
        case .store(let error):
            error.description
        case .changedOnDisk(let variant):
            "Variant '\(variant)' changed on disk since it was opened; open it again to see the change."
        case .unconfirmedSave(let error):
            "Your edit is on disk, but its history could not be recorded (\(error.description)) and the earlier layout "
                + "could not be put back; open the variant again."
        }
    }
}
