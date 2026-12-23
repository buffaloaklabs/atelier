import Foundation

/// A closet's items checked against the closet as a small room, and their findings joined into the room's report
/// (decision 1315).
///
/// The room's items are evaluated exactly as without closets. Each closet holding items is then evaluated as the room
/// `Closet.asRoom(in:)` builds, in the room's frame, its openings under their own IDs, under a rule list of its own: a
/// walk-in's items answer to every hard rule and the three soft rules about reaching and using an item, a reach-in's to
/// the hard rules about the item itself. Each closet finding's message starts "In <closet-id>: ", and it joins its
/// rule's findings after the room's, so summaries, validity and scores come from `RuleReport` as always. No other
/// soft rule reads a closet item, and no closet finding defers. Each closet finding carries its closet's ID
/// (`RuleFinding.closetID`), so the owner's ignores, read once on the joined findings, tell the same rule about the room
/// and about a closet apart (decisions 1400 and 1405).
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
        // The solver, live checks and repair put nothing in a closet: return before any setup.
        let parts = ClosetParts(layout, in: prepared)
        guard !parts.closets.isEmpty else { return nil }
        let roomLayout = parts.room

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
        if !run.stopped { join(parts, into: &run, from: catalog, mode: mode, ignored: ignored) }
        return catalog.report(
            run, mode: mode, profile: profile, deferrals: deferrals, ignored: ignored, parts: parts)
    }

    /// Appends each closet's findings to their rules' findings in `run`, closet by closet in the room's order, rules in
    /// catalog order. A rule whose only room finding is `notApplicable` gives it up to the first closet finding. In
    /// `.firstHardFailure` it stops at the first failing finding none of `ignored` covers, and the report ends with that
    /// rule.
    private static func join(
        _ parts: ClosetParts, into run: inout RuleCatalog.RuleRun, from catalog: RuleCatalog, mode: EvaluationMode,
        ignored: [IgnoredFinding]
    ) {
        // Each list is filtered once per evaluation, and only when a closet of its kind holds items.
        let walkIn = parts.closets.contains { $0.closet.isWalkIn } ? walkInRules(of: catalog) : []
        let reachIn = parts.closets.contains { !$0.closet.isWalkIn } ? reachInRules(of: catalog) : []
        var indexByRule: [RuleID: Int] = [:]
        for (index, rule) in run.rules.enumerated() { indexByRule[rule.id] = index }
        var onlyNotApplicable = Set(
            run.findings.indices.filter { run.findings[$0].count == 1 && run.findings[$0][0].status == .notApplicable })
        for (closet, closetLayout) in parts.closets {
            let context = RuleContext(
                prepared: closet.room, layout: closetLayout, buildsDetail: mode.buildsDetail,
                runsSoftRules: mode.runsSoftRules)
            let rules = closet.isWalkIn ? walkIn : reachIn
            for rule in rules where mode.runsSoftRules || rule.severity == .hard {
                guard let index = indexByRule[rule.id] else { continue }
                var found = rule.evaluate(context).filter { $0.status != .notApplicable }
                guard !found.isEmpty else { continue }
                found = found.map { finding in
                    var finding = finding
                    finding.closetID = closet.closetID
                    guard mode.buildsDetail else { return RuleCatalog.withoutDetail(finding) }
                    finding.message = ClosetRegions.messagePrefix(closet.closetID) + finding.message
                    return finding
                }
                if onlyNotApplicable.remove(index) != nil { run.findings[index] = [] }
                if mode == .firstHardFailure,
                    let failure = IgnoredFindings.firstUncoveredFailure(in: found, ignores: ignored, parts: parts)
                {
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

/// A layout split into the regions it is judged in: the room without its closets' items, and each closet holding items
/// as a small room with its items alone (decisions 1314 and 1315). What judges an ignored finding reads the finding's
/// own region here.
struct ClosetParts: Sendable {
    let prepared: PreparedRoom
    /// The room's items, and those of any closet that could not be built as a room (one no higher than its opening's
    /// sill; decision 1430), which the room checks as it always did. With no closet item, the layout itself.
    let room: Layout
    /// Each prepared closet holding items, in the room's closet order, with the layout of its items: the closet's ID as
    /// its `roomID`, no zones.
    let closets: [(closet: PreparedRoom.PreparedCloset, layout: Layout)]

    init(_ layout: Layout, in prepared: PreparedRoom) {
        guard !prepared.closets.isEmpty else {
            self.prepared = prepared
            self.room = layout
            self.closets = []
            return
        }
        let split = ClosetRegions.split(layout, in: prepared.room)
        var room = split.room
        var closets: [(closet: PreparedRoom.PreparedCloset, layout: Layout)] = []
        for group in split.closets {
            guard let closet = prepared.closets.first(where: { $0.closetID == group.closetID }) else {
                room = ClosetRegions.rejoin(room, group.items)
                continue
            }
            var closetLayout = layout
            closetLayout.roomID = closet.closetID
            closetLayout.items = group.items
            closetLayout.zones = []
            closets.append((closet, closetLayout))
        }
        self.prepared = prepared
        self.room = room
        self.closets = closets
    }

    /// `layout` as one region, for a `RuleContext`, which carries one layout in one room.
    init(undivided layout: Layout, in prepared: PreparedRoom) {
        self.prepared = prepared
        self.room = layout
        self.closets = []
    }

    /// The prepared room and layout findings about `closetID` are judged in, the room's with `nil`; `nil` for a closet
    /// that holds no item.
    func region(_ closetID: String?) -> (room: PreparedRoom, layout: Layout)? {
        guard let closetID else { return (prepared, room) }
        return closets.first { $0.closet.closetID == closetID }.map { ($0.closet.room, $0.layout) }
    }
}
