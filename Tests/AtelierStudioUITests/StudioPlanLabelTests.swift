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
                "living-narrow/walkway-50-cm": ["reading-chair-1"]
            ],
            "compareOptions": [
                "bedroom-bay/dresser-before-closet": ["dresser-1"],
                "bedroom-bay/good": ["ceiling-light-1"],
                // The walk-in is narrower than its door's label at this scale (decision 1319).
                "bedroom-closets": ["closetDoor-2"],
                "bedroom-closets/dresser-in-walk-in": ["closetDoor-2"],
                "bedroom-closets/good": ["closetDoor-2"],
                "bedroom-rect/bed-25-cm-from-wall": ["bed-1"],
                "dining-french/good": ["built-in-1"],
                "dining-rect/good": ["rug-1", "ceiling-light-1", "built-in-1"],
                "dining-rect/table-too-close-to-wall": ["built-in-1"],
                "living-dining-open/sideboard-on-column": ["sideboard-1"],
                "living-l-shaped/ottoman-at-fireplace": ["ottoman-1"],
                "living-narrow/good": ["table-lamp-1"],
                "living-narrow/route-through-seating": ["ceiling-light-2"],
                "living-narrow/rug-wall-to-wall": ["table-lamp-1"],
                "living-narrow/walkway-50-cm": ["ceiling-light-2", "reading-chair-1"],
                "living-rect/chair-in-door-swing": ["armchair-1"],
                "living-rect/coffee-table-30-inches": ["reading-chair-1"],
                "living-rect/legroom-30-cm": ["sofa-1"],
                "living-rect/plant-in-door-approach": ["plant-1"],
                "living-rect/sofa-off-center": ["reading-chair-1"],
                "living-rect/sofa-through-wall": ["sofa-1"],
                "living-rect/table-overlaps-sofa": ["plant-1", "sofa-1"],
                "living-rect/walkway-20-inches": ["sofa-1", "bookshelf-1"],
                "office-small/chair-boxed-in": ["floor-lamp-1", "ceiling-light-1", "radiator-1"],
                "office-small/desk-chair-turned-away": ["floor-lamp-1", "ceiling-light-1", "radiator-1"],
                "office-small/desk-facing-window": ["armchair-1", "floor-lamp-1", "radiator-1"],
                "office-small/good": ["ceiling-light-1", "radiator-1"],
            ],
            "annotationPlanOptions": [:],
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
