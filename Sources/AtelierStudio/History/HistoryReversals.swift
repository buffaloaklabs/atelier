import AtelierCore

extension [HistoryStep] {
    /// Finds, for each undo and redo of these steps (newest first), the step it reversed, and leaves `reversed` `nil`
    /// where that is not certain (decision 1773).
    ///
    /// The file does not name the step, but a layout's sessions undo in order: a session that finds the layout changed
    /// by another, on this Mac or not, opens it again with nothing to undo, so an undo always takes back the newest
    /// edit still standing. The edits are replayed here as that stack. A step is matched only when its undo also
    /// touches everything it did; when one does not, or when the room was changed by an answer or an update, which can
    /// drop steps from a session's stack, or a line between two steps cannot be read (`afterGap`), nothing before that
    /// point is matched any more.
    ///
    /// A change of the room's type is on every layout's stack, and says by itself what it reversed. So is a change of its
    /// built-ins (decision 1911), which is matched as an edit is, among those changes alone.
    mutating func matchReversals(afterGap: Set<Int> = []) {
        var undoable: [HistoryStep] = []
        var redoable: [HistoryStep] = []
        var builtIns: (undoable: [HistoryStep], redoable: [HistoryStep]) = ([], [])
        for index in indices.reversed() {
            let step = self[index]
            if afterGap.contains(step.id) {
                (undoable, redoable) = ([], [])
                builtIns = ([], [])
            }
            if case .roomType(let change)? = step.changes.first {
                switch step.reversal {
                case .undo: self[index].reversed = .edit([.roomType(RoomTypeChange(from: change.to, to: change.from))])
                case .redo: self[index].reversed = .edit(step.changes)
                case .restore, nil: break
                }
                continue
            }
            guard step.editsLayout else {
                (undoable, redoable) = ([], [])
                let ids = step.builtInIDs
                switch step.reversal {
                case nil, .restore:
                    if ids.isEmpty { builtIns = ([], []) } else { builtIns = (builtIns.undoable + [step], []) }
                case .undo:
                    guard let original = builtIns.undoable.popLast(), original.builtInIDs == ids else {
                        builtIns = ([], [])
                        continue
                    }
                    self[index].reversed = original.asReversed
                    builtIns.redoable.append(original)
                case .redo:
                    guard let original = builtIns.redoable.popLast(), original.builtInIDs == ids else {
                        builtIns = ([], [])
                        continue
                    }
                    self[index].reversed = original.asReversed
                    builtIns.undoable.append(original)
                }
                continue
            }
            switch step.reversal {
            case nil, .restore:
                undoable.append(step)
                redoable = []
            case .undo:
                guard let original = undoable.popLast(), step.touchesAll(of: original) else {
                    (undoable, redoable) = ([], [])
                    continue
                }
                self[index].reversed = original.asReversed
                redoable.append(original)
            case .redo:
                guard let original = redoable.popLast(), step.touchesAll(of: original) else {
                    (undoable, redoable) = ([], [])
                    continue
                }
                self[index].reversed = original.asReversed
                undoable.append(original)
            }
        }
    }
}

extension HistoryStep {
    /// The built-ins the step set or took out; empty for any other step.
    fileprivate var builtInIDs: Set<String> {
        Set(
            changes.flatMap { change -> [String] in
                switch change {
                case .roomAnswer(.setFixedFeatures(let features, _)): features.map(\.id)
                case .roomAnswer(.removeFixedFeatures(let ids, _)): ids
                default: []
                }
            })
    }

    fileprivate var asReversed: Reversed { reversal == .restore ? .restore : .edit(changes) }

    /// Whether this step changes everything `original` did. It may change more: what stood on a table moves with it, and
    /// only the undo's lines say so. An item placed or removed is changed in every way.
    fileprivate func touchesAll(of original: HistoryStep) -> Bool {
        let touched = Set(changes.compactMap(Touched.init))
        return original.changes.map(Touched.init).allSatisfy { change in
            guard let change else { return false }
            if touched.contains(change) { return true }
            if case .item(let id, let aspect) = change {
                if touched.contains(.item(id, .presence)) { return true }
                // Between two pieces of one height, a `stand` taken back is only a move (decision 1830).
                return aspect == .standing && touched.contains(.item(id, .position))
            }
            return false
        }
    }
}

/// What a change is a change of, the same for an edit and for the edit that takes it back.
private enum Touched: Hashable {
    enum Aspect { case presence, position, yaw, size, lock, piece, standing, seat }

    case item(String, Aspect)
    case style
    case surfaces
    case coverings
    case finding(FindingIdentity)
    case zone(String)

    /// `nil` for a change that is not an edit, and for a request, which no line records as an edit made.
    init?(_ change: HistoryEntry.Change) {
        guard case .edit(let operation) = change else { return nil }
        switch operation {
        case .move(let id, _): self = .item(id, .position)
        case .stand(let id, _, _): self = .item(id, .standing)
        case .setSeatHeight(let id, _): self = .item(id, .seat)
        case .rotate(let id, _): self = .item(id, .yaw)
        case .resize(let id, _): self = .item(id, .size)
        case .lock(let id), .unlock(let id): self = .item(id, .lock)
        case .setPiece(let id, _): self = .item(id, .piece)
        case .place(let item): self = .item(item.id, .presence)
        case .remove(let id): self = .item(id, .presence)
        case .setProfile: self = .style
        case .setSurfaces: self = .surfaces
        case .setCoverings: self = .coverings
        case .ignoreFinding(let ignore): self = .finding(ignore.identity)
        case .restoreFinding(let identity): self = .finding(identity)
        case .setZonePurpose(let id, _): self = .zone(id)
        case .swap, .add, .restyle, .changeZoneIntent, .tryAlternative: return nil
        }
    }
}
