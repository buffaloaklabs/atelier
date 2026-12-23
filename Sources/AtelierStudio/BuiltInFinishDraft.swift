import AtelierCore

/// The built-ins' part of the finish sheet while it is up (decision 1377): how far the finish reaches, the form, and
/// whether Clear was chosen. The sheet only binds to it.
public struct BuiltInFinishDraft: Sendable, Equatable {
    /// The feature whose scopes the sheet offers.
    public let featureID: String
    /// The scope chosen; `nil` until one is.
    public private(set) var reach: FeatureFinishScope.Reach?
    /// The finish being entered; `nil` when the scope has none or several, and after Clear.
    public var form: FinishForm?
    /// Whether Clear was chosen for the scope, so Save writes no finish. Without it an empty form is nothing to save.
    public private(set) var isCleared = false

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

    /// Chooses another scope. A finish the owner entered is kept for it; otherwise its own is loaded, and a Clear chosen
    /// for the scope before is taken back.
    public mutating func select(_ reach: FeatureFinishScope.Reach, in room: Room) {
        guard reach != self.reach else { return }
        self.reach = reach
        isCleared = false
        if !isEdited { load(from: room) }
    }

    /// Clear, and Clear All over a mixed scope.
    public mutating func clear() {
        form = nil
        isCleared = true
    }

    /// Set a Finish: an empty form.
    public mutating func setFinish() {
        form = FinishForm(nil)
        isCleared = false
    }

    /// Whether the form holds anything but the finish it was loaded with.
    public var isEdited: Bool { form.map { $0 != FinishForm($0.original) } ?? false }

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
        guard let scope = scope(in: room), case .one(let finish) = BuiltInFinishes.finish(of: scope, in: room) else {
            form = nil
            return
        }
        form = FinishForm(finish)
    }
}
