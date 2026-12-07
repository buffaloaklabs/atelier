#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// The studio's own plan options, read from `StudioModel` rather than copied, in the blueprint look (decision
    /// 407). At 65 and 45 scene units a meter the fixed-size labels are large against the room, and the classic look
    /// already leaves `closet-1` unplaced in the bedrooms at these options; `knownUnplaced` is a ratchet that must
    /// match exactly, so a change that places a label removes its entry, and later label work (decisions 408 to 410)
    /// is meant to empty it.
    struct StudioPlanLabelTests {
        static let optionSets: [(name: String, options: PlanOptions, withLayouts: Bool)] = [
            ("planOptions", StudioModel.planOptions, true), ("compareOptions", StudioModel.compareOptions, true),
            ("annotationPlanOptions", StudioModel.annotationPlanOptions, false),
        ]

        static let knownUnplaced: [String: [String: [String]]] = [
            "planOptions": [
                "bedroom-bay": ["closet-1"],
                "bedroom-bay/armchair-blocks-bay-window": ["closet-1"],
                "bedroom-bay/dresser-before-closet": ["closet-1"],
                "bedroom-bay/good": ["closet-1"],
                "bedroom-rect": ["closet-1"],
                "bedroom-rect/bed-25-cm-from-wall": ["closet-1"],
                "bedroom-rect/bed-against-side-wall": ["closet-1"],
                "bedroom-rect/bench-at-foot": ["closet-1"],
                "bedroom-rect/bench-off-the-foot": ["closet-1"],
                "bedroom-rect/good": ["closet-1"],
                "bedroom-rect/nightstand-adrift": ["closet-1"],
                "bedroom-rect/style-classical-symmetry": ["closet-1"],
                "bedroom-rect/style-eclectic-bohemian": ["closet-1"],
                "bedroom-rect/style-japandi": ["closet-1"],
                "bedroom-rect/style-mid-century-modern": ["closet-1"],
                "bedroom-rect/style-none": ["closet-1"],
                "dining-rect/good": ["built-in-1"],
                "dining-rect/table-too-close-to-wall": ["built-in-1"],
                "living-narrow/walkway-50-cm": ["reading-chair-1"],
                "living-rect/table-overlaps-sofa": ["sofa-1"],
                "office-small/chair-boxed-in": ["radiator-1"],
                "office-small/desk-chair-turned-away": ["radiator-1"],
                "office-small/good": ["radiator-1"],
            ],
            "compareOptions": [
                "bedroom-bay": ["closet-1"],
                "bedroom-bay/armchair-blocks-bay-window": ["closet-1"],
                "bedroom-bay/dresser-before-closet": ["closet-1", "ceiling-light-1"],
                "bedroom-bay/good": ["closet-1"],
                "bedroom-rect": ["closet-1"],
                "bedroom-rect/bed-25-cm-from-wall": ["closet-1", "bed-1"],
                "bedroom-rect/bed-against-side-wall": ["closet-1"],
                "bedroom-rect/bench-at-foot": ["closet-1", "ceiling-light-1"],
                "bedroom-rect/bench-off-the-foot": ["closet-1", "ceiling-light-1"],
                "bedroom-rect/good": ["closet-1"],
                "bedroom-rect/nightstand-adrift": ["closet-1"],
                "bedroom-rect/style-classical-symmetry": ["closet-1"],
                "bedroom-rect/style-eclectic-bohemian": ["closet-1"],
                "bedroom-rect/style-japandi": ["closet-1"],
                "bedroom-rect/style-mid-century-modern": ["closet-1"],
                "bedroom-rect/style-none": ["closet-1"],
                "dining-rect/good": ["rug-1", "ceiling-light-1", "built-in-1"],
                "dining-rect/table-too-close-to-wall": ["built-in-1"],
                "living-dining-open/sideboard-on-column": ["sideboard-1"],
                "living-l-shaped/armchair-in-notch": ["armchair-2"],
                "living-l-shaped/ottoman-at-fireplace": ["ottoman-1"],
                "living-l-shaped/style-mid-century-modern": ["fireplace-1"],
                "living-narrow/good": ["reading-chair-1"],
                "living-narrow/route-through-seating": ["ceiling-light-2"],
                "living-narrow/rug-wall-to-wall": ["reading-chair-1"],
                "living-narrow/walkway-50-cm": ["reading-chair-1"],
                "living-rect/armchair-across-the-room": ["ceiling-light-1"],
                "living-rect/armchair-against-coffee-table": ["plant-1", "ceiling-light-1"],
                "living-rect/armchair-askew": ["ceiling-light-1"],
                "living-rect/armchair-back-to-door": ["plant-1", "ceiling-light-1"],
                "living-rect/bookshelf-blocks-window": ["ceiling-light-1"],
                "living-rect/ceiling-light-off-center": ["ceiling-light-1"],
                "living-rect/chair-in-door-swing": ["ceiling-light-1", "armchair-1"],
                "living-rect/coffee-table-30-inches": ["reading-chair-1"],
                "living-rect/coffee-table-too-small": ["ceiling-light-1"],
                "living-rect/good": ["ceiling-light-1"],
                "living-rect/legroom-30-cm": ["ceiling-light-1", "sofa-1"],
                "living-rect/legroom-36-cm": ["ceiling-light-1"],
                "living-rect/legroom-38-cm": ["ceiling-light-1"],
                "living-rect/no-focal-point": ["ceiling-light-1"],
                "living-rect/pendant-too-low": ["ceiling-light-1"],
                "living-rect/plant-ahead-of-door": ["ceiling-light-1"],
                "living-rect/plant-beside-door": ["ceiling-light-1"],
                "living-rect/plant-in-door-approach": ["ceiling-light-1", "plant-1"],
                "living-rect/reading-chair-facing-wall": ["ceiling-light-1"],
                "living-rect/rug-too-small": ["ceiling-light-1"],
                "living-rect/side-table-facing-wall": ["ceiling-light-1"],
                "living-rect/sofa-off-center": ["bookshelf-1", "ceiling-light-1"],
                "living-rect/sofa-through-wall": ["ceiling-light-1", "sofa-1"],
                "living-rect/table-overlaps-sofa": ["ceiling-light-1", "sofa-1"],
                "living-rect/tv-too-small-for-distance": ["ceiling-light-1"],
                "living-rect/walkway-20-inches": ["ceiling-light-1", "sofa-1", "bookshelf-1"],
                "office-small/chair-boxed-in": ["armchair-1", "floor-lamp-1", "ceiling-light-1", "radiator-1"],
                "office-small/desk-chair-turned-away": ["floor-lamp-1", "ceiling-light-1", "radiator-1"],
                "office-small/desk-facing-window": ["armchair-1", "floor-lamp-1", "ceiling-light-1", "radiator-1"],
                "office-small/good": ["ceiling-light-1", "radiator-1"],
            ],
            "annotationPlanOptions": [
                "bedroom-bay": ["closet-1"],
                "bedroom-rect": ["closet-1"],
            ],
        ]

        @Test(arguments: [0, 1, 2])
        func everyStudioPlanPlacesItsLabelsCleanly(_ index: Int) throws {
            let (name, studioOptions, withLayouts) = Self.optionSets[index]
            var options = studioOptions
            options.look = .blueprint
            let known = Self.knownUnplaced[name] ?? [:]
            let catalog = try FixtureCatalog()
            for roomName in catalog.rooms() {
                let room = try catalog.room(roomName)
                let bare = PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: options)
                #expect(bare.unplacedLabels == known[roomName] ?? [], "\(name) \(roomName): \(bare.unplacedLabels)")
                guard withLayouts else { continue }
                for variant in catalog.layouts(forRoom: roomName) {
                    let layout = try catalog.layout(room: roomName, variant: variant)
                    let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
                    let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
                    let fixture = "\(roomName)/\(variant)"
                    #expect(
                        scene.unplacedLabels == known[fixture] ?? [], "\(name) \(fixture): \(scene.unplacedLabels)")
                }
            }
        }
    }
#endif
