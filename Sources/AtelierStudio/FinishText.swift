import AtelierCore
import Foundation

/// The words the inspector and the finish sheet show for finishes (decision 766).
public enum FinishText {
    /// Under every chip and in the sheet: the screen and the export only approximate a color.
    public static let approximate = "Colors on screen and in the export are approximate."

    /// The example an empty Name field shows: a paint's for a wall, a floor's for a floor (decision 1556).
    public static func namePrompt(for surface: TileSurface) -> String {
        switch surface {
        case .wall: "Chantilly Lace"
        case .floor: "Natural Oak"
        }
    }

    /// Under `approximate` in the sheet (decision 838): a page's or a photo's color is a screen value.
    public static let nixHint = "A Nix reading of the physical chip is truer than a page's or a photo's color."

    /// Under the L*a*b* entry.
    public static let labNote =
        "CIELAB under illuminant D65 with the 2° observer. A Nix reading taken in that setting is entered as it reads."

    /// Under `form`'s L*a*b* entry: `designerNote` while the color is still the designer's (decision 1272), else
    /// `labNote`.
    public static func labNote(for form: FinishForm) -> String {
        form.isDesigners ? designerNote : labNote
    }

    /// The same under a covering's color (decision 1504).
    public static func labNote(for form: CoveringForm) -> String {
        form.isDesigners ? designerNote : labNote
    }

    /// Under the photo entry.
    public static let photoNote =
        "A photo carries the room's light and the camera's white balance, so a white wall under warm bulbs "
        + "photographs cream."

    /// After a proposed finish the designer suggested (decision 1271).
    public static let designerMark = "suggested by the designer"

    /// Over a designer's finish, or its covering's color, in the sheet.
    public static let designerNote = "The designer suggested this color. It was not measured."

    /// A kind in words: "Paint", "Wood".
    public static func kind(_ kind: SurfaceKind) -> String {
        switch kind {
        case .paint: "Paint"
        case .wood: "Wood"
        case .tile: "Tile"
        case .carpet: "Carpet"
        case .concrete: "Concrete"
        case .other: "Other"
        }
    }

    /// A finish beside its chip: "Wood · White oak", "Paint", "Paint · Chantilly Lace · image" when it shows an image
    /// (decision 826), "Wood · White oak · tiled" when the image is tiled (decision 1190), "Wood · MagicPlan's 'Hardwood'"
    /// for an imported floor type without a name (decision 1387), or "Not set". A pattern repeated over a finish whose
    /// kind is paint is not paint: it reads "Wallpaper · Made-up Fern · tiled" with `onWalls`, and without a kind
    /// elsewhere (decision 1752).
    public static func chip(_ finish: SurfaceFinish?, onWalls: Bool = false) -> String {
        guard let finish else { return "Not set" }
        let label = finish.name ?? magicPlanWord(finish).map { "MagicPlan's '\($0)'" }
        if finish.kind == .paint, finish.image?.tile != nil {
            return [onWalls ? "Wallpaper" : label == nil ? "Pattern" : nil, label, "tiled"].compactMap { $0 }
                .joined(separator: " · ")
        }
        let named = label.map { "\(kind(finish.kind)) · \($0)" } ?? kind(finish.kind)
        guard let image = finish.image else { return named }
        return image.tile == nil ? "\(named) · image" : "\(named) · tiled"
    }

    /// A room's floor as MagicPlan gave it: "Floor: wood, from MagicPlan's 'Hardwood'" (decision 1387); `nil` for a floor
    /// a person chose, or none.
    public static func importedFloor(_ finish: SurfaceFinish?) -> String? {
        finish.flatMap(fromMagicPlan).map { "Floor: \($0)" }
    }

    /// "wood, from MagicPlan's 'Hardwood'"; `nil` for a finish that is not MagicPlan's.
    static func fromMagicPlan(_ finish: SurfaceFinish) -> String? {
        magicPlanWord(finish).map { "\(kind(finish.kind).lowercased()), from MagicPlan's '\($0)'" }
    }

    /// A finish in a sentence, by its kind and its name or MagicPlan's word: "wood, White oak", "tile, MagicPlan's
    /// 'Tile'" or "paint". A person's finish also says that it has a color, in the words of `color`, or an image: "wood,
    /// with your color", "tile, Made-up Slate, with a color and an image". The color is never named.
    static func inWords(_ finish: SurfaceFinish, color: String = "a color") -> String {
        let kind = kind(finish.kind).lowercased()
        if let word = magicPlanWord(finish) { return "\(kind), MagicPlan's '\(word)'" }
        let has = [finish.color.map { _ in color }, finish.image.map { _ in "an image" }].compactMap { $0 }
        return
            ([kind, finish.name].compactMap { $0 } + (has.isEmpty ? [] : ["with \(has.joined(separator: " and "))"]))
            .joined(separator: ", ")
    }

    /// Beside a chip whose finish has no color, so its kind's stands in (decision 1387); `nil` for one that has.
    public static func usualColorNote(_ finish: SurfaceFinish?) -> String? {
        guard let finish, finish.color == nil else { return nil }
        return "Drawn in the kind's usual color, not a color anyone gave."
    }

    /// MagicPlan's word for a floor type still as it gave it; `nil` for any other finish.
    static func magicPlanWord(_ finish: SurfaceFinish) -> String? {
        guard case .imported(.magicPlan, let word) = finish.source else { return nil }
        return word
    }

    /// What several features are finished in together: "Paint · Hale Navy", "Mixed" or "Not set" (decision 1377).
    public static func builtIns(_ finish: BuiltInRow.Finish) -> String {
        switch finish {
        case .notSet: chip(nil)
        case .one(let finish): chip(finish)
        case .mixed: "Mixed"
        }
    }

    /// A finish by its name alone: "Hale Navy", else its color's hex, "#2B3A4F", else its kind, "paint".
    static func name(_ finish: SurfaceFinish) -> String {
        finish.name ?? finish.color.map(FinishForm.hex(of:)) ?? kind(finish.kind).lowercased()
    }

    /// A fixed feature's finishes by name: "Hale Navy", "Hale Navy with a top in White Oak", "a top in White Oak"; `nil`
    /// when it has none.
    static func finish(of feature: FixedFeature) -> String? {
        let top = feature.counterFinish.map { "a top in \(name($0))" }
        guard let body = feature.bodyFinish.map(name) else { return top }
        return top.map { "\(body) with \($0)" } ?? body
    }

    /// The walls' finish, and how many walls have their own: "Paint · Chantilly Lace · 2 walls differ", "1 wall
    /// differs", or "Each wall its own" when every wall has one.
    public static func walls(_ surfaces: RoomSurfaces?, wallCount: Int) -> String {
        let differing = surfaces?.wallFinishes.count ?? 0
        if differing > 0, differing >= wallCount { return "Each wall its own" }
        let base = surfaces?.walls
        let differs = differing == 1 ? "1 wall differs" : "\(differing) walls differ"
        switch (base, differing) {
        case (nil, 0): return chip(nil)
        case (nil, _): return differs
        case (let base?, 0): return chip(base, onWalls: true)
        case (let base?, _): return "\(chip(base, onWalls: true)) · \(differs)"
        }
    }

    /// A proposed finish: "As the room" when the layout proposes none, the chip's words with "same as the room" when
    /// it proposes what the room has, and with `designerMark` when the designer suggested it (decision 1271).
    public static func proposed(_ finish: SurfaceFinish?, room: SurfaceFinish?) -> String {
        guard let finish else { return "As the room" }
        let text = finish == room ? "\(chip(finish)) · same as the room" : chip(finish)
        return marked(text, byDesigner: finish.source == .designer)
    }

    /// The proposed walls: "As the room" when the layout proposes nothing for them, else `walls(_:wallCount:)` of
    /// the proposal, with "same as the room" when it matches the room's walls, and with `designerMark` when the
    /// designer suggested any of the walls' finishes (decision 1271).
    public static func proposedWalls(_ proposal: RoomSurfaces?, room: RoomSurfaces?, wallCount: Int) -> String {
        guard let proposal, proposal.walls != nil || !proposal.wallFinishes.isEmpty else { return "As the room" }
        let text = walls(proposal, wallCount: wallCount)
        let same = proposal.walls == room?.walls && proposal.wallFinishes == (room?.wallFinishes ?? [])
        return marked(
            same ? "\(text) · same as the room" : text,
            byDesigner: RoomSurfaces(walls: proposal.walls, wallFinishes: proposal.wallFinishes).hasDesignerFinish)
    }

    private static func marked(_ text: String, byDesigner: Bool) -> String {
        byDesigner ? "\(text) · \(designerMark)" : text
    }
}
