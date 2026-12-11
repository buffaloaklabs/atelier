import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PiecesCommand {
    /// `atelier pieces magicplan`: a MagicPlan plan's furniture as owned pieces (decision 570).
    public struct Magicplan: ParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "magicplan",
            abstract: "Add a MagicPlan plan's furniture to a pieces catalog as owned pieces.",
            discussion: """
                Reads MagicPlan's plan.xml, or the folder holding it, and adds each piece of furniture whose type has \
                a matching kind to the catalog in --pieces (a house's pieces/ folder) as an owned piece, with the \
                furniture's width and depth and its height marked unconfirmed. Furniture a piece already records is \
                left as it is. Prints the pieces added, the types with no matching kind and those that are not \
                furniture, each with its count, and the furniture left out. With --dry-run nothing is written. Exit 0; \
                1 when the plan or the catalog cannot be read or written; 2 on a usage error.
                """
        )

        @Argument(help: "MagicPlan's plan.xml, or the folder holding it.")
        var input: String

        @Option(help: "The pieces/ folder of a house, whose catalog.json the pieces are added to.")
        var pieces: String

        @Flag(help: "Print what would be added, and write nothing.")
        var dryRun = false

        public init() {}

        public func run() throws {
            var standardError = StandardError()
            let catalog = PieceCatalog(url: URL(fileURLWithPath: pieces))
            let plan: FurnitureImportPlan
            do {
                let furniture = try MagicPlanFurniture.read(at: URL(fileURLWithPath: input))
                plan = FurnitureImportPlan(furniture: furniture, catalog: try catalog.pieces())
            } catch let error as MagicPlanImportError {
                print(error.description, to: &standardError)
                throw ExitCode.failure
            } catch let error as PieceCatalogError {
                print(error.description, to: &standardError)
                throw ExitCode.failure
            }
            var added = plan.additions
            var skipped = 0
            if !dryRun {
                do {
                    let addition = try catalog.addFurniture(plan)
                    added = addition.added
                    skipped = addition.skipped
                } catch {
                    print(error.description, to: &standardError)
                    throw ExitCode.failure
                }
            }
            for line in Self.lines(plan, added: added, skipped: skipped, dryRun: dryRun) { print(line) }
        }

        /// The summary: the pieces added (or to add), those already in the catalog, the types with no matching kind
        /// and those that are not furniture with their counts, and the furniture left out. `skipped` counts the pieces
        /// another import added between reading the catalog and writing it (decisions 575 and 579).
        static func lines(_ plan: FurnitureImportPlan, added: [Piece], skipped: Int = 0, dryRun: Bool) -> [String] {
            var lines: [String] = []
            let total = plan.furnitureCount
            lines.append("\(total) piece\(total == 1 ? "" : "s") of furniture in the plan.")
            let verb = dryRun ? "Would add" : "Added"
            lines.append("\(verb) \(added.count) owned piece\(added.count == 1 ? "" : "s"), each height unconfirmed:")
            for piece in added {
                let size = [piece.size.width, piece.size.depth].map { Length.feetAndInches($0) }.joined(
                    separator: " × ")
                let id = piece.id.isEmpty ? "" : " (\(piece.id))"
                lines.append("  \(piece.name)\(id): \(piece.kind.rawValue), \(size)")
            }
            if skipped > 0 { lines.append("Already added by another import: \(skipped).") }
            if plan.alreadyInCatalog > 0 {
                lines.append("Already in the catalog, left as they are: \(plan.alreadyInCatalog).")
            }
            if !plan.unmapped.isEmpty {
                lines.append("No matching kind, not added:")
                for type in plan.unmapped {
                    lines.append(
                        "  \(type.type) × \(type.count)\(type.isLibrarySymbol ? " (named only in MagicPlan)" : "")")
                }
            }
            if !plan.notFurniture.isEmpty {
                lines.append("Not furniture, not added:")
                for type in plan.notFurniture {
                    lines.append("  \(type.type) × \(type.count)\(type.words.map { " (\($0.lowercased()))" } ?? "")")
                }
            }
            if !plan.problems.isEmpty {
                lines.append("Left out:")
                lines += plan.problems.map { "  \($0)" }
            }
            return lines
        }
    }
}
