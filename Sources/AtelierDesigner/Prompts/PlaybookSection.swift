import AtelierCore
import Foundation

/// The design playbook's part of a planner prompt (spec section 8): the practice the selection took, the design
/// profile the brief names, and the person's own profile. The direct and intent prompts insert these sections after
/// `rules`.
public enum PlaybookSection {
    /// The sections for `selection`, in order: `playbook` ("Design playbook", the selected entries with their
    /// principles and what each looks like in a plan), when any entry was taken; `profile` ("Design profile: <title>"),
    /// when the selection has a profile; and `personal` ("Personal profile: <title>"), when the playbook has a personal
    /// profile: as much of it as the selection's budget kept, with a sentence saying what was left out, or only that
    /// sentence when it was left out whole. Every placeholder is filled from `constants`; every target's number comes
    /// from the profile's file. `forIntent` words what the profile allows in turns for the intent path, where the
    /// solver turns every item and the model gives no yaw.
    public static func sections(
        _ selection: PlaybookSelection, constants: RuleConstants, catalog: RuleCatalog, forIntent: Bool = false
    ) -> [PromptSection] {
        var sections: [PromptSection] = []
        let fill = PlaybookSelection.filler(constants: constants, catalog: catalog)
        let practice = selection.practiceText(filledBy: fill)
        if !practice.isEmpty {
            sections.append(
                PromptSection(id: "playbook", title: "Design playbook", body: practiceIntroduction + "\n\n" + practice))
        }
        if let profile = selection.profile {
            sections.append(
                PromptSection(
                    id: "profile", title: "Design profile: \(profile.title)",
                    body: profileBody(
                        profile, selection: selection, constants: constants, catalog: catalog, forIntent: forIntent,
                        fill: fill)))
        }
        if let personal = selection.personal {
            sections.append(
                PromptSection(
                    id: "personal", title: "Personal profile: \(personal.title)",
                    body: personalBody(
                        personal, leftOut: selection.personalEntriesLeftOut, followsProfile: selection.profile != nil,
                        constants: constants, catalog: catalog, fill: fill)))
        } else if let omitted = selection.omittedPersonal {
            sections.append(
                PromptSection(
                    id: "personal", title: "Personal profile: \(omitted.title)",
                    body: "The person's own profile was left out: it is too long for this prompt."))
        }
        return sections
    }

    /// The text `PlaybookSelection` measures against its token budget.
    static func budgetText(
        for selection: PlaybookSelection, constants: RuleConstants = .standard, catalog: RuleCatalog = .standard,
        forIntent: Bool = false, includeCoveringGuidance: Bool = false
    ) -> String {
        let playbookText = PromptSection.render(
            sections(selection, constants: constants, catalog: catalog, forIntent: forIntent))
        guard includeCoveringGuidance else { return playbookText }
        let guidance = CoveringsPromptSection.guidanceText(
            selection: selection, constants: constants, catalog: catalog)
        return guidance.isEmpty ? playbookText : playbookText + "\n\n" + guidance
    }

    /// The selection a prompt for `brief` takes from `playbook`: for the brief's room type, under the profile the brief
    /// names. A `profileID` naming no profile of the playbook selects as if it named none; the generators refuse such a
    /// brief before building a prompt.
    ///
    /// The budget is measured on these sections as the prompt renders them, headings and all
    /// (`PlaybookSelection.select`'s `render`), so everything they add counts against it.
    public static func selection(
        for brief: DesignBrief, playbook: Playbook, forIntent: Bool = false, includeCoveringGuidance: Bool = false
    ) -> PlaybookSelection {
        PlaybookSelection.select(
            from: playbook, roomType: brief.roomType, profile: brief.profileID.flatMap(playbook.profile(id:)),
            includeCoveringGuidance: includeCoveringGuidance,
            render: {
                budgetText(
                    for: $0, constants: .standard, catalog: .standard, forIntent: forIntent,
                    includeCoveringGuidance: includeCoveringGuidance)
            })
    }

    /// `sections` with the playbook's sections for `brief` inserted after `rules`; `sections` unchanged when
    /// `playbook` is `nil`.
    static func inserting(
        into sections: [PromptSection], brief: DesignBrief, playbook: Playbook?, forIntent: Bool,
        includeCoveringGuidance: Bool = false
    ) -> (sections: [PromptSection], selection: PlaybookSelection?) {
        guard let playbook else { return (sections, nil) }
        let selected = selection(
            for: brief, playbook: playbook, forIntent: forIntent, includeCoveringGuidance: includeCoveringGuidance)
        let added = Self.sections(
            selected, constants: .standard, catalog: .standard, forIntent: forIntent)
        var result = sections
        let index = (result.firstIndex { $0.id == "rules" }).map { $0 + 1 } ?? result.endIndex
        result.insert(contentsOf: added, at: index)
        return (result, selected)
    }

    /// The profile section's first sentence.
    static let profileOpening = "The person asked for this design direction."

    static let practiceIntroduction =
        "Practice for this kind of room, from the design playbook. The rules above decide whether a layout is valid; "
        + "these entries guide the choices the rules leave open."

    /// The profile section's text: its summary, each target in words, which turns it allows, the arrangement and avoid
    /// entries the selection took, and the rules whose findings defer to its targets (`Deferral`).
    static func profileBody(
        _ profile: DesignProfile, selection: PlaybookSelection, constants: RuleConstants, catalog: RuleCatalog,
        forIntent: Bool = false, fill: ((String) -> String)? = nil
    ) -> String {
        let fill = fill ?? PlaybookSelection.filler(constants: constants, catalog: catalog)
        var parts = [
            "\(profileOpening) \(profile.summary)"
        ]
        if !profile.tendencies.isEmpty {
            parts.append(aimFor(profile.tendencies, constants: constants))
        }
        parts.append(turns(profile, constants: constants, forIntent: forIntent))
        if let guidance = guidance(arrangement: selection.arrangement, avoid: selection.avoid, fill: fill) {
            parts.append(guidance)
        }
        parts.append(deferrals(profile, constants: constants, catalog: catalog))
        return parts.joined(separator: "\n\n")
    }

    /// The personal section's text: the profile's summary, that it wins over the design profile where the two differ
    /// (when there is one), its targets in words, the entries the budget kept, and how many it left out.
    static func personalBody(
        _ profile: DesignProfile, leftOut: Int, followsProfile: Bool, constants: RuleConstants, catalog: RuleCatalog,
        fill: (String) -> String
    ) -> String {
        var opening = "What the person has chosen in earlier designs. \(profile.summary)"
        if followsProfile {
            opening += " Where this profile and the design profile above differ, follow this one."
        }
        var parts = [opening]
        if !profile.tendencies.isEmpty {
            parts.append(aimFor(profile.tendencies, constants: constants))
        }
        if let guidance = guidance(arrangement: profile.arrangement, avoid: profile.avoid, fill: fill) {
            parts.append(guidance)
        }
        if leftOut > 0 {
            parts.append(
                "\(leftOut) more of the person's entries \(leftOut == 1 ? "was" : "were") left out to keep this prompt "
                    + "short.")
        }
        return parts.joined(separator: "\n\n")
    }

    private static func aimFor(_ tendencies: [Tendency], constants: RuleConstants) -> String {
        (["Aim for, measured on the finished layout:"]
            + tendencies.map { "- \(phrase(for: $0, constants: constants))." })
            .joined(separator: "\n")
            + "\nA layout that misses one of these is still valid: the rules above still decide that."
    }

    /// Which turns the profile allows: for the direct path, what the model may give; for the intent path, what the
    /// solver may use, since there the model gives no yaw.
    private static func turns(_ profile: DesignProfile, constants: RuleConstants, forIntent: Bool) -> String {
        let step = PromptFormat.degrees(constants.profileYawStep)
        var lines: [String] = []
        switch (forIntent, profile.allowsRugsOffDirections) {
        case (false, true): lines.append("Rugs may be turned off the room's directions, at any angle.")
        case (false, false): lines.append("Rugs keep to the room's directions, as the furniture does.")
        case (true, true): lines.append("Under this profile the solver may turn a rug off the room's directions.")
        case (true, false): lines.append("The solver keeps rugs to the room's directions, as it does the furniture.")
        }
        if profile.allowsAngledFurniture {
            lines.append(
                forIntent
                    ? "It may also turn furniture with a front to each \(step) step from the room's main direction, or "
                        + "to face its zone's focal point."
                    : "Furniture with a front may also stand at each \(step) step from the room's main direction, or "
                        + "turned to face its zone's focal point; no other angle.")
        }
        return lines.joined(separator: " ")
    }

    private static func guidance(
        arrangement: [GuidanceEntry], avoid: [GuidanceEntry], fill: (String) -> String
    ) -> String? {
        var lines: [String] = []
        if !arrangement.isEmpty {
            lines.append("Arrange:")
            lines += arrangement.map { "- \(fill($0.text))" }
        }
        if !avoid.isEmpty {
            lines.append("Avoid:")
            lines += avoid.map { "- \(fill($0.text))" }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// The sentence naming each rule some of whose findings `profile` defers, from `Deferral`'s own definition
    /// (`Deferral.rules(deferringUnder:catalog:)`), each with what is left out of the soft score and why, in words; a
    /// sentence saying none is when none is.
    private static func deferrals(_ profile: DesignProfile, constants: RuleConstants, catalog: RuleCatalog) -> String {
        let rules = Deferral.rules(deferringUnder: profile, catalog: catalog)
        guard !rules.isEmpty else {
            return "No rule gives way to this profile: every rule above judges the layout as written."
        }
        let clauses = rules.map { clause(for: $0.ruleID, dimension: $0.dimension, profile: profile, constants) }
        return "Under this profile, \(clauses.joined(separator: "; ")). Every other finding, and every hard rule, "
            + "judges the layout as written."
    }

    /// What `ruleID` leaves out of the soft score under `profile`, in words.
    private static func clause(
        for ruleID: RuleID, dimension: TendencyDimension, profile: DesignProfile, _ c: RuleConstants
    ) -> String {
        switch ruleID {
        case "wallAnchoring":
            return
                "wallAnchoring's findings on a sofa standing free, at least \(PromptFormat.meters(c.floatedWallClearance)) "
                + "from every wall, are left out of the soft score, since the profile's target for seats standing free "
                + "judges that instead"
        case "balance":
            return "balance counts toward the soft score only as far as the layout misses the profile's symmetry "
                + "target, and not at all once the layout meets it"
        case "alignment":
            var turned: [String] = []
            if profile.allowsRugsOffDirections { turned.append("a rug turned off the room's directions") }
            if profile.allowsAngledFurniture {
                turned.append(
                    "a piece standing at a \(PromptFormat.degrees(c.profileYawStep)) step or facing its zone's focal "
                        + "point")
            }
            return "alignment's findings on \(list(turned)) are left out of the soft score, since the profile allows "
                + "that turn"
        default:
            return "some of \(ruleID.rawValue)'s findings are left out of the soft score, where the profile's target "
                + "on \(dimensionWords(dimension)) judges the same thing"
        }
    }

    /// A tendency dimension in words, for a rule the clauses above do not describe.
    private static func dimensionWords(_ dimension: TendencyDimension) -> String {
        switch dimension {
        case .openFloor: "open floor"
        case .symmetry: "symmetry"
        case .floated: "seats standing free"
        case .seatingGroups: "seating groups"
        case .lowness: "low pieces"
        case .tallPieces: "tall pieces"
        case .lightSources: "lights"
        case .rugs: "rugs"
        case .plants: "plants"
        case .angledPieces: "pieces at an angle"
        case .storage: "storage"
        case .zones: "zones"
        }
    }

    /// `["a", "b", "c"]` → `"a, b or c"`.
    private static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " or " + items[items.count - 1]
    }

    // MARK: - Targets in words

    /// One target in words, with its number from the profile: "at least 75% of the floor left open, …", "no more
    /// than 1 plant", "at most 1.00 floor, table or wall lamps per 10 m² of floor".
    static func phrase(for tendency: Tendency, constants c: RuleConstants) -> String {
        let tall =
            "a floor piece with a front whose top is above \(PromptFormat.meters(c.tallPieceHeight))"
        switch tendency.measure {
        case .openFloor:
            return "\(share(tendency)) of the floor left open, not covered by floor furniture (rugs do not count)"
        case .symmetry:
            return "a symmetry of \(share(tendency)) in the main seating group, where 100% means every piece is "
                + "mirrored by a piece of its size across the line through the group's focal point"
        case .focalAxisOffset:
            return "the main seating group's center \(bounds(tendency, format: PromptFormat.meters)) to the side of "
                + "the line through its focal point (its seats, coffee tables and ottomans, each weighted by its "
                + "footprint)"
        case .floated:
            return "\(share(tendency)) of the lounge seats standing free, at least "
                + "\(PromptFormat.meters(c.floatedWallClearance)) from every wall"
        case .seatingGroups:
            return count(tendency, "seating group", "seating groups")
                + " (lounge seats within \(PromptFormat.meters(c.conversationDistanceAcceptable.upperBound)) of each "
                + "other form one group)"
        case .seatsServed:
            return "\(share(tendency)) of the lounge seats with a table within "
                + "\(PromptFormat.meters(c.seatTableReach)) and a floor, table or wall lamp within "
                + PromptFormat.meters(c.lampReach)
        case .lowness:
            return "a lowness of \(share(tendency)) among the lounge seats, ottomans and low tables, where 100% means "
                + "each is at the low end of its kind's typical height"
        case .tallPieces:
            return count(tendency, "tall piece", "tall pieces") + " (a tall piece is \(tall))"
        case .tallPiecesAgainstWalls:
            return "\(share(tendency)) of the tall pieces (\(tall)) standing against a wall"
        case .lampsPerTenSquareMeters:
            return "\(bounds(tendency, format: PromptFormat.number)) floor, table or wall lamps per 10 m² of floor"
        case .ceilingLightShare:
            return "\(share(tendency)) of the lights being ceiling lights"
        case .rugs:
            return count(tendency, "rug", "rugs")
        case .rugsOffDirections:
            return count(tendency, "rug turned off the room's directions", "rugs turned off the room's directions")
        case .plants:
            return count(tendency, "plant", "plants")
        case .angledPieces:
            return "\(share(tendency)) of the floor pieces with a front standing at an angle, against no wall and "
                + "off the room's square directions"
        case .storageWalls:
            return
                "the case pieces (bookshelves, shelving units, dressers, sideboards, console tables, TV stands and wardrobes) "
                + "against " + count(tendency, "wall", "walls")
                + ", each case piece standing against no wall counting as a wall of its own (measured with two or "
                + "more case pieces)"
        case .casesUnderWindows:
            return count(tendency, "case piece", "case pieces")
                + " standing against a wall beneath a window, its top no higher than the window's sill"
        case .naturalFocalZones:
            return count(tendency, "conversation or reading zone", "conversation or reading zones")
                + " with a lounge seat whose focal point is a window or a fireplace"
        case .diningGap:
            return "\(bounds(tendency, format: PromptFormat.meters)) between the dining table and chairs and the "
                + "nearest lounge seat, footprint to footprint (measured where the room holds both)"
        }
    }

    /// A share's bounds as percentages: "at least 75%", "at most 60%", "45–70%", "all", "none" or "exactly 50%".
    private static func share(_ tendency: Tendency) -> String {
        if let minimum = tendency.minimum, let maximum = tendency.maximum, minimum == maximum {
            if maximum >= 1 { return "all" }
            if maximum <= 0 { return "none" }
        }
        if let minimum = tendency.minimum, let maximum = tendency.maximum, minimum > 0, minimum < maximum {
            return PromptFormat.percent(minimum...maximum)
        }
        return bounds(tendency, format: PromptFormat.percent)
    }

    /// A count's bounds with its noun: "no tall piece", "no more than 1 plant", "at least 3 plants", "1 to 2 plants"
    /// or "exactly 1 rug". Each bound is the whole number it asks for, so the words allow what the fit counts as met
    /// (decision 1671).
    private static func count(_ tendency: Tendency, _ singular: String, _ plural: String) -> String {
        func whole(_ value: Double) -> String { String(format: "%.0f", value) }
        func noun(_ value: Double) -> String { value == 1 ? singular : plural }
        var minimum = tendency.minimum.map(Tendency.wholeMinimum)
        var maximum = tendency.maximum.map(Tendency.wholeMaximum)
        if let least = minimum, let most = maximum, least > most {
            // No whole number meets it, which only a target written by hand can say.
            (minimum, maximum) = (tendency.minimum, tendency.maximum)
        }
        switch (minimum, maximum) {
        case (let minimum?, let maximum?) where minimum == maximum:
            return maximum == 0 ? "no \(singular)" : "exactly \(whole(maximum)) \(noun(maximum))"
        case (let minimum?, let maximum?) where minimum > 0:
            return "\(whole(minimum)) to \(whole(maximum)) \(plural)"
        case (_, let maximum?):
            return maximum == 0 ? "no \(singular)" : "no more than \(whole(maximum)) \(noun(maximum))"
        case (let minimum?, nil):
            return "at least \(whole(minimum)) \(noun(minimum))"
        case (nil, nil):
            return "any number of \(plural)"
        }
    }

    /// Bounds in words, each written by `format`: "at least x", "at most y", "x–y" or "exactly x".
    private static func bounds(_ tendency: Tendency, format: (Double) -> String) -> String {
        switch (tendency.minimum, tendency.maximum) {
        case (let minimum?, let maximum?) where minimum == maximum: "exactly \(format(maximum))"
        case (let minimum?, let maximum?) where minimum > 0: "\(format(minimum))–\(format(maximum))"
        case (_, let maximum?): "at most \(format(maximum))"
        case (let minimum?, nil): "at least \(format(minimum))"
        case (nil, nil): "any"
        }
    }
}
