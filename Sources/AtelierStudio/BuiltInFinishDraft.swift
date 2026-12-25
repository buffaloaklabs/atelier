import AtelierCore
import Foundation

/// The built-ins' part of the finish sheet while it is up (decision 1377): how far the finish reaches, the form, and
/// whether Clear was chosen. The sheet only binds to it.
public struct BuiltInFinishDraft: Sendable, Equatable {
    /// The draft's own, new for each sheet opened.
    public let id = UUID()
    /// How often the scope was changed or the form cleared: what was read for the form before that is not for it.
    private var turn = 0
    /// The feature whose scopes the sheet offers.
    public let featureID: String
    /// The scope chosen; `nil` until one is.
    public private(set) var reach: FeatureFinishScope.Reach?
    /// The finish being entered; `nil` when the scope has none or several, and after Clear. Never the designer's,
    /// whatever fills it, since a room records what is there.
    public var form: FinishForm? { didSet { form?.dropDesignersMark() } }
    /// Whether the form was brought from another scope: it is the owner's for this one, whatever it holds by now.
    private var isCarried = false
    /// Whether Clear was chosen for the scope, so Save writes no finish. Without it an empty form is nothing to save.
    public private(set) var isCleared = false

    /// The form as something slow was started for it: a page read, a photo sampled. Once the scope changed, the form was
    /// cleared or another sheet opened, the draft's `ticket` is another one, and the result changes nothing.
    public struct Ticket: Sendable, Hashable {
        let draft: UUID
        let turn: Int
    }

    /// The ticket of the form as it stands.
    public var ticket: Ticket { Ticket(draft: id, turn: turn) }

    /// What Save writes: `finish`, or `nil` to clear, for every feature of `scope`.
    public struct Save: Sendable, Equatable {
        public var finish: SurfaceFinish?
        public var scope: FeatureFinishScope
    }

    /// A draft over the finish the scope `reach` has in `room`.
    public init(featureID: String, reach: FeatureFinishScope.Reach? = nil, in room: Room) {
        self.featureID = featureID
        self.reach = reach
        load(from: room)
    }

    /// The scope chosen in `room`, or the narrowest when none was chosen yet; `nil` when the feature or the chosen reach
    /// is gone.
    public func scope(in room: Room) -> FeatureFinishScope? {
        let scopes = BuiltInFinishes.scopes(for: featureID, in: room)
        guard let reach else { return scopes.first }
        return scopes.first { $0.reach == reach }
    }

    /// Chooses another scope. A finish the owner entered is kept for it, without the image of the finish it was loaded
    /// with; otherwise the scope's own is loaded. A Clear chosen for the scope before is taken back.
    public mutating func select(_ reach: FeatureFinishScope.Reach, in room: Room) {
        guard reach != self.reach else { return }
        self.reach = reach
        turn += 1
        isCleared = false
        guard isEdited else {
            load(from: room)
            return
        }
        form?.image = nil
        isCarried = true
    }

    /// Clear, and Clear All over a mixed scope.
    public mutating func clear() {
        form = nil
        turn += 1
        isCarried = false
        isCleared = true
    }

    /// Takes `room`, read again after another writer's change (decision 1850): a finish the owner entered, or a Clear
    /// they chose, stays; otherwise the scope's own is loaded again. Whether something of the owner's stayed.
    public mutating func takeFreshRoom(_ room: Room) -> Bool {
        guard !isEdited, !isCleared, form == nil || form?.original != nil else { return true }
        turn += 1
        load(from: room)
        return false
    }

    /// Set a Finish: an empty form.
    public mutating func setFinish() {
        form = FinishForm(nil)
        isCarried = false
        isCleared = false
    }

    /// Whether the form holds anything but the finish it was loaded with, or was brought from another scope.
    public var isEdited: Bool { form.map { isCarried || $0 != FinishForm($0.original) } ?? false }

    /// The finish the form makes, `nil` without one. An edited form makes one with no image: a built-in's form takes
    /// none, and the image it was loaded with belongs to the finish before the edit.
    public func finish() -> Result<SurfaceFinish?, FinishFormError> {
        guard var form else { return .success(nil) }
        if isEdited { form.image = nil }
        return form.finish().map { Optional($0) }
    }

    /// What Save writes in `room`; `nil`, and Save off, when the scope is gone, the form holds a mistake, or there is
    /// neither a form nor a Clear.
    public func save(in room: Room) -> Save? {
        guard let scope = scope(in: room), form != nil || isCleared, case .success(let finish) = finish() else {
            return nil
        }
        return Save(finish: finish, scope: scope)
    }

    /// What the scope reads while there is no form: what it is finished in now, or nothing after Clear; `nil` when it is
    /// gone.
    public func shown(in room: Room) -> BuiltInRow.Finish? {
        guard let scope = scope(in: room) else { return nil }
        return isCleared ? .notSet : BuiltInFinishes.finish(of: scope, in: room)
    }

    private mutating func load(from room: Room) {
        isCarried = false
        guard let scope = scope(in: room), case .one(let finish) = BuiltInFinishes.finish(of: scope, in: room) else {
            form = nil
            return
        }
        form = FinishForm(finish)
    }
}
