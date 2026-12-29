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
            /// Why the pieces catalog could not be read, when it could not: the plan is then read against no pieces,
            /// and nothing is added until the catalog reads (decision 582).
            var catalogProblem: String?
        }

        /// Whether the furniture of the import shown is what the pane details.
        var showsImportFurniture: Bool {
            guard let importFurniture, importFurniture.recordID == importReview?.record.id else { return false }
            return importFurniture.isShown
        }

        /// Starts reading the furniture of `record` off the main actor (`readImportFurniture`), after any read already
        /// started; `importFurnitureRead` is the read, which a caller may wait for.
        func startReadingImportFurniture(_ record: ImportRecord) {
            let previous = importFurnitureRead
            importFurnitureRead = Task { [weak self] in
                await previous?.value
                await self?.readImportFurniture(record)
                await self?.readClosetBuiltIns(record)
            }
        }

        /// Reads the furniture of the MagicPlan record `record` against the catalog, the plan's file and the catalog
        /// read off the main actor (decision 582), or clears it for a capture, a record whose plan cannot be read, or a
        /// plan with no furniture; keeps whether it was shown. A catalog that cannot be read is shown as a problem
        /// rather than hiding the row. Nothing changes when another import is shown by the time the read ends.
        func readImportFurniture(_ record: ImportRecord) async {
            guard record.kind == .magicPlan else {
                importFurniture = nil
                return
            }
            let library = importLibrary
            let catalog = pieceCatalog
            let house = house
            let read = await Task.detached(priority: .userInitiated) {
                () -> (
                    furniture: MagicPlanFurniture?, pieces: Result<[Piece], PieceCatalogError>, names: SymbolNames
                ) in
                let furniture = library.planXML(of: record.id).flatMap { try? MagicPlanFurniture.read(planXML: $0) }
                guard furniture != nil else { return (nil, .success([]), .none) }
                return (
                    furniture, Result { () throws(PieceCatalogError) -> [Piece] in try catalog.pieces() },
                    SymbolNames(house: house)
                )
            }.value
            guard importReview?.record.id == record.id else { return }
            guard let furniture = read.furniture else {
                importFurniture = nil
                return
            }
            var catalogProblem: String?
            var pieces: [Piece] = []
            switch read.pieces {
            case .success(let read): pieces = read
            case .failure(let error): catalogProblem = Notice(unread: error).message
            }
            let plan = FurnitureImportPlan(furniture: furniture, catalog: pieces, names: read.names)
            guard !plan.isEmpty else {
                importFurniture = nil
                return
            }
            let wasShown = importFurniture?.recordID == record.id && importFurniture?.isShown == true
            importFurniture = ImportFurniture(
                recordID: record.id, plan: plan, isShown: wasShown, catalogProblem: catalogProblem)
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
            guard !refusesWhileHouseMoves() else { return }
            guard let furniture = importFurniture, !furniture.plan.additions.isEmpty, furniture.catalogProblem == nil,
                !isAnswering,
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
                        : "Added \(count) owned piece\(count == 1 ? "" : "s") from MagicPlan; measure each one's height."
                )
                reloadPieces()
            case .failure(let error):
                notice = Notice(message: "The furniture could not be added: \(error.description)")
            }
            // Through the chain, so a read started before the add, which saw the catalog without these pieces, ends
            // first and this one wins (decision 586).
            startReadingImportFurniture(record)
            await importFurnitureRead?.value
        }
    }
#endif
