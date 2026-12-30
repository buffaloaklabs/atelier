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
///   it. The session that changes, undoes, redoes or drops the step reports it as a `RoomEvent`
///   (`takeRoomEvent()`), and the caller hands it to the room's other sessions (`adopt(_:)`): a change or redo
///   puts the step on their undo stacks, an undo or a drop takes it off. Only the session that undid a step can redo
///   it, and the caller may hand that redo to the session of the variant that made the step (`handOverRedo(of:)`,
///   `takeRedo(_:)`; decision 330). A session opened later takes the steps of one already open
///   (`seedRoomSteps(_:)`).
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

    /// One undoable change: the layouts on either side of it, or a change of the room itself.
    private enum Step: Sendable {
        case layout(name: String, before: Layout, after: Layout, proposalID: UUID? = nil)
        case room(RoomStep)

        var roomStep: RoomStep? {
            if case .room(let step) = self { step } else { nil }
        }

        /// The layout an undo (or, with `undoing` false, a redo) of the step restores; `nil` for a room-type step.
        func restored(undoing: Bool) -> Layout? {
            guard case .layout(_, let before, let after, _) = self else { return nil }
            return undoing ? before : after
        }

        var name: String {
            switch self {
            case .layout(let name, _, _, _): name
            case .room(let step): step.name
            }
        }
    }

    /// The Edit menu's name for a change of the room's type.
    public static let roomTypeStepName = "Change Room Type"

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }
    /// How many steps Undo can take back, the room's among them.
    public var undoCount: Int { undoSteps.count }
    /// "Move armchair-1", "Repair", "Change Room Type", … for the Edit menu; `nil` when there is nothing to undo or
    /// redo.
    public var undoName: String? { undoSteps.last?.name }
    public var redoName: String? { redoSteps.last?.name }
    /// The room-type step Undo would take back next; `nil` when the next undo is a layout step or there is none.
    public var nextUndoRoomStep: RoomStep? { undoSteps.last?.roomStep }
    /// The room-type step Redo would write again next; `nil` when the next redo is a layout step or there is none.
    public var nextRedoRoomStep: RoomStep? { redoSteps.last?.roomStep }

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
    /// A `request` is carried on every line of the step (decision 1202), and `proposalID` names the proposal the step
    /// keeps, for `takeProposalReversal()`.
    public mutating func apply(
        _ operations: [EditOperation], named name: String, actor: HistoryEntry.Actor = .user, at date: Date = Date(),
        request: EditRequestRecord? = nil, proposalID: UUID? = nil
    ) throws(EditSessionError) -> EditOutcome {
        if operations.count == 1, request == nil { return try apply(operations[0], actor: actor, at: date) }
        let result = applying(operations, request: request)
        if let refusal = result.refused.first { return .refused(refusal) }
        guard let edited = result.layout else { return .invalid(result.issues) }
        guard edited != layout else { return .applied(ReportDelta(before: report, after: report)) }
        let commit = try commit(edited, operations: operations, actor: actor, at: date, request: request)
        push(.layout(name: name, before: commit.previous, after: commit.committed, proposalID: proposalID))
        return .applied(commit.change)
    }

    /// Replaces the layout with `layout` (validated), such as a repair's result, as one undoable step named `name`;
    /// history records `LayoutDiff.operations(from:to:)`, one entry each, with `actor`. A layout equal to the current
    /// one changes nothing and pushes no step. A `request` is carried on every line, as `apply` does.
    public mutating func replace(
        with layout: Layout, named name: String, actor: HistoryEntry.Actor, at date: Date = Date(),
        request: EditRequestRecord? = nil
    ) throws(EditSessionError) -> EditOutcome {
        try replace(with: layout, named: name, actor: actor, at: date, request: request, reversal: nil)
    }

    private mutating func replace(
        with layout: Layout, named name: String, actor: HistoryEntry.Actor, at date: Date,
        request: EditRequestRecord? = nil, reversal: HistoryEntry.Reversal?
    ) throws(EditSessionError) -> EditOutcome {
        let valid: Layout
        do {
            valid = try layout.validated(in: room.room)
        } catch {
            return .invalid(error.issues)
        }
        guard valid != self.layout else { return .applied(ReportDelta(before: report, after: report)) }
        let operations = LayoutDiff.operations(from: self.layout, to: valid)
        let commit = try commit(
            valid, operations: operations, actor: actor, at: date, request: request, reversal: reversal)
        push(.layout(name: name, before: commit.previous, after: commit.committed))
        return .applied(commit.change)
    }

    /// Set by an undo or redo that dropped a step the room no longer matches or allows, saying so; `nil` after any other
    /// undo or redo.
    public private(set) var droppedStepNotice: String?

    /// Set by an undo or redo of a change to the room's built-ins after which a layout newly fails a hard rule, naming it
    /// (decision 1911); `nil` after any other.
    public private(set) var roomStepNotice: String?

    /// The notice of an undo that dropped a stale room-type step.
    public static let staleUndoNotice = "The room's type has changed since; nothing to undo."
    /// The notice of a redo that dropped a stale room-type step.
    public static let staleRedoNotice = "The room's type has changed since; nothing to redo."

    /// The notice of an undo that dropped a step whose layout the room no longer allows (decision 1562), or a change of its
    /// built-ins it has moved past (decision 1911).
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

    /// The kept proposal the last undo took back or the last redo put on again, until taken.
    private var proposalReversal: (id: UUID, undone: Bool)?

    /// The proposal whose step the calls since the last take undid (`undone`) or redid, and clears it, so its card says
    /// so (decision 2084).
    public mutating func takeProposalReversal() -> (id: UUID, undone: Bool)? {
        defer { proposalReversal = nil }
        return proposalReversal
    }

    /// Restores the layout before the last step, saves it, and records the diff with actor `.user`. `false` when there
    /// is nothing to undo. A room-type step writes its earlier type only while the room still holds the type it set;
    /// when the room holds another (changed since in another variant, or on disk), the step is dropped, writing
    /// nothing, the session takes the room's type, and `droppedStepNotice` says so, so the steps beneath stay
    /// reachable. A layout step the room no longer allows is dropped likewise (decision 1562).
    @discardableResult
    public mutating func undo(at date: Date = Date()) throws(EditSessionError) -> Bool {
        droppedStepNotice = nil
        roomStepNotice = nil
        guard let step = undoSteps.last else { return false }
        if dropUnfitSteps(undoing: true) { return true }
        switch step {
        case .layout(_, let before, _, let proposalID):
            _ = try commit(
                before, operations: LayoutDiff.operations(from: layout, to: before), at: date, reversal: .undo)
            if let proposalID { proposalReversal = (proposalID, true) }
        case .room(let change):
            guard try swap(change, undoing: true, at: date) else {
                undoSteps.removeLast()
                return true
            }
            roomEvent = .undone(change)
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
        roomStepNotice = nil
        guard let step = redoSteps.last else { return false }
        if dropUnfitSteps(undoing: false) { return true }
        switch step {
        case .layout(_, _, let after, let proposalID):
            _ = try commit(
                after, operations: LayoutDiff.operations(from: layout, to: after), at: date, reversal: .redo)
            if let proposalID { proposalReversal = (proposalID, false) }
        case .room(let change):
            guard try swap(change, undoing: false, at: date) else {
                redoSteps.removeLast()
                return true
            }
            roomEvent = .changed(change)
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
        let step = RoomStep(change: .type(before: before, after: roomType), variant: variant)
        push(.room(step))
        roomEvent = .changed(step)
        return .applied(change)
    }

    /// What the last change, undo, redo or drop of a room-type step did, until taken; for the room's other sessions.
    private var roomEvent: RoomEvent?

    /// The room-type event of the calls since the last take, and clears it: the caller hands it to every other open
    /// session of the room through `adopt(_:)`.
    public mutating func takeRoomEvent() -> RoomEvent? {
        defer { roomEvent = nil }
        return roomEvent
    }

    /// Takes a room-type event of another session of the same room: the room gets the type it left, and the step goes
    /// on this session's undo stack (a change or a redo, clearing any room-type step waiting to be redone here, which
    /// it supersedes) or comes off it (an undo or a drop). Layout steps are untouched, nothing is saved, and the layout
    /// is rescored when the type changes.
    public mutating func adopt(_ event: RoomEvent) {
        switch event {
        case .changed(let step):
            if case .type(_, let after) = step.change { adoptRoomType(after) }
            undoSteps.removeAll { $0.roomStep?.id == step.id }
            redoSteps.removeAll { $0.roomStep?.changesType == step.changesType }
            undoSteps.append(.room(step))
            trimUndo()
        case .undone(let step):
            if case .type(let before, _) = step.change { adoptRoomType(before) }
            undoSteps.removeAll { $0.roomStep?.id == step.id }
        case .dropped(let step, let roomType):
            if step.changesType { adoptRoomType(roomType) }
            undoSteps.removeAll { $0.roomStep?.id == step.id }
            redoSteps.removeAll { $0.roomStep?.id == step.id }
        }
    }

    /// Gives up the room-type step `step` waiting to be redone here, the last one undone, so the session of the
    /// variant that made it can take it (`takeRedo(_:)`; decision 330). `false`, and nothing changed, when it is not
    /// the step on top of the redo stack.
    @discardableResult
    public mutating func handOverRedo(of step: RoomStep) -> Bool {
        guard redoSteps.last?.roomStep?.id == step.id else { return false }
        redoSteps.removeLast()
        return true
    }

    /// Puts the room-type step `step`, undone in another session of the room, on this session's redo stack, so Redo
    /// here writes it again (decision 330). The room already holds its `before`, which the undo's event gave here.
    public mutating func takeRedo(_ step: RoomStep) {
        redoSteps.append(.room(step))
    }

    /// The room-type steps on the undo stack, oldest first, for a session of the room opened later.
    public var roomSteps: [RoomStep] {
        undoSteps.compactMap(\.roomStep)
    }

    /// Gives a session just opened the room's undoable steps of its own, its type and its built-ins (`roomSteps` of a session already open), so
    /// Undo reaches them here too. Nothing once the session has steps of its own.
    public mutating func seedRoomSteps(_ steps: [RoomStep]) {
        guard undoSteps.isEmpty, redoSteps.isEmpty else { return }
        undoSteps = steps.map { .room($0) }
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

    /// Writes the room as it was before `step`, or with `undoing` false as it was after it. `false`, writing nothing, when
    /// the room is no longer as the step left it: `droppedStepNotice` and `roomEvent` then say the step was dropped.
    private mutating func swap(_ step: RoomStep, undoing: Bool, at date: Date) throws(EditSessionError) -> Bool {
        let reversal: HistoryEntry.Reversal = undoing ? .undo : .redo
        let swapped: Bool
        switch step.change {
        case .type(let before, let after):
            swapped = try swapRoomType(
                to: undoing ? before : after, expecting: undoing ? after : before, at: date, reversal: reversal)
            if !swapped { droppedStepNotice = undoing ? EditSession.staleUndoNotice : EditSession.staleRedoNotice }
        case .builtIns(let change):
            swapped = try swapBuiltIns(change, undoing: undoing, at: date, reversal: reversal)
            if !swapped { droppedStepNotice = undoing ? EditSession.unfitUndoNotice : EditSession.unfitRedoNotice }
        }
        if !swapped { roomEvent = .dropped(step, now: room.room.roomType) }
        return swapped
    }

    /// A compare-and-swap of the built-ins `change` names, over the room as the file holds it now, so what else changed in
    /// it stays (decision 1911). `false`, writing nothing, when one of them is no longer as the change left it, when what
    /// it stood against has another shape, or when a layout would no longer validate, such as one that has since taken its
    /// focal point there.
    private mutating func swapBuiltIns(
        _ change: BuiltInStep, undoing: Bool, at date: Date, reversal: HistoryEntry.Reversal
    ) throws(EditSessionError) -> Bool {
        let current: Room
        do throws(ProjectStoreError) {
            current = try store?.room() ?? room.room
        } catch {
            throw .store(error)
        }
        guard let next = try? change.applied(to: current, undoing: undoing)?.validated(),
            (try? layout.validated(in: next)) != nil, var prepared = try? PreparedRoom(next)
        else { return false }
        var failing: [String] = []
        if let store {
            failing = BuiltInChanges.newlyFailing(
                from: current, to: next, layouts: BuiltInChanges.layouts(in: store)
            ).map(store.displayName(ofVariant:))
            do throws(ProjectStoreError) {
                try store.replaceRoom(
                    with: next, expecting: current,
                    recording: change.answers(undoing: undoing).map {
                        HistoryEntry(
                            timestamp: date, variant: variant, roomAnswer: $0, actor: .user, reversal: reversal)
                    })
            } catch .layoutInvalidated {
                return false
            } catch .unconfirmedSave(let failure) {
                throw .unconfirmedSave(failure)
            } catch {
                throw .store(error)
            }
            if let stored = try? store.room(), let read = try? PreparedRoom(stored) { prepared = read }
        }
        room = prepared
        report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
        roomStepNotice = BuiltInText.nowFails(failing)
        return true
    }

    /// Puts a change of the room's built-ins, already written and taken by this session (`adoptRoom(_:)`), on its undo
    /// stack as its newest step (decision 1911).
    public mutating func pushRoomStep(_ step: RoomStep) {
        push(.room(step))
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
