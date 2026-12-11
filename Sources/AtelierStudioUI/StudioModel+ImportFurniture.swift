#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A MagicPlan import's furniture as owned pieces, in the import mode (decisions 570 and 577).
    extension StudioModel {
        /// The furniture of the import shown, against the house's catalog as it was read.
        struct ImportFurniture: Equatable {
            var recordID: String
            var plan: FurnitureImportPlan
            /// Whether the Furniture row is selected, its details shown in place of the found room's.
            var isShown = false
        }

        /// Reads the furniture of the MagicPlan record `record` against the catalog, or clears it for a capture, a
        /// record whose plan cannot be read, or a plan with no furniture; keeps whether it was shown.
        func readImportFurniture(_ record: ImportRecord) {
            guard record.kind == .magicPlan, let data = importLibrary.planXML(of: record.id),
                let furniture = try? MagicPlanFurniture.read(planXML: data),
                let pieces = try? pieceCatalog.pieces()
            else {
                importFurniture = nil
                return
            }
            let plan = FurnitureImportPlan(furniture: furniture, catalog: pieces)
            guard !plan.isEmpty else {
                importFurniture = nil
                return
            }
            let wasShown = importFurniture?.recordID == record.id && importFurniture?.isShown == true
            importFurniture = ImportFurniture(recordID: record.id, plan: plan, isShown: wasShown)
        }

        /// Selects the Furniture row of the import shown.
        func selectImportFurniture() {
            guard var furniture = importFurniture, furniture.recordID == importReview?.record.id else { return }
            furniture.isShown = true
            importFurniture = furniture
        }

        /// Adds the furniture's pieces to the catalog as owned pieces (`PieceCatalog.addFurniture`) off the main actor,
        /// then reads the pieces and the furniture again and says how many were added.
        func addImportFurniture() async {
            guard let furniture = importFurniture, !furniture.plan.additions.isEmpty, !isAnswering,
                let record = importReview?.record, record.id == furniture.recordID
            else { return }
            isAnswering = true
            defer { isAnswering = false }
            let catalog = pieceCatalog
            let plan = furniture.plan
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws(PieceCatalogError) -> PieceCatalog.FurnitureAddition in
                    try catalog.addFurniture(plan)
                }
            }.value
            switch result {
            case .success(let addition):
                let count = addition.added.count
                notice = Notice(
                    message: count == 0
                        ? "Every piece of this furniture is already in the catalog."
                        : "Added \(count) owned piece\(count == 1 ? "" : "s") from MagicPlan; each height is MagicPlan's, "
                            + "to measure.")
                reloadPieces()
            case .failure(let error):
                notice = Notice(message: "The furniture could not be added: \(error.description)")
            }
            readImportFurniture(record)
        }
    }
#endif
