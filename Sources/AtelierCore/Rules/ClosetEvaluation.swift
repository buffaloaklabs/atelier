import Foundation

/// A closet's items checked against the closet as a small room, and their findings joined into the room's report
/// (decision 1315).
///
/// The room's items are evaluated exactly as without closets. Each closet holding items is then evaluated as the room
/// `Closet.asRoom(in:)` builds, in the room's frame, its openings under their own IDs, under a rule list of its own: a
/// walk-in's items answer to every hard rule and the three soft rules about reaching and using an item, a reach-in's to
/// the hard rules about the item itself. Each closet finding's message starts "In <closet-id>: ", and it joins its
/// rule's findings after the room's, so summaries, validity and scores come from `RuleReport` as always. No other
/// soft rule reads a closet item, and no closet finding defers.
enum ClosetEvaluation {
    /// The soft rules a walk-in's items answer to: the walkway from the closet's door, the clear depth inside it and
    /// the clear floor in front of the item.
    static let walkInSoftRuleIDs: Set<RuleID> = ["primaryWalkway", "frontIsOpen", "doorClearDepth"]

    /// The hard rules a reach-in's items answer to: those about the item itself.
    static let reachInRuleIDs: Set<RuleID> = [
        "containment", "noOverlap", "doorSwingClear", "surfaceSupported", "fixedFeatureClear",
    ]

    /// The rules a walk-in's items answer to, in catalog order: every hard rule, and `primaryWalkway`, `frontIsOpen`,
    /// `doorClearDepth`.
    static func walkInRules(of catalog: RuleCatalog) -> [any DesignRule] {
        catalog.rules.filter { $0.severity == .hard || walkInSoftRuleIDs.contains($0.id) }
    }

    /// A reach-in's, in catalog order: `containment`, `noOverlap`, `doorSwingClear`, `surfaceSupported`,
    /// `fixedFeatureClear`.
    static func reachInRules(of catalog: RuleCatalog) -> [any DesignRule] {
        catalog.rules.filter { reachInRuleIDs.contains($0.id) }
    }

    /// The report on `layout` in `prepared` with each closet's items evaluated against the closet; `nil` when no item
    /// stands in a closet `prepared` holds, for the caller's own path. `layout` has items.
    static func evaluate(
        _ catalog: RuleCatalog, prepared: PreparedRoom, layout: Layout, mode: EvaluationMode,
        profile: DesignProfile?, ignored: [IgnoredFinding] = []
    ) -> RuleReport? {
        let split = ClosetRegions.split(layout, in: prepared.room)
        // The solver, live checks and repair put nothing in a closet: return before any setup.
        guard !split.closets.isEmpty else { return nil }
        // A closet that could not be built as a room (validation keeps one from reaching here) leaves its items with
        // the room's, which check them as they always did.
        var roomLayout = split.room
        var groups: [(closet: PreparedRoom.PreparedCloset, items: [PlacedItem])] = []
        for group in split.closets {
            if let closet = prepared.closets.first(where: { $0.closetID == group.closetID }) {
                groups.append((closet, group.items))
            } else {
                roomLayout = ClosetRegions.rejoin(roomLayout, group.items)
            }
        }
        guard !groups.isEmpty else { return nil }

        // The room part, exactly as the room alone is evaluated, deferred with the room part.
        var run: RuleCatalog.RuleRun
        var deferrals: [RuleDeferral] = []
        if roomLayout.items.isEmpty {
            run = catalog.emptyRun(mode: mode, message: "The room has no items outside its closets.")
        } else {
            let context = RuleContext(
                prepared: prepared, layout: roomLayout, buildsDetail: mode.buildsDetail,
                runsSoftRules: mode.runsSoftRules)
            run = catalog.run(context, mode: mode, ignored: ignored)
            deferrals = RuleCatalog.defer(&run, layout: roomLayout, room: prepared, mode: mode, profile: profile)
        }
        if !run.stopped { join(groups, into: &run, from: catalog, layout: layout, mode: mode) }
        return catalog.report(
            run, mode: mode, profile: profile, deferrals: deferrals, ignored: ignored, room: prepared, layout: layout)
    }

    /// Appends each closet's findings to their rules' findings in `run`, closet by closet in the room's order, rules in
    /// catalog order. A rule whose only room finding is `notApplicable` gives it up to the first closet finding. In
    /// `.firstHardFailure` it stops at the first failing finding, and the report ends with that rule.
    private static func join(
        _ groups: [(closet: PreparedRoom.PreparedCloset, items: [PlacedItem])], into run: inout RuleCatalog.RuleRun,
        from catalog: RuleCatalog, layout: Layout, mode: EvaluationMode
    ) {
        // Each list is filtered once per evaluation, and only when a closet of its kind holds items.
        let walkIn = groups.contains { $0.closet.isWalkIn } ? walkInRules(of: catalog) : []
        let reachIn = groups.contains { !$0.closet.isWalkIn } ? reachInRules(of: catalog) : []
        var indexByRule: [RuleID: Int] = [:]
        for (index, rule) in run.rules.enumerated() { indexByRule[rule.id] = index }
        var onlyNotApplicable = Set(
            run.findings.indices.filter { run.findings[$0].count == 1 && run.findings[$0][0].status == .notApplicable })
        for (closet, items) in groups {
            var closetLayout = layout
            closetLayout.roomID = closet.closetID
            closetLayout.items = items
            closetLayout.zones = []
            let context = RuleContext(
                prepared: closet.room, layout: closetLayout, buildsDetail: mode.buildsDetail,
                runsSoftRules: mode.runsSoftRules)
            let rules = closet.isWalkIn ? walkIn : reachIn
            for rule in rules where mode.runsSoftRules || rule.severity == .hard {
                guard let index = indexByRule[rule.id] else { continue }
                var found = rule.evaluate(context).filter { $0.status != .notApplicable }
                guard !found.isEmpty else { continue }
                found = found.map { finding in
                    guard mode.buildsDetail else { return RuleCatalog.withoutDetail(finding) }
                    var finding = finding
                    finding.message = ClosetRegions.messagePrefix(closet.closetID) + finding.message
                    return finding
                }
                if onlyNotApplicable.remove(index) != nil { run.findings[index] = [] }
                if mode == .firstHardFailure, let failure = found.firstIndex(where: { $0.status == .fail }) {
                    run.findings[index].append(contentsOf: found[...failure])
                    run.rules.removeSubrange((index + 1)...)
                    run.findings.removeSubrange((index + 1)...)
                    run.stopped = true
                    return
                }
                run.findings[index].append(contentsOf: found)
            }
        }
    }
}
