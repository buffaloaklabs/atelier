import AtelierCore
import Foundation

/// A room update ready to show and apply: the match, the plan, what happens to each layout and the furniture for the
/// catalog (decisions 1041 to 1050). Built by `RoomUpdater.review`, read only until `RoomUpdater.apply`.
public struct RoomUpdateReview: Sendable {
    /// The import record of the newer plan.
    public var recordID: String
    public var importedAt: Date
    public var found: FoundRoom
    public var plan: RoomUpdatePlan
    /// One per variant, in manifest order; empty when the updated room does not validate or the layouts were not
    /// checked yet.
    public var layouts: [LayoutOutcome]
    /// The found room's own furniture, against the house's catalog.
    public var furniture: FurnitureImportPlan
    /// The variant active when the review was made.
    public var activeVariant: String

    public var slug: String { plan.match.slug }

    /// Whether Update may be pressed: the updated room validates.
    public var canApply: Bool { plan.issues.isEmpty }

    /// The new variants the update would save, in manifest order of the variants they copy.
    public var newVariants: [RoomUpdateWrite.NewVariant] {
        layouts.compactMap { outcome in
            if case .saved(let name, let layout, _) = outcome.fate { .init(name: name, layout: layout) } else { nil }
        }
    }

    /// The variant to make active: the active one's new copy, when it has one.
    public var newActiveVariant: String? {
        guard let outcome = layouts.first(where: { $0.variant == activeVariant }),
            case .saved(let name, _, _) = outcome.fate
        else { return nil }
        return name
    }
}

/// What an applied update did.
public struct RoomUpdateOutcome: Sendable, Equatable {
    public var slug: String
    public var beforeFile: String
    public var addedVariants: [String]
    /// The variant made active, when the active one was copied.
    public var activeVariant: String?
    public var piecesAdded: Int
    /// What followed the room's write and failed, which did not undo it: the import record not marked, the pieces not
    /// added (decision 1050).
    public var warnings: [String]
}

public enum RoomUpdateError: Error, Sendable, Equatable, CustomStringConvertible {
    case unknownFoundRoom(Int)
    /// The found room does not validate yet; the first of its problems.
    case foundRoomHasProblems(ValidationIssue)
    /// The updated room would not validate; the first of its problems.
    case roomDoesNotValidate(ValidationIssue)
    case house(HouseError)
    case store(ProjectStoreError)
    case library(ImportLibraryError)

    public var description: String {
        switch self {
        case .unknownFoundRoom(let index): "The import has no room \(index + 1)."
        case .foundRoomHasProblems(let issue): "Fix the found room's problems first: \(issue.problem)"
        case .roomDoesNotValidate(let issue): "The updated room would not validate: \(issue.description)"
        case .house(let error): error.description
        case .store(.roomChanged): "The room changed since the review; review the update again."
        case .store(let error): error.description
        case .library(let error): error.description
        }
    }
}

/// Reviews and applies a room's update from a newer MagicPlan plan.
public enum RoomUpdater {
    /// The review of updating the house room `match.slug` from the found room `match.foundIndex` of `record`, with the
    /// owner's `choices`; the layouts are checked when `checkingLayouts`, which reads and repairs every variant and is
    /// best done off the main actor. The plan's furniture and fixed objects are read from the record's kept
    /// `plan.xml`, or from `planXML` when given, for a record not yet stored (a dry run).
    public static func review(
        record: ImportRecord, match: RoomUpdateMatch, house: House, choices: RoomUpdateChoices = .defaults,
        checkingLayouts: Bool = true, planXML: Data? = nil
    ) throws(RoomUpdateError) -> RoomUpdateReview {
        guard record.rooms.indices.contains(match.foundIndex) else { throw .unknownFoundRoom(match.foundIndex) }
        let found = record.rooms[match.foundIndex]
        if let first = found.issues.first { throw .foundRoomHasProblems(first) }
        let store: ProjectStore
        let old: Room
        let manifest: ProjectManifest
        do throws(HouseError) {
            store = try house.store(forRoom: match.slug)
        } catch {
            throw .house(error)
        }
        do throws(ProjectStoreError) {
            old = try store.room()
            manifest = try store.manifest()
        } catch {
            throw .store(error)
        }
        let library = ImportLibrary(house: house)
        let pending = library.pending(forRoom: match.slug)
        let data = planXML ?? library.planXML(of: record.id)
        let reading =
            data.map { FeatureReading.read(planXML: $0, floor: found.floor ?? "", room: found.name, found: found.room) }
            ?? .none
        let plan = RoomUpdatePlan.make(
            old: old, oldUnconfirmed: pending.unconfirmed, found: found, reading: reading, match: match,
            choices: choices)
        let layouts = checkingLayouts ? RoomUpdateLayouts.check(store: store, plan: plan) : []
        return RoomUpdateReview(
            recordID: record.id, importedAt: record.importedAt, found: found, plan: plan, layouts: layouts,
            furniture: furniture(planXML: data, found: found, house: house), activeVariant: manifest.activeVariant)
    }

    /// The found room's own furniture, as `atelier pieces magicplan` reads a plan's (decisions 570 to 578), against the
    /// house's catalog.
    static func furniture(planXML data: Data?, found: FoundRoom, house: House) -> FurnitureImportPlan {
        var furniture =
            data.flatMap { try? MagicPlanFurniture.read(planXML: $0) }
            ?? MagicPlanFurniture(items: [], problems: [], reasons: [])
        furniture.items = furniture.items.filter { $0.floor == found.floor && $0.room == found.name }
        furniture.problems = []
        furniture.reasons = []
        let pieces = (try? PieceCatalog(house: house).pieces()) ?? []
        return FurnitureImportPlan(furniture: furniture, catalog: pieces)
    }

    /// Applies `review`: the room and the new variants in one store operation (`ProjectStore.updateRoom`), then the
    /// import record's found room marked `updated` with the room's remaining values to measure and MagicPlan's
    /// proposals, then the furniture added to the catalog. A failure after the room's write is a warning: the room
    /// stays updated (decision 1050).
    public static func apply(
        _ review: RoomUpdateReview, house: House, at date: Date = Date()
    ) throws(RoomUpdateError) -> RoomUpdateOutcome {
        if let first = review.plan.issues.first { throw .roomDoesNotValidate(first) }
        let store: ProjectStore
        do throws(HouseError) {
            store = try house.store(forRoom: review.slug)
        } catch {
            throw .house(error)
        }
        let active = review.newActiveVariant
        let write = RoomUpdateWrite(
            room: review.plan.room, expected: review.plan.before, variants: review.newVariants, activeVariant: active,
            record: RoomUpdateRecord(
                importID: review.recordID, foundRoom: review.found.name, floor: review.found.floor,
                sourceUID: review.plan.room.sourceUID, beforeFile: "", addedVariants: []),
            historyVariant: review.activeVariant, timestamp: date)
        let result: RoomUpdateResult
        do throws(ProjectStoreError) {
            result = try store.updateRoom(write)
        } catch {
            throw .store(error)
        }
        var warnings: [String] = []
        let library = ImportLibrary(house: house)
        do throws(ImportLibraryError) {
            var record = try library.record(review.recordID)
            if record.rooms.indices.contains(review.plan.match.foundIndex) {
                var found = record.rooms[review.plan.match.foundIndex]
                found.status = .updated(slug: review.slug)
                found.room = (try? store.room()) ?? review.plan.room
                found.issues = []
                found.unconfirmed = review.plan.unconfirmed
                found.proposals = review.plan.magicPlanProposals
                record.rooms[review.plan.match.foundIndex] = found
                try library.save(record)
            }
        } catch {
            warnings.append("The import record could not be marked: \(error.description)")
        }
        var piecesAdded = 0
        if !review.furniture.additions.isEmpty {
            do throws(PieceCatalogError) {
                piecesAdded = try PieceCatalog(house: house).addFurniture(review.furniture).added.count
            } catch {
                warnings.append("The pieces could not be added to the catalog: \(error.description)")
            }
        }
        return RoomUpdateOutcome(
            slug: review.slug, beforeFile: result.beforeFile, addedVariants: result.variants.map(\.name),
            activeVariant: active, piecesAdded: piecesAdded, warnings: warnings)
    }
}
