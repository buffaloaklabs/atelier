import AtelierCore
import Foundation

/// The prompt of the blind judge (Record of decisions, point 6): one case's layouts, each made under a different design
/// direction, shown in a seeded order as A, B, C and so on, and the directions, which the judge assigns to them as a
/// permutation.
///
/// The layouts are blind: each is `canonical(_:letter:)`, which renames every item `<kind>-<n>` and every zone
/// `zone-<n>` in a fixed order and drops the layout's name, rationale, style and provenance and every item's name and
/// rationale, so nothing a planner wrote can name its direction. Each is shown as its placement table, in meters, and,
/// when the caller attaches them, its plan. Only the directions part (`labelsText(_:)`) names a profile. Every number
/// in the prompt is Core's: positions and sizes come from the layouts, and the thresholds in a profile's arrangement
/// entries are filled from `RuleConstants`.
public enum JudgePrompt {
    /// One direction a layout may have been made under: a profile, or none.
    public struct Label: Sendable, Equatable {
        /// The profile's ID, or `RunInfo`'s `none` for no profile; what the judge names in its answer.
        public var id: String
        /// The profile's title; `nil` for none.
        public var title: String?
        /// The profile's summary; `nil` for none.
        public var summary: String?
        /// The profile's arrangement entries, placeholders filled.
        public var arrangement: [String]

        public init(id: String, title: String?, summary: String?, arrangement: [String]) {
            self.id = id
            self.title = title
            self.summary = summary
            self.arrangement = arrangement
        }

        /// The label of `profile`, its arrangement entries filled from `constants` and `catalog`, or the label of no
        /// profile, named `noneID`, when it is `nil`.
        public init(
            profile: DesignProfile?, noneID: String, constants: RuleConstants = .standard,
            catalog: RuleCatalog = .standard
        ) {
            guard let profile else {
                self.init(id: noneID, title: nil, summary: nil, arrangement: [])
                return
            }
            let fill = PlaybookSelection.filler(constants: constants, catalog: catalog)
            self.init(
                id: profile.id, title: profile.title, summary: profile.summary,
                arrangement: profile.arrangement.map { fill($0.text) })
        }
    }

    /// The words that stand for no profile.
    public static let noProfileText = "No profile: the designer's own judgment with no style asked for"

    /// The letters layouts are shown under, in order: `A`, `B`, …, at most 26.
    public static func letters(_ count: Int) -> [String] {
        precondition(count <= 26, "A judge call shows at most 26 layouts.")
        return (0..<count).map { String(UnicodeScalar(UInt8(65 + $0))) }
    }

    /// The order the case at `caseIndex` shows its `count` layouts in: `order[i]` is the index, among the labels, of
    /// the layout shown as the `i`-th letter. A Fisher–Yates shuffle drawn from `SeededGenerator(seed: seed)
    /// .split(caseIndex)`, so it depends only on the seed and the case's index, never on the labels' order.
    public static func order(count: Int, seed: UInt64, caseIndex: Int) -> [Int] {
        var generator = SeededGenerator(seed: seed).split(caseIndex)
        var order = Array(0..<count)
        guard count > 1 else { return order }
        for index in stride(from: count - 1, to: 0, by: -1) {
            let other = Int(generator.next() % UInt64(index + 1))
            order.swapAt(index, other)
        }
        return order
    }

    /// `layout` with nothing a planner wrote: every item renamed `<kind>-<n>` (numbered from 1 per kind, in order of
    /// kind, then position x, then z, then yaw, the old ID breaking a tie between items that coincide), with its name
    /// set to its new ID and no rationale; every zone renamed `zone-<n>` (in order of purpose, then of the zones'
    /// order in `layout`), with every item's zone and every focal point on an item renamed to match; the items in
    /// order of their new IDs' numbering; the layout named "Layout <letter>" with ID `layout-<letter>`, no rationale,
    /// no style, no proposed finishes or coverings (decisions 765 and 885), no ignored findings (decision 1410), and a
    /// provenance that names no model, no profile and no critique.
    public static func canonical(_ layout: Layout, letter: String) -> Layout {
        let layout = layout.withoutProposals().withoutIgnoredFindings()
        let items = layout.items.sorted { a, b in
            (a.kind.rawValue, a.position.x, a.position.z, a.yawDegrees, a.id)
                < (b.kind.rawValue, b.position.x, b.position.z, b.yawDegrees, b.id)
        }
        var counts: [FurnitureKind: Int] = [:]
        var itemIDs: [String: String] = [:]
        for item in items {
            counts[item.kind, default: 0] += 1
            itemIDs[item.id] = "\(item.kind.rawValue)-\(counts[item.kind] ?? 1)"
        }
        let zones = layout.zones.enumerated().sorted { a, b in
            (a.element.purpose.rawValue, a.offset) < (b.element.purpose.rawValue, b.offset)
        }.map(\.element)
        var zoneIDs: [String: String] = [:]
        for (index, zone) in zones.enumerated() where zoneIDs[zone.id] == nil {
            zoneIDs[zone.id] = "zone-\(index + 1)"
        }

        var canonical = layout
        canonical.id = "layout-\(letter.lowercased())"
        canonical.name = "Layout \(letter)"
        canonical.rationale = nil
        canonical.style = nil
        canonical.provenance = LayoutProvenance(path: .direct, createdAt: Date(timeIntervalSince1970: 0))
        canonical.items = items.map { item in
            var item = item
            item.id = itemIDs[item.id] ?? item.id
            item.name = item.id
            item.rationale = nil
            item.zoneID = item.zoneID.map { zoneIDs[$0] ?? "zone-unknown" }
            return item
        }
        canonical.zones = zones.map { zone in
            var zone = zone
            zone.id = zoneIDs[zone.id] ?? zone.id
            if case .item(let id) = zone.focalPoint { zone.focalPoint = .item(id: itemIDs[id] ?? id) }
            return zone
        }
        return canonical
    }

    /// The instructions every judge call carries: the judge's role, the language, that the plans and tables are
    /// measured, and the coordinate conventions.
    public static let instructions = """
        You are an interior designer examining furniture layouts for one room. Each layout was made for the same \
        person and the same brief, each under a different design direction. Your task is to tell which direction each \
        layout was made under, from the layouts alone. Write your rationale in American English.

        Every number about a layout is measured by software: the placement tables give each item's position, size \
        and turn. The item and zone IDs were renamed in a fixed order, so they carry no meaning beyond \
        an item's kind.

        \(Conventions.promptText)
        """

    /// The sentence added after the prompt when the layouts' plans are attached.
    public static func imageNote(letters: [String]) -> String {
        "The attached images are the plans of layouts \(letters.joined(separator: ", ")), in that order, each seen "
            + "from above with the same IDs as its table."
    }

    /// The instructions and prompt for one case: `layouts` are the case's layouts already made `canonical`, in the
    /// order shown, each with its letter; `labels` the directions, in any order.
    public static func prompt(
        room: Room, brief: DesignBrief, layouts: [(letter: String, layout: Layout)], labels: [Label]
    ) -> (instructions: String, prompt: String) {
        let sections = [
            PromptSection(id: "room", title: "The room", body: RoomDescriber.describe(room)),
            PromptSection(id: "brief", title: "The brief", body: brief.text),
            PromptSection(id: "layouts", title: "The layouts", body: layoutsText(layouts, in: room)),
            PromptSection(id: "labels", title: "The design directions", body: labelsText(labels)),
            PromptSection(id: "procedure", title: "How to answer", body: procedure(count: layouts.count)),
        ]
        return (instructions, PromptSection.render(sections))
    }

    /// The layouts part: an introduction, then each layout's placement table under its letter, followed by the note on
    /// the items it does not show, when there are any (`ClosetItemsNote`, decision 1317).
    public static func layoutsText(_ layouts: [(letter: String, layout: Layout)], in room: Room) -> String {
        let entries = layouts.map { letter, layout in
            let shown = ClosetItemsNote.shown(layout, in: room)
            return "### Layout \(letter)\n\n" + table(shown.layout) + (shown.note.map { "\n\n" + $0 } ?? "")
        }
        return ([layoutsIntroduction] + entries).joined(separator: "\n\n")
    }

    /// The directions part: an introduction, then each direction by its ID, with its title, summary and arrangement
    /// entries, or the words for no profile.
    public static func labelsText(_ labels: [Label]) -> String {
        let entries = labels.map { label -> String in
            guard let title = label.title else { return "- `\(label.id)`: \(noProfileText)." }
            var text = "- `\(label.id)`: \(title). \(label.summary ?? "")"
            if !label.arrangement.isEmpty {
                text += "\n" + label.arrangement.map { "    - \($0)" }.joined(separator: "\n")
            }
            return text
        }
        return ([labelsIntroduction] + entries).joined(separator: "\n")
    }

    /// One layout's placement table, in meters and degrees: one line per item (its ID, kind, footprint center, width ×
    /// depth × height, yaw, mount, elevation when off the floor, zone, and whether the person keeps it), then one line
    /// per zone (its ID, purpose and focal point).
    static func table(_ layout: Layout) -> String {
        var lines = ["Items: ID, kind, center (x, z), width × depth × height, yaw, mount, zone."]
        for item in layout.items {
            var line =
                "- \(QuotedName.id(item.id)): \(item.kind.rawValue), at \(PromptFormat.point(item.position)), "
                + "\(PromptFormat.number(item.size.width)) × \(PromptFormat.number(item.size.depth)) × "
                + "\(PromptFormat.number(item.size.height)) m, yaw \(PromptFormat.degrees(item.yawDegrees)), "
                + item.mount.rawValue
            if item.elevation > 0 { line += " at \(PromptFormat.meters(item.elevation)) up" }
            line += item.zoneID.map { ", \(QuotedName.id($0))" } ?? ", no zone"
            if item.locked { line += ", kept by the person" }
            lines.append(line)
        }
        if !layout.zones.isEmpty {
            lines.append("Zones:")
            for zone in layout.zones {
                lines.append("- \(QuotedName.id(zone.id)): \(zone.purpose.rawValue), \(focus(zone.focalPoint))")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func focus(_ focalPoint: FocalPoint?) -> String {
        switch focalPoint {
        case nil: "no focal point"
        case .item(let id): "facing \(QuotedName.id(id))"
        case .opening(let id): "facing \(QuotedName.id(id))"
        case .feature(let id): "facing \(QuotedName.id(id))"
        case .wallPoint(let wallID, let offset): "facing \(QuotedName.id(wallID)) at \(PromptFormat.meters(offset))"
        }
    }

    static let layoutsIntroduction = """
        Each layout below is one designer's complete answer to the brief, made under one of the design directions \
        that follow. Each is given as its placement table, and as its plan when the plans are attached.
        """

    static let labelsIntroduction = """
        Each layout was made under exactly one of these directions, and each direction was used for exactly one \
        layout. Name a direction by its ID, the word in backticks.
        """

    static func procedure(count: Int) -> String {
        let letters = letters(count)
        return """
            1. Study each layout: how much floor is left open, how symmetrical it is, how low and how many the pieces \
            are, how the seats are grouped and turned, the rugs, plants and lights.
            2. Compare the layouts with each other and with the directions.
            3. Assign every layout (\(letters.joined(separator: ", "))) to one direction, using each direction \
            exactly once: \(count) assignments in all.
            4. Say in two or three sentences what gave each direction away.
            """
    }

    /// Everything a judge call tells the model that depends on no case: the instructions, the introductions, the
    /// procedure for five layouts and the answer's schema. `atelier eval judge` records it, with its digest, so
    /// results made with different prompts can be told apart.
    public static var templateText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let schema = (try? encoder.encode(JudgeAnswer.generationSchema)).map { String(decoding: $0, as: UTF8.self) }
        return "=== instructions ===\n\(instructions)\n=== image note ===\n\(imageNote(letters: letters(5)))\n"
            + "=== layouts ===\n\(layoutsIntroduction)\n=== labels ===\n\(labelsIntroduction)\n"
            + "=== no profile ===\n\(noProfileText)\n=== procedure ===\n\(procedure(count: 5))\n"
            + "=== schema ===\n\(schema ?? "")\n"
    }
}
