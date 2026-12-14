import Foundation

/// One entry a selection takes: a playbook entry with the path and title of the file it is in, or one of a profile's
/// guidance entries.
public enum SelectedEntry: Sendable, Equatable {
    /// From a file for the room type.
    case roomType(path: String, fileTitle: String, entry: PlaybookEntry)
    /// From a file for every room.
    case general(path: String, fileTitle: String, entry: PlaybookEntry)
    /// From the profile's `## Arrangement` section.
    case arrangement(GuidanceEntry)
    /// From the profile's `## Avoid` section.
    case avoid(GuidanceEntry)
    /// From the profile's `## Window coverings` section.
    case coveringGuidance(GuidanceEntry)
}

private enum PersonalGuidanceSection {
    case arrangement, avoid, coveringGuidance
}

/// What of the playbook goes into one prompt: the entries for a room type and a profile, within a token budget.
public struct PlaybookSelection: Sendable, Equatable {
    /// Record of decisions, point 5.
    public static let defaultBudgetTokens = 2500

    /// The entries taken, in the order they were taken.
    public var entries: [SelectedEntry]
    public var profile: DesignProfile?
    /// The owner's personal profile, rendered last: the playbook's, with as many of its entries as the budget holds
    /// (`personalEntriesLeftOut`); `nil` when there is none, or when it does not fit the budget even with none of its
    /// entries (`omittedPersonal`).
    public var personal: DesignProfile?
    /// How many of the personal profile's guidance entries the budget left out, taken from the end: covering guidance
    /// when included, its avoid entries, then its arrangement entries.
    public var personalEntriesLeftOut: Int
    /// The playbook's personal profile when the budget left it out whole: its heading, summary and targets alone do not
    /// fit. `nil` otherwise.
    public var omittedPersonal: DesignProfile?
    /// The estimated tokens of the text the budget was measured on (`select`'s `render`, by default
    /// `text(constants:catalog:)` with the constants and catalog the selection was made with): headings, summaries and
    /// filled placeholders included.
    public var estimatedTokens: Int
    /// How many entries the budget left out, the personal profile's apart.
    public var trimmed: Int

    public init(
        entries: [SelectedEntry], profile: DesignProfile?, personal: DesignProfile?, estimatedTokens: Int, trimmed: Int,
        personalEntriesLeftOut: Int = 0, omittedPersonal: DesignProfile? = nil
    ) {
        self.entries = entries
        self.profile = profile
        self.personal = personal
        self.estimatedTokens = estimatedTokens
        self.trimmed = trimmed
        self.personalEntriesLeftOut = personalEntriesLeftOut
        self.omittedPersonal = omittedPersonal
    }

    /// A text's tokens, estimated as its UTF-8 bytes over four, rounded up.
    public static func estimatedTokens(_ text: String) -> Int {
        (text.utf8.count + 3) / 4
    }

    /// The entries for `roomType` under `profile`, within `budgetTokens`.
    ///
    /// The playbook's personal profile comes first: it is kept whole when the text rendered with it alone fits the
    /// budget; otherwise its entries are left out from the end (covering guidance when included, avoid entries, then
    /// arrangement entries) until it fits, and when it does not fit with none of them it is left out whole
    /// (`omittedPersonal`). What it keeps counts against the budget from the start. Then three sources take turns,
    /// each in its own order: the profile's arrangement entries, its avoid entries and, when `includeCoveringGuidance`
    /// is `true`, its window covering entries; the entries of the files whose `appliesTo` holds `roomType` (none for
    /// `other` and `unspecified`), by file path and in file order; and the entries of the files for every room
    /// (`general.md`), the same way. Entries are taken whole until the text rendered with the next would pass the
    /// budget, and `trimmed` counts every entry left. The budget is measured on `render`'s text for the selection (by
    /// default `text(constants:catalog:)`, with placeholders filled from `constants` and `catalog`), so a prompt that
    /// renders the selection with more around it measures that.
    public static func select(
        from playbook: Playbook,
        roomType: RoomType,
        profile: DesignProfile?,
        budgetTokens: Int = PlaybookSelection.defaultBudgetTokens,
        constants: RuleConstants = .standard,
        catalog: RuleCatalog = .standard,
        includeCoveringGuidance: Bool = false,
        render: (@Sendable (PlaybookSelection) -> String)? = nil
    ) -> PlaybookSelection {
        func tokens(_ entries: [SelectedEntry], personal: DesignProfile?, leftOut: Int, omitted: DesignProfile?) -> Int
        {
            let selection = PlaybookSelection(
                entries: entries, profile: profile, personal: personal, estimatedTokens: 0, trimmed: 0,
                personalEntriesLeftOut: leftOut, omittedPersonal: omitted)
            return estimatedTokens(render?(selection) ?? selection.text(constants: constants, catalog: catalog))
        }

        var personal = playbook.personal
        var personalLeftOut = 0
        var omitted: DesignProfile?
        if let whole = personal {
            // Its entries in order, arrangement, avoid, then covering guidance when asked; it keeps the longest prefix
            // that fits, found by bisection, since its text only grows with each entry kept.
            let coveringGuidance = includeCoveringGuidance ? (whole.coveringGuidance ?? []) : []
            let all =
                whole.arrangement.map { (section: PersonalGuidanceSection.arrangement, entry: $0) }
                + whole.avoid.map { (section: PersonalGuidanceSection.avoid, entry: $0) }
                + coveringGuidance.map { (section: PersonalGuidanceSection.coveringGuidance, entry: $0) }
            func keeping(_ count: Int) -> DesignProfile {
                var kept = whole
                let prefix = all.prefix(count)
                kept.arrangement = prefix.filter { $0.section == .arrangement }.map(\.entry)
                kept.avoid = prefix.filter { $0.section == .avoid }.map(\.entry)
                let keptCoveringGuidance = prefix.filter { $0.section == .coveringGuidance }.map(\.entry)
                kept.coveringGuidance = keptCoveringGuidance.isEmpty ? nil : keptCoveringGuidance
                return kept
            }
            func fits(_ count: Int) -> Bool {
                tokens([], personal: keeping(count), leftOut: all.count - count, omitted: nil) <= budgetTokens
            }
            if fits(all.count) {
                personal = keeping(all.count)
            } else if !fits(0) {
                omitted = whole
                personal = nil
            } else {
                var low = 0
                var high = all.count
                while high - low > 1 {
                    let middle = (low + high) / 2
                    if fits(middle) { low = middle } else { high = middle }
                }
                personal = keeping(low)
                personalLeftOut = all.count - low
            }
        }

        let profileEntries = profile.map { guidance($0, includeCoveringGuidance: includeCoveringGuidance) } ?? []
        let typed = roomType != .other && roomType != .unspecified
        let roomEntries = playbook.files.filter { typed && $0.appliesTo.contains(roomType) }.flatMap { file in
            file.entries.map { SelectedEntry.roomType(path: file.path, fileTitle: file.title, entry: $0) }
        }
        let generalEntries = playbook.files.filter(\.isGeneral).flatMap { file in
            file.entries.map { SelectedEntry.general(path: file.path, fileTitle: file.title, entry: $0) }
        }

        var queues = [profileEntries[...], roomEntries[...], generalEntries[...]]
        var taken: [SelectedEntry] = []
        var used = tokens([], personal: personal, leftOut: personalLeftOut, omitted: omitted)
        var turn = 0
        while queues.contains(where: { !$0.isEmpty }) {
            let source = turn % queues.count
            turn += 1
            guard let next = queues[source].first else { continue }
            let with = tokens(taken + [next], personal: personal, leftOut: personalLeftOut, omitted: omitted)
            guard with <= budgetTokens else { break }
            taken.append(next)
            used = with
            queues[source].removeFirst()
        }
        return PlaybookSelection(
            entries: taken, profile: profile, personal: personal, estimatedTokens: used,
            trimmed: queues.map(\.count).reduce(0, +), personalEntriesLeftOut: personalLeftOut,
            omittedPersonal: omitted)
    }

    private static func guidance(_ profile: DesignProfile, includeCoveringGuidance: Bool) -> [SelectedEntry] {
        var entries = profile.arrangement.map(SelectedEntry.arrangement) + profile.avoid.map(SelectedEntry.avoid)
        if includeCoveringGuidance, let coveringGuidance = profile.coveringGuidance {
            entries += coveringGuidance.map(SelectedEntry.coveringGuidance)
        }
        return entries
    }

    // MARK: - Rendering

    /// The selection as text for a prompt, every placeholder replaced by its threshold from `constants`: a length in
    /// meters and in feet and inches ("0.36–0.46 m (1′ 2″–1′ 6″)", "at least 1.22 m (4′ 0″)"), an angle in degrees, a
    /// ratio as a number. The profile's entries come first, then each room-type file's, then the general ones, each
    /// group in the order taken, and the personal profile last.
    public func text(constants: RuleConstants, catalog: RuleCatalog) -> String {
        let fill = Self.filler(constants: constants, catalog: catalog)
        var sections: [String] = []

        if let profile {
            sections.append(
                Self.profileSection(
                    heading: "Design direction: \(profile.title). \(profile.summary)",
                    arrangement: arrangement, avoid: avoid, coveringGuidance: coveringGuidance, fill: fill))
        }
        let practice = practiceText(constants: constants, catalog: catalog)
        if !practice.isEmpty { sections.append(practice) }
        if let personal {
            sections.append(
                Self.profileSection(
                    heading: "The owner's own taste: \(personal.title). \(personal.summary)",
                    arrangement: personal.arrangement, avoid: personal.avoid,
                    coveringGuidance: personal.coveringGuidance ?? [], fill: fill))
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    /// The profile's arrangement entries the selection took, in the order taken.
    public var arrangement: [GuidanceEntry] {
        entries.compactMap { if case .arrangement(let entry) = $0 { entry } else { nil } }
    }

    /// The profile's avoid entries the selection took, in the order taken.
    public var avoid: [GuidanceEntry] {
        entries.compactMap { if case .avoid(let entry) = $0 { entry } else { nil } }
    }

    /// The profile's window covering entries the selection took, in the order taken.
    public var coveringGuidance: [GuidanceEntry] {
        entries.compactMap { if case .coveringGuidance(let entry) = $0 { entry } else { nil } }
    }

    /// The playbook entries taken, placeholders filled from `constants`: each room-type file's, then the general ones,
    /// each file under its title and in the order its first entry was taken, one line per entry with its principle and
    /// what it looks like in a plan. Empty when no playbook entry was taken.
    public func practiceText(constants: RuleConstants, catalog: RuleCatalog) -> String {
        practiceText(filledBy: Self.filler(constants: constants, catalog: catalog))
    }

    /// `practiceText(constants:catalog:)` with placeholders filled by `fill`, a `filler(constants:catalog:)`, so a
    /// caller rendering many texts reads the thresholds once.
    public func practiceText(filledBy fill: (String) -> String) -> String {
        var groups: [(path: String, title: String, isGeneral: Bool, entries: [PlaybookEntry])] = []
        for selected in entries {
            let file: (path: String, title: String, isGeneral: Bool, entry: PlaybookEntry)
            switch selected {
            case .roomType(let path, let title, let entry): file = (path, title, false, entry)
            case .general(let path, let title, let entry): file = (path, title, true, entry)
            case .arrangement, .avoid, .coveringGuidance: continue
            }
            if let index = groups.firstIndex(where: { $0.path == file.path }) {
                groups[index].entries.append(file.entry)
            } else {
                groups.append((file.path, file.title, file.isGeneral, [file.entry]))
            }
        }
        return (groups.filter { !$0.isGeneral } + groups.filter(\.isGeneral)).map { group in
            let lines = group.entries.map { "- \($0.title): \(fill($0.principle)) In a plan: \(fill($0.inPlan))" }
            return ([group.title + ":"] + lines).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// `text` with every placeholder `catalog`'s rules declare replaced by its threshold from `constants`, in words,
    /// as `text(constants:catalog:)` writes it; a placeholder naming no declared threshold is left as written.
    public static func fill(_ text: String, constants: RuleConstants, catalog: RuleCatalog) -> String {
        filler(constants: constants, catalog: catalog)(text)
    }

    /// What `fill(_:constants:catalog:)` does, with the thresholds read once: for a caller that fills many texts.
    public static func filler(constants: RuleConstants, catalog: RuleCatalog) -> @Sendable (String) -> String {
        let thresholds = Dictionary(
            catalog.rules.map { ($0.id, $0.thresholds(constants)) }, uniquingKeysWith: { first, _ in first })
        return { filling($0, thresholds: thresholds) }
    }

    private static func profileSection(
        heading: String, arrangement: [GuidanceEntry], avoid: [GuidanceEntry],
        coveringGuidance: [GuidanceEntry] = [], fill: (String) -> String
    ) -> String {
        var lines = [heading]
        if !arrangement.isEmpty {
            lines.append("Arrange:")
            lines += arrangement.map { "- \(fill($0.text))" }
        }
        if !avoid.isEmpty {
            lines.append("Avoid:")
            lines += avoid.map { "- \(fill($0.text))" }
        }
        if !coveringGuidance.isEmpty {
            lines.append("Window coverings:")
            lines += coveringGuidance.map { "- \(fill($0.text))" }
        }
        return lines.joined(separator: "\n")
    }

    /// `text` with each placeholder the thresholds declare replaced by its range in words; others are left as written.
    static func filling(_ text: String, thresholds: [RuleID: [RuleThreshold]]) -> String {
        var result = ""
        var rest = text.startIndex
        for placeholder in ThresholdPlaceholder.all(in: text) {
            result += text[rest..<placeholder.range.lowerBound]
            if let (unit, range) = placeholder.threshold(in: thresholds) {
                result += describe(range, unit: unit)
            } else {
                result += placeholder.text
            }
            rest = placeholder.range.upperBound
        }
        return result + text[rest...]
    }

    /// A range in words with its unit: "0.36–0.46 m (1′ 2″–1′ 6″)", "at least 0.91 m (3′ 0″)", "at most 15°",
    /// "exactly 0 m (0′ 0″)", or "0.5–0.667".
    static func describe(_ range: ClosedRange<Double>, unit: RuleMeasurement.Unit) -> String {
        func value(_ number: Double) -> String {
            switch unit {
            case .meters: "\(Self.number(number)) m (\(Length.feetAndInches(number)))"
            case .degrees: "\(Self.number(number))°"
            case .ratio: Self.number(number)
            }
        }
        let lower = range.lowerBound
        let upper = range.upperBound
        switch (lower.isFinite, upper.isFinite) {
        case (true, true) where lower == upper: return "exactly \(value(lower))"
        case (true, true) where lower == 0, (false, true): return "at most \(value(upper))"
        case (true, false): return "at least \(value(lower))"
        case (false, false): return "any value"
        case (true, true):
            switch unit {
            case .meters:
                return "\(number(lower))–\(number(upper)) m "
                    + "(\(Length.feetAndInches(lower))–\(Length.feetAndInches(upper)))"
            case .degrees: return "\(number(lower))–\(number(upper))°"
            case .ratio: return "\(number(lower))–\(number(upper))"
            }
        }
    }

    /// A number to three decimals at most, without trailing zeros.
    static func number(_ value: Double) -> String {
        var text = String(format: "%.3f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
