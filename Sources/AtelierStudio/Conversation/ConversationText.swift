import AtelierCore
import Foundation

/// The designer conversation's words: a proposal's title and notes, and each refusal, naming items by their IDs and
/// lengths in feet and inches (decision 1206).
public enum ConversationText {
    /// A length as a proposal says it: `6″`, `1′ 3½″`; feet only when there are some.
    public static func length(_ meters: Double) -> String {
        let text = Length.feetAndInches(meters)
        return text.hasPrefix("0′ ") ? String(text.dropFirst(3)) : text
    }

    /// "toward wall-2", "away from armchair-1", "left", …
    public static func direction(_ direction: MoveDirection) -> String {
        switch direction {
        case .towardWall(let wallID): "toward \(wallID)"
        case .towardItem(let itemID): "toward \(itemID)"
        case .awayFromItem(let itemID): "away from \(itemID)"
        case .left: "left"
        case .right: "right"
        case .forward: "forward"
        case .back: "back"
        }
    }

    /// "Move sofa-1 6″ toward wall-2".
    public static func moveTitle(_ itemID: String, distance: Double, direction: MoveDirection) -> String {
        "Move \(itemID) \(length(distance)) \(self.direction(direction))"
    }

    /// "Turn sofa-1 to face tv-1", "Turn armchair-1 a quarter left", "Turn armchair-1 around".
    public static func turnTitle(_ itemID: String, target: TurnTarget) -> String {
        switch target {
        case .faceItem(let id), .faceOpening(let id), .faceWall(let id): "Turn \(itemID) to face \(id)"
        case .quarterLeft: "Turn \(itemID) a quarter left"
        case .quarterRight: "Turn \(itemID) a quarter right"
        case .half: "Turn \(itemID) around"
        }
    }

    /// "6″ narrower"; nil for a side that keeps its size.
    private static func changed(_ meters: Double?, _ more: String, _ less: String) -> String? {
        meters.map { "\(length(abs($0))) \($0 < 0 ? less : more)" }
    }

    /// "sofa-1 is 7′ 2½″ wide, too little to take 9′ 10″ away."
    public static func tooLittleToTake(_ itemID: String, now: Double, word: String, taken: Double) -> String {
        "\(itemID) is \(length(now)) \(word), too little to take \(length(taken)) away."
    }

    /// "Make sofa-1 smaller", "Make sofa-1 6″ narrower", "Resize sofa-1 to 6′ 6″ × 3′ 1½″ × 2′ 9½″".
    public static func resizeTitle(_ itemID: String, request: ResizeRequest, size: ItemSize) -> String {
        switch request {
        case .smaller: "Make \(itemID) smaller"
        case .larger: "Make \(itemID) larger"
        case .by(let width, let depth, let height):
            "Make \(itemID) "
                + list(
                    [
                        changed(width, "wider", "narrower"), changed(depth, "deeper", "shallower"),
                        changed(height, "taller", "lower"),
                    ].compactMap { $0 })
        case .size:
            "Resize \(itemID) to \(length(size.width)) × \(length(size.depth)) × \(length(size.height))"
        }
    }

    /// The note on a move whose request gave no length: "No length was given for sofa-1, so it takes the default step,
    /// 6″."
    public static func defaultStep(_ itemID: String) -> String {
        "No length was given for \(itemID), so it takes the default step, "
            + "\(length(ConversationConstants.defaultMoveStep))."
    }

    /// "The room is 14′ 0″ × 16′ 0″; a dresser 400′ 0″ wide does not fit.", with a `closet`'s name in place of "The room"
    /// for an item standing in one. `size` is the room's, or the closet's `ClosetText.size(_:in:)`, along its door's wall by
    /// across it (decision 1434).
    public static func tooLongForRoom(
        _ kind: FurnitureKind, _ length: Double, _ dimension: String, size: String, closet: String? = nil
    ) -> String {
        "\(closet ?? "The room") is \(size); "
            + "\(withArticle(kind)) \(Length.feetAndInches(length)) \(dimension) does not fit."
    }

    /// "The ceiling is 8′ 0″ high; a dresser 9′ 0″ tall does not fit.", or "The ceiling of Walk-in is …" in a closet.
    public static func tooTallForRoom(_ kind: FurnitureKind, _ height: Double, ceiling: Double, closet: String? = nil)
        -> String
    {
        "The ceiling\(closet.map { " of \($0)" } ?? "") is \(Length.feetAndInches(ceiling)) high; \(withArticle(kind)) "
            + "\(Length.feetAndInches(height)) tall does not fit."
    }

    /// "a dresser", "an armchair".
    private static func withArticle(_ kind: FurnitureKind) -> String {
        let words = kind.lowercaseWords.joined(separator: " ")
        return (words.first.map { "aeiou".contains($0) } == true ? "an " : "a ") + words
    }

    /// "Stopped at wall-2, 1′ 0″ short of what was asked.", or "… short of the default step." when no length was asked.
    public static func stoppedAtWall(_ wallID: String, short: Double, ofDefaultStep: Bool = false) -> String {
        "Stopped at \(wallID), \(length(short)) short of \(ofDefaultStep ? "the default step" : "what was asked")."
    }

    /// A closet's wall as a note names it, since its walls have no IDs a person sees: "a wall of Walk-in" (decision 1219).
    static func closetWall(_ closet: Closet) -> String {
        "a wall of \(ClosetText.title(closet))"
    }

    /// "That would take dresser-1 across the wall between the room and a closet." (decision 1219).
    static func crossesAClosetsWall(_ itemID: String) -> String {
        "That would take \(itemID) across the wall between the room and a closet."
    }

    /// "dresser-2 stands in Walk-in, and I add items only to the room itself." (decision 1219).
    static func addsOnlyToTheRoom(_ itemID: String, closet: Closet) -> String {
        "\(itemID) stands in \(ClosetText.title(closet)), and I add items only to the room itself."
    }

    /// "dresser-2 stands in Walk-in, and I arrange only what stands in the room itself." (decision 1219).
    static func arrangesOnlyTheRoom(_ itemID: String, closet: Closet) -> String {
        "\(itemID) stands in \(ClosetText.title(closet)), and I arrange only what stands in the room itself."
    }

    /// "sofa-1 already stands against wall-2."
    public static func alreadyAgainst(_ itemID: String, wallID: String) -> String {
        "\(itemID) already stands against \(wallID)."
    }

    /// "sofa-1 does not face wall-2.": the wall lies behind the item, or to one side, so no move toward it meets it.
    public static func doesNotFace(_ itemID: String, wallID: String) -> String {
        "\(itemID) does not face \(wallID)."
    }

    /// The note on the direct edits' proposal when the request's search found nothing: "I found nothing for the swap
    /// of armchair-1."
    public static func foundNothing(_ edit: RequestedEdit) -> String {
        "I found nothing for \(searchName(edit))."
    }

    /// The note when the search found something that cannot follow the request's direct edits: "I found the swap of
    /// armchair-1, but it does not combine with the rest of this request. Ask for it again after keeping this."
    public static func doesNotCombine(_ edit: RequestedEdit) -> String {
        "I found \(searchName(edit)), but it does not combine with the rest of this request. Ask for it again after "
            + "keeping this."
    }

    static func hangsOnTheWall(_ id: String) -> String {
        "\(id) hangs on the wall, so it stays facing the room. It can be moved along it."
    }

    /// "reading-chair-1 already faces tv-1."
    public static func alreadyFaces(_ itemID: String, targetID: String) -> String {
        "\(itemID) already faces \(targetID)."
    }

    /// "sofa-1 is already as small as a typical sofa." or "… as large as …".
    public static func atBound(_ item: PlacedItem, smaller: Bool) -> String {
        "\(item.id) is already as \(smaller ? "small" : "large") as a typical \(item.kind.lowercaseWords.joined(separator: " "))."
    }

    /// "sofa-1 is already that size."
    public static func alreadyThatSize(_ itemID: String) -> String {
        "\(itemID) is already that size."
    }

    /// "sofa-1 is not in this layout."
    public static func notInLayout(_ id: String) -> String {
        "\(id) is not in this layout."
    }

    /// "island-1 is built in, so it stays as it is. I can change only the furniture." (decision 1368).
    static func builtIn(_ features: [FixedFeature]) -> String {
        let (are, stay) = features.count == 1 ? ("is", "it stays as it is") : ("are", "they stay as they are")
        return "\(named(features)) \(are) built in, so \(stay). I can change only the furniture."
    }

    /// "Did you mean cart-1 or the built-in island-1?" (decision 1368).
    static func whichOrBuiltIn(_ items: [PlacedItem], _ features: [FixedFeature]) -> String {
        "Did you mean \(items.map(\.id).joined(separator: ", ")) or the built-in \(named(features))?"
    }

    /// The features' IDs; of more than four, three and the rest counted.
    private static func named(_ features: [FixedFeature]) -> String {
        let ids = features.map(\.id)
        guard ids.count > 4 else { return list(ids) }
        let what = features.allSatisfy(\.kind.isCabinetry) ? "cabinets" : "built-ins"
        return list(Array(ids.prefix(3)) + ["\(ids.count - 3) more \(what)"])
    }

    /// "dining is not a zone in this layout."
    public static func notAZone(_ id: String) -> String {
        "\(id) is not a zone in this layout."
    }

    /// "made-up-chair is not one of the house's pieces."
    public static func notAHousePiece(_ id: String) -> String {
        "\(id) is not one of the house's pieces."
    }

    /// "Harbor Sofa is already on sofa-1."
    public static func pieceAlreadyOn(_ name: String, itemID: String) -> String {
        "\(name) is already on \(itemID)."
    }

    /// An add's title: "Add armchair-2", "Add armchair-2 beside sofa-1", "Add table-lamp-2 on side-table-1", "Add Harbor
    /// Sofa as sofa-2".
    public static func addTitle(_ itemID: String, piece: String?, beside: String?, on support: String? = nil)
        -> String
    {
        let what = piece.map { "\($0) as \(itemID)" } ?? itemID
        return "Add \(what)" + (support.map { " on \($0)" } ?? beside.map { " beside \($0)" } ?? "")
    }

    /// The note on an add asked for beside an item and placed out of its reach: "Nothing fit beside sofa-1; this is
    /// 3′ 5″ away."
    public static func nothingFitBeside(_ itemID: String, gap: Double) -> String {
        "Nothing fit beside \(itemID); this is \(length(gap)) away."
    }

    /// "door-3 is not in this room."
    public static func notInRoom(_ id: String) -> String {
        "\(id) is not in this room."
    }

    /// The note on every proposal of a request that asked for a second search: "One request at a time: ask for the swap
    /// of armchair-1 after keeping this."
    public static func oneRequestAtATime(_ edit: RequestedEdit) -> String {
        "One request at a time: ask for \(searchName(edit)) after keeping this."
    }

    /// A search edit as a noun phrase: "the swap of sofa-1", "another arrangement of the room".
    public static func searchName(_ edit: RequestedEdit) -> String {
        switch edit {
        case .swap(let itemID, _): "the swap of \(itemID)"
        case .add(let request): "the new \(request.kind.lowercaseWords.joined(separator: " "))"
        case .restyle(let profileID, _): "the change of style to \(profileID)"
        case .changeZoneIntent(let zoneID, let purpose): "the \(zoneID) zone as \(purpose.rawValue)"
        case .tryAlternative(let scope): "another arrangement of \(scopeName(scope))"
        case .move(let itemID, _, _): "the move of \(itemID)"
        case .rotate(let itemID, _): "the turn of \(itemID)"
        case .resize(let itemID, _): "the resize of \(itemID)"
        case .remove(let itemID): "the removal of \(itemID)"
        case .lock(let itemID): "the lock of \(itemID)"
        case .unlock(let itemID): "the unlock of \(itemID)"
        }
    }

    /// "sofa-1", "the reading zone", "the room".
    public static func scopeName(_ scope: AlternativeScope) -> String {
        switch scope {
        case .item(let id): id
        case .zone(let id): "the \(id) zone"
        case .room: "the room"
        }
    }

    /// "Another arrangement of the reading zone" (decision 1210).
    public static func anotherArrangement(_ scope: AlternativeScope) -> String {
        "Another arrangement of \(scopeName(scope))"
    }

    /// "Moves armchair-1 and side-table-1.": the items another arrangement moves or turns (decision 1210).
    public static func moves(_ itemIDs: [String]) -> String {
        "Moves \(list(itemIDs))."
    }

    /// "I found no other arrangement of the reading zone that differs enough and scores within 5% of this one."
    /// (decisions 1210 and 1211). With `worsening`, the rule of an ignored finding that an arrangement was turned down
    /// for making worse: "… that differs enough, scores within 5% of this one and keeps a problem you accepted from
    /// getting worse (Door swing clear)." (decision 1762). An answer reaches later prompts, so it says "accepted",
    /// never that a finding is ignored (decision 1407).
    public static func noArrangement(_ scope: AlternativeScope, worsening: RuleID? = nil) -> String {
        let percent = Int(((1 - ConversationConstants.alternativeScoreShare) * 100).rounded())
        let start = "I found no other arrangement of \(scopeName(scope)) that differs enough"
        guard let worsening else { return "\(start) and scores within \(percent)% of this one." }
        return
            "\(start), scores within \(percent)% of this one and keeps a problem you accepted from getting worse "
            + "(\(RuleCatalog.displayName(of: worsening)))."
    }

    /// `noArrangement(_:)`, and, when the layout arranged is not valid, why another seed may find none either: "This
    /// layout fails a hard rule; repair it first." when the session's layout fails one itself, else "The rest of this
    /// request makes the layout fail a hard rule." (decisions 1210 and 1211).
    public static func noArrangement(
        _ scope: AlternativeScope, isValid: Bool, sessionIsValid: Bool, worsening: RuleID? = nil
    ) -> String {
        if isValid { return noArrangement(scope, worsening: worsening) }
        return noArrangement(scope, worsening: worsening)
            + (sessionIsValid
                ? " The rest of this request makes the layout fail a hard rule."
                : " This layout fails a hard rule; repair it first.")
    }

    /// `noArrangement(_:isValid:sessionIsValid:)`, with "Ask again to try more." when the layout
    /// arranged is valid (decision 1210).
    public static func noAlternative(
        _ scope: AlternativeScope, isValid: Bool, sessionIsValid: Bool, worsening: RuleID? = nil
    ) -> String {
        noArrangement(scope, isValid: isValid, sessionIsValid: sessionIsValid, worsening: worsening)
            + (isValid ? " Ask again to try more." : "")
    }

    /// Why nothing in `scope` may be arranged when the request's direct edits placed all of it that could move:
    /// "plant-1 stays as the rest of this request leaves it.", or "Nothing in the reading zone is left to arrange after
    /// the rest of this request." An item the request did not place itself names the `riders` it did: "side-table-1 was
    /// left as it is, since the rest of this request changes table-lamp-1 on it." (decision 1210).
    public static func nothingLeftToArrange(_ scope: AlternativeScope, riders: [String] = []) -> String {
        guard case .item(let id) = scope else {
            return "Nothing in \(scopeName(scope)) is left to arrange after the rest of this request."
        }
        guard !riders.isEmpty else { return "\(id) stays as the rest of this request leaves it." }
        return "\(id) was left as it is, since the rest of this request changes \(list(riders)) on it."
    }

    /// Why `scope` holds nothing to arrange in `layout`: an ID the layout lacks, a locked item or one that carries a
    /// locked rider in the words an edit of it is refused with, "The reading zone holds no items.", or "Everything in the
    /// reading zone is locked or carries a locked item. Unlock something first, or ask to unlock it." (decision 1210).
    public static func nothingToArrange(_ scope: AlternativeScope, in layout: Layout, room: PreparedRoom) -> String {
        let isEmpty: Bool
        switch scope {
        case .item(let id):
            return locked(id, in: layout, room: room) ?? notInLayout(id)
        case .zone(let id):
            guard layout.zone(id) != nil else { return notAZone(id) }
            isEmpty = !layout.items.contains { $0.zoneID == id }
        case .room:
            let inClosets = ClosetRegions.closetItems(of: layout, in: room.room).count
            if inClosets > 0, inClosets == layout.items.count { return "The room holds no items outside its closets." }
            isEmpty = layout.items.isEmpty
        }
        let name = scopeName(scope)
        return isEmpty
            ? "\(name.prefix(1).uppercased() + name.dropFirst()) holds no items."
            : "Everything in \(name) is locked or carries a locked item. Unlock something first, or ask to unlock it."
    }

    /// Why another place is not looked for: the solver stands nothing on a built-in, so it leaves what a person stood on
    /// one (decision 1844).
    public static func standsOnBuiltIn(_ itemID: String, builtInID: String) -> String {
        "\(itemID) stands on \(builtInID), which is built in, so I leave it there. Move it on the plan, or choose what it "
            + "stands on in the inspector."
    }

    /// Why another place is not looked for: the solver stands nothing on a seat or a bed, so what a person stood on one
    /// goes only where the seat goes (decision 1874).
    public static func standsOnSeat(_ itemID: String, seatID: String) -> String {
        "\(itemID) stands on \(seatID), so I leave it there. Move it on the plan, choose what it stands on in the "
            + "inspector, or ask about \(seatID)."
    }

    /// "Set the reading zone to work" (decision 1211).
    public static func zonePurposeTitle(_ zoneID: String, purpose: ZonePurpose) -> String {
        "Set \(scopeName(.zone(id: zoneID))) to \(purpose.rawValue)"
    }

    /// "The reading zone's purpose is already reading." (decision 1211).
    public static func alreadyHasPurpose(_ zoneID: String, purpose: ZonePurpose) -> String {
        "The \(zoneID) zone's purpose is already \(purpose.rawValue)."
    }

    /// A search edit this build does not resolve yet: "Adding an item is not supported yet."
    public static func notSupported(_ edit: RequestedEdit) -> String {
        let what =
            switch edit {
            case .swap: "Swapping an item for another product"
            case .add: "Adding an item"
            case .restyle: "Changing the layout's style"
            case .changeZoneIntent: "Changing a zone's purpose"
            case .tryAlternative: "Trying another arrangement"
            case .move, .rotate, .resize, .remove, .lock, .unlock: "That change"
            }
        return "\(what) is not supported yet."
    }

    /// An edited layout that does not validate: "That change leaves the layout invalid: <the first problem>."
    public static func invalid(_ issues: [ValidationIssue]) -> String {
        guard let first = issues.first else { return "That change leaves the layout invalid." }
        return "That change leaves the layout invalid: \(first.problem)"
            + (first.problem.hasSuffix(".") ? "" : ".")
    }

    /// `EditApplier`'s refusal of `operation` in words that name the item: "sofa-1 is locked. Unlock it first, or ask to
    /// unlock it.", "side-table-1 carries the locked table-lamp-1. Unlock table-lamp-1 first, or ask to unlock it.",
    /// and so on for each reason. `layout` is the one the operation was applied to; `room` gives the resting tolerance
    /// a locked rider is found with.
    public static func refusal(
        _ refused: RefusedEdit, of operation: EditOperation, in layout: Layout, room: PreparedRoom
    ) -> String {
        let id = subject(of: operation)
        switch refused.reason {
        case .lockedItem:
            if layout.item(id)?.locked == true { return "\(id) is locked. Unlock it first, or ask to unlock it." }
            if let rider = lockedRider(of: id, in: layout, tolerance: room.constants.restingTolerance) {
                return "\(id) carries the locked \(rider). Unlock \(rider) first, or ask to unlock it."
            }
            return "\(id) is locked. Unlock it first, or ask to unlock it."
        case .unknownItem: return notInLayout(id)
        case .sameItemTwice:
            return "\(id) can move, turn and change size once each in one request. Ask for the rest after keeping this."
        case .outsideRoom: return "That would put \(id) outside the room."
        case .yawNotAllowed:
            // No step is named: a profile that allows angled furniture adds its own yaws (`ProfileYaws`).
            return "\(id) cannot turn to that angle here."
        case .focalPoint, .aboveCeiling, .supportCycle, .cannotStand, .needsSupport, .notOnSupport, .badSeatHeight:
            return refused.message
        case .notFinite: return "\(id) cannot take that position or size."
        // A request makes no `ignoreFinding` or `restoreFinding` (decision 1404), so the last three never reach here.
        case .unsupported, .unknownRule, .unknownSubject, .notIgnored: return "That change is not supported yet."
        case .duplicateItem: return "\(id) is already in this layout."
        case .invalidProfileID: return "\(id) is not a style I know."
        case .pieceMismatch: return "That piece is not the same kind of furniture as \(id)."
        case .unknownZone: return "\(id) is not a zone of this layout."
        }
    }

    /// The ID an operation names: its item's, its zone's or its profile's.
    static func subject(of operation: EditOperation) -> String {
        switch operation {
        case .move(let itemID, _), .rotate(let itemID, _), .swap(let itemID, _), .remove(let itemID),
            .lock(let itemID), .unlock(let itemID), .resize(let itemID, _), .setPiece(let itemID, _),
            .stand(let itemID, _, _), .setSeatHeight(let itemID, _):
            itemID
        case .add(let item): item.id
        case .place(let item): item.id
        case .changeZoneIntent(let zoneID, _), .setZonePurpose(let zoneID, _): zoneID
        case .setProfile(let profileID): profileID ?? "none"
        case .restyle: "the style"
        case .tryAlternative(let scope): scopeName(scope)
        case .setSurfaces: "the finishes"
        case .setCoverings: "the coverings"
        case .ignoreFinding, .restoreFinding: "the finding"
        }
    }

    /// Why `id` cannot take another piece in `layout`, when it is locked or carries a locked rider: the words
    /// `refusal(_:of:in:room:)` gives a `lockedItem`.
    public static func locked(_ id: String, in layout: Layout, room: PreparedRoom) -> String? {
        if layout.item(id)?.locked == true { return "\(id) is locked. Unlock it first, or ask to unlock it." }
        if let rider = lockedRider(of: id, in: layout, tolerance: room.constants.restingTolerance) {
            return "\(id) carries the locked \(rider). Unlock \(rider) first, or ask to unlock it."
        }
        return nil
    }

    /// "Swap sofa-1 for Harbor Sofa" (decision 1207).
    public static func swapTitle(_ itemID: String, pieceName: String) -> String {
        "Swap \(itemID) for \(pieceName)"
    }

    /// Why Keep wrote nothing (decision 1214).
    public static let stale = "The layout has changed since this was proposed. Ask again."
    /// Why a proposal of an earlier layout cannot be shown or kept, on its card (decision 1214).
    public static let outOfDate = "Out of date: the layout has changed since this was proposed. Ask again."

    /// On the card of a proposal whose layout or room is gone (decision 1651).
    public static let layoutDeleted = "Its layout was deleted."

    /// Why Keep wrote nothing when its step was refused or left the layout invalid: "Nothing was kept. sofa-1 is locked.
    /// Unlock it first, or ask to unlock it." (decision 1214).
    public static func notKept(_ reason: String) -> String {
        "Nothing was kept. \(reason)"
    }

    /// Why Import… started nothing: the product has left the index, or its source may no longer show it.
    public static func noLongerSuggested(_ productName: String) -> String {
        "\(productName) is no longer among the suggestions. Ask again."
    }

    /// "Importing Shell Lounge Chair; Use for armchair-1 when it is saved." (decision 1214).
    public static func importing(_ productName: String, itemID: String) -> String {
        "Importing \(productName); Use for \(itemID) when it is saved."
    }

    /// "Import Shell Lounge Chair for armchair-1" (decision 1207).
    public static func importTitle(_ productName: String, itemID: String) -> String {
        "Import \(productName) for \(itemID)"
    }

    /// "Moves side-table-1, table-lamp-1 to make room." (decision 1207).
    public static func movesToMakeRoom(_ itemIDs: [String]) -> String {
        "Moves \(itemIDs.joined(separator: ", ")) to make room."
    }

    /// A house piece whose repair's moves did not carry over to the operations, so its layout keeps the hard failure.
    public static let movesDidNotCarryOver =
        "The moves that made room here could not be repeated, so this fails a rule."

    /// The first proposal's note when the request's other words ranked nothing (decision 1207).
    public static let nothingElseToldApart = "Nothing else told these apart."

    /// A swap no house piece can make: "No unused armchair in the house is at least 2½″ narrower, costs at most $400 and
    /// fits here." The limits are those the search held them to: `item`'s size words as `constrained` reads them, and the
    /// ceiling the request gave.
    static func noHousePiece(
        for item: PlacedItem, constrained: ItemSize, words: [SwapConstraint.SizeWord], ceiling: Money?
    ) -> String {
        func difference(_ side: KeyPath<ItemSize, Double>) -> String {
            length(max(abs(constrained[keyPath: side] - item.size[keyPath: side]), SwapResolution.minimumDifference))
        }
        let sizes = words.map { word in
            switch word {
            case .narrower: "\(difference(\.width)) narrower"
            case .shallower: "\(difference(\.depth)) shallower"
            case .lower: "\(difference(\.height)) lower"
            case .smaller: "\(difference(\.width)) narrower and \(difference(\.depth)) shallower"
            case .larger: "\(difference(\.width)) wider and \(difference(\.depth)) deeper"
            }
        }
        let limits =
            sizes.map { "is at least \($0)" } + (ceiling.map { ["costs at most \($0.words)"] } ?? []) + ["fits here"]
        return "No unused \(item.kind.lowercaseWords.joined(separator: " ")) in the house \(list(limits))."
    }

    /// What a swap checked in the suggestions with nothing fitting: "None of the 12 closest suggestions fits here
    /// either; 2 more were not checked.", and those whose size is unknown.
    static func noSuggestion(checked: Int, matched: Int, sizeUnknown: Int) -> String {
        let words =
            switch (checked, matched - checked) {
            case (0, _): "No suggestion of the right size, style and price was left to check."
            case (1, 0): "The one suggestion that matches does not fit here either."
            case (2, 0): "Neither of the two suggestions that match fits here either."
            case (_, 0): "None of the \(checked) suggestions that match fits here either."
            case (_, let more):
                (checked == 1
                    ? "The closest suggestion does not fit here either"
                    : checked == 2
                        ? "Neither of the two closest suggestions fits here either"
                        : "None of the \(checked) closest suggestions fits here either")
                    + (more == 1 ? "; 1 more was not checked." : "; \(more) more were not checked.")
            }
        guard sizeUnknown > 0 else { return words }
        return words
            + (sizeUnknown == 1
                ? " 1 of unknown size was not checked." : " \(sizeUnknown) of unknown size were not checked.")
    }

    /// What a budget saved in Suggest…, not one the request gave, kept from a swap: "The $400 budget saved for
    /// armchair-1 hid 3 suggestions and 1 with no price."; nil when it hid none.
    static func savedBudget(_ budget: Money, itemID: String?, over: Int, unpriced: Int) -> String? {
        var hid: [String] = []
        if over > 0 { hid.append("\(over) suggestion\(over == 1 ? "" : "s") over it") }
        if unpriced > 0 { hid.append("\(unpriced) with no price") }
        guard !hid.isEmpty else { return nil }
        return "The \(budget.words) budget saved for \(itemID ?? "this room") hid \(list(hid))."
    }

    /// A price ceiling the resolver cannot read as dollars.
    public static let unreadablePrice = "How much is the most to spend? Write it in dollars, such as $800."

    /// The note on an import proposed with direct edits, which an import does not apply (the lane coordinator's ruling
    /// for decision 1207): "Ask for Lock sofa-1 and Move sofa-1 6″ left again after the import."
    public static func askAgainAfterImport(_ titles: [String]) -> String {
        "Ask for \(list(titles)) again after the import."
    }

    /// "Use Japandi" (decision 1208).
    public static func restyleTitle(_ profileTitle: String) -> String {
        "Use \(profileTitle)"
    }

    /// "put Made-Up Low Sofa on sofa-1" (decision 1208).
    public static func putPiece(_ pieceName: String, on itemID: String) -> String {
        "put \(pieceName) on \(itemID)"
    }

    /// "No typical sofa in the house for sofa-1; Suggest… may find one." (decision 1208).
    public static func noTypicalPiece(_ item: PlacedItem) -> String {
        "No typical \(item.kind.lowercaseWords.joined(separator: " ")) in the house for \(item.id); Suggest… may find one."
    }

    /// "Every typical sofa in the house is already on another item, so sofa-1 stays as it is." (decision 1208).
    public static func typicalPiecesTaken(_ item: PlacedItem) -> String {
        "Every typical \(item.kind.lowercaseWords.joined(separator: " ")) in the house is already on another item, "
            + "so \(item.id) stays as it is."
    }

    /// "No typical sofa in the house fits as it is in sofa-1's place." (decision 1208).
    public static func noTypicalPieceFits(_ item: PlacedItem) -> String {
        "No typical \(item.kind.lowercaseWords.joined(separator: " ")) in the house fits as it is in \(item.id)'s place."
    }

    /// "The layout already follows Japandi." (decision 1208).
    public static func alreadyStyled(_ profileTitle: String) -> String {
        "The layout already follows \(profileTitle)."
    }

    /// The refusal of a request with no words.
    public static let emptyRequest = "Type what to change in this layout."
    /// What a request says when no model is chosen and the on-device one could not read it (decision 1212).
    public static let chooseAModel = "Choose a model for the designer in Settings to read this request."
    /// What a canceled request says.
    public static let canceled = "Canceled."
    /// What a request says when its layout was closed before it could be read.
    public static let layoutClosed = "The layout was closed before the request was read. Open it and ask again."
    /// What a swap says when the suggestion index could not be read.
    public static let suggestionsUnreadable =
        "The suggestions could not be read, so only the house's pieces were considered."
    /// What a request says when it was not read and no reason is known.
    static let notRead = "No model could read this request."

    /// "That request is 612 characters long; ask in 500 or fewer."
    public static func requestTooLong(_ count: Int, most: Int) -> String {
        "That request is \(count) characters long; ask in \(most) or fewer."
    }

    /// The note for an edit the parse dropped, saying what was at fault: "Left out part of the request: the direction is
    /// 'up', which is not a direction."
    static func leftOut(_ issue: ValidationIssue) -> String {
        let field = issue.path.split(separator: "/").last.map(String.init) ?? ""
        return "Left out part of the request: \(partName(field)) \(issue.problem)."
    }

    /// A field of the parser's answer in the owner's words.
    private static func partName(_ field: String) -> String {
        switch field {
        case "type": "the kind of edit"
        case "itemID": "the item"
        case "targetID": "the target"
        case "zoneID": "the zone"
        case "pieceID": "the piece"
        case "profileID": "the style"
        case "kind": "the kind of furniture"
        case "scope", "scopeID": "what to rearrange"
        case "resize": "the new size"
        case "size": "the size"
        case "direction", "distance", "turn", "purpose", "width", "depth", "height": "the \(field)"
        default: "one part"
        }
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }

    /// The first locked item resting on `id`, directly or through others, in layout order.
    private static func lockedRider(of id: String, in layout: Layout, tolerance: Double) -> String? {
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
        for item in layout.items where item.locked {
            var support = supports[item.id]
            var seen: Set<String> = [item.id]
            while let next = support, seen.insert(next).inserted {
                if next == id { return item.id }
                support = supports[next]
            }
        }
        return nil
    }
}
