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
    /// The variants' names, in manifest order, when the review was made; the update refuses when they changed
    /// (decision 1053).
    public var variantNames: [String] = []
    /// The names given to the renamed layouts, by the name each is kept under (decision 1865).
    public var variantTitles: [String: String] = [:]
    /// The variants with a focal point on each feature, by its ID, and those whose layout could not be read, when the
    /// review was made; the update refuses when a layout has come to face a feature it takes out (decision 1375).
    public var facing: [String: [String]] = [:]
    public var unread: [String] = []
    /// The items standing in each closet of the room before the update, by the closet's ID and the variant, when the
    /// review was made; the update refuses when furniture has entered a closet it takes out or reshapes (decision 1462).
    var closetContents: ClosetContents = [:]
    /// The room's own values still to measure before the update (`changesNothing`).
    var unmeasuredBefore: Set<UnconfirmedValue> = []

    public var slug: String { plan.match.slug }

    /// Whether Update may be pressed: the updated room validates, no closet of the owner's is without a place, and a
    /// rereading adds something.
    public var canApply: Bool {
        plan.issues.isEmpty && plan.blockedClosets.isEmpty && (!isRereading || plan.room != plan.before)
    }

    /// Whether this reads the room's own plan again for its built-ins (`BuiltInsFinder`; decision 1376).
    public var isRereading: Bool { plan.isRereading }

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
    /// A closet has no place in the updated room and its removal was not chosen (decisions 1459 and 1461): what the
    /// review says of it (`RoomUpdateText.whyUpdateIsOff`).
    case closetHasNoPlace(String)
    case house(HouseError)
    case store(ProjectStoreError)
    case library(ImportLibraryError)

    public var description: String {
        switch self {
        case .unknownFoundRoom(let index): "The import has no room \(index + 1)."
        case .foundRoomHasProblems(let issue): "Fix the found room's problems first: \(issue.problem)"
        case .roomDoesNotValidate(let issue): "The updated room would not validate: \(issue.description)"
        case .closetHasNoPlace(let sentence): sentence
        case .house(let error): error.description
        case .store(.roomChanged): "The room changed since the review; review the update again."
        case .store(.variantsChanged): "The room's layouts changed since the review; review the update again."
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
    ///
    /// When `rereading`, `record` is the plan the room came from: only its built-ins, and the layouts they touch, can
    /// change, and no furniture is read (decision 1376).
    public static func review(
        record: ImportRecord, match: RoomUpdateMatch, house: House, choices: RoomUpdateChoices = .defaults,
        checkingLayouts: Bool = true, planXML: Data? = nil, rereading: Bool = false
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
        let layoutsRead = store.rawLayoutsByVariant()
        let facing = variantsFacingFeatures(layoutsRead)
        let contents = closetContents(layoutsRead, in: old)
        let unread = manifest.variants.map(\.name).filter { name in !layoutsRead.contains { $0.variant == name } }
        let library = ImportLibrary(house: house)
        let pending = library.pending(forRoom: match.slug)
        let data = planXML ?? library.planXML(of: record.id)
        // A rereading's objects stand under the ceiling the house room has now, whatever the plan says.
        var foundRoom = found.room
        if rereading { foundRoom.ceilingHeight = old.ceilingHeight }
        let reading =
            data.map {
                FeatureReading.read(
                    planXML: $0, floor: found.floor ?? "", room: found.name, found: foundRoom,
                    names: SymbolNames(house: house))
            } ?? .none
        let history = FeatureHistory.read(store)
        let records = library.records().records
        var closetReading =
            rereading
            ? .none
            : ClosetReading.make(
                record: record, foundIndex: match.foundIndex, old: old, slug: match.slug, house: house,
                records: records)
        // A rereading asks only of the closets the room has.
        let closets = rereading ? closetsRead(of: old, slug: match.slug, in: record) : [:]
        let closetIndices = rereading ? Array(closets.values) : (found.adjoining ?? []).map(\.foundIndex)
        if let features = ImportLibrary.closetReadings(
            closetIndices, in: record, of: found.room, planXML: data, names: SymbolNames(house: house))
        {
            closetReading.features = features
        } else {
            closetReading.isUnread = true
        }
        let plan =
            rereading
            ? RoomUpdatePlan.rereading(
                old: old, found: found, reading: reading, match: match,
                usedIDs: usedIDs(store, history: history), pending: (pending.proposals, pending.unconfirmed),
                featureHistory: history, closets: closets, closetReading: closetReading, choices: choices)
            : RoomUpdatePlan.make(
                old: old, oldUnconfirmed: pending.unconfirmed,
                previous: previousImport(of: match.slug, excluding: record.id, library: library), found: found,
                reading: reading, match: match,
                usedIDs: usedIDs(store, history: history),
                closets: closetReading, closetContents: contents, facing: facing, unread: unread,
                movedFinishes: MovedFinish.find(
                    for: [reading] + closetReading.features.sorted { $0.key < $1.key }.map(\.value), old: old,
                    slug: match.slug, house: house),
                earlierFeatures: earlierFeatures(of: match.slug, excluding: record.id, old: old, house: house),
                featureHistory: history, choices: choices)
        // Nothing chosen yet changes no layout.
        let layouts =
            checkingLayouts && !(rereading && plan.room == old) ? RoomUpdateLayouts.check(store: store, plan: plan) : []
        var review = RoomUpdateReview(
            recordID: record.id, importedAt: record.importedAt, found: found, plan: plan, layouts: layouts,
            furniture: furniture(planXML: rereading ? nil : data, found: found, house: house),
            activeVariant: manifest.activeVariant)
        review.variantNames = manifest.variants.map(\.name)
        review.variantTitles = manifest.titles
        review.facing = facing
        review.unread = unread
        review.closetContents = contents
        review.unmeasuredBefore = RoomUpdateReview.ownValues(pending.unconfirmed)
        return review
    }

    /// What MagicPlan said at the newest import that added or updated the room `slug`, other than `recordID`: its found
    /// room as imported, which an update leaves as it is (decision 1052), and the floor of the newest that has one
    /// (decision 1388).
    static func previousImport(of slug: String, excluding recordID: String, library: ImportLibrary) -> PreviousImport? {
        // Only a MagicPlan import says what MagicPlan said (decision 1080).
        let imported = imports(of: slug, excluding: recordID, library: library).map(\.found)
        guard let newest = imported.first else { return nil }
        let added = if case .added = newest.status { true } else { false }
        return PreviousImport(
            room: newest.magicPlanRoom, sharesIDs: added,
            floor: imported.lazy.compactMap { $0.magicPlanRoom.surfaces?.floor }.first)
    }

    /// The MagicPlan imports that added or updated the room `slug`, other than `recordID`, the newest first, each with the
    /// room it found.
    private static func imports(
        of slug: String, excluding recordID: String, library: ImportLibrary
    ) -> [(recordID: String, found: FoundRoom)] {
        library.records().records.filter { $0.id != recordID && $0.kind == .magicPlan }.compactMap { record in
            record.rooms.first { $0.status.slug == slug }.map { (record.id, $0) }
        }
    }

    /// The fixed objects of the plan the room `slug` last came from, other than `recordID`'s, by uid and in the frame of
    /// `old`, the house room: what says whether MagicPlan moved one since (decision 1726). `nil` when that plan is not
    /// kept or says nothing of how its room lies on `old`, and when `old` has nothing of the owner's to compare. Those of
    /// its closets are among them; a uid two of the plan's rooms have says nothing.
    private static func earlierFeatures(
        of slug: String, excluding recordID: String, old: Room, house: House
    ) -> [String: FeatureProposal]? {
        let library = ImportLibrary(house: house)
        guard old.allFixedFeatures.contains(where: { $0.origin == .annotated && $0.sourceUID != nil }),
            let newest = imports(of: slug, excluding: recordID, library: library).first,
            let data = library.planXML(of: newest.recordID)
        else { return nil }
        let room = newest.found.magicPlanRoom
        let names = SymbolNames(house: house)
        var reading = FeatureReading.read(
            planXML: data, floor: newest.found.floor ?? "", room: newest.found.name, found: room, names: names)
        var closets: [Int: FeatureReading] = [:]
        if let record = try? library.record(newest.recordID) {
            let indices =
                (newest.found.adjoining ?? []).map(\.foundIndex)
                + record.rooms.indices.filter { index in
                    (record.rooms[index].attachments ?? []).contains { $0.slug == slug }
                }
            closets = ImportLibrary.closetReadings(indices, in: record, of: room, planXML: data, names: names) ?? [:]
        }
        reading = FeatureReading.settingApart(reading, &closets)
        let frame = RoomCorrespondence.make(old: old, new: room, usedIDs: [])
        guard reading.isRead, frame.alignment != .none else { return nil }
        var features: [String: FeatureProposal] = [:]
        for var proposal in reading.proposals + closets.values.flatMap(\.proposals) {
            guard let uid = proposal.feature.sourceUID else { continue }
            proposal.feature.footprint.center = proposal.feature.footprint.center + frame.shift
            features[uid] = proposal
        }
        return features
    }

    /// Every ID of a wall, opening or feature that the room's variants name, valid or not, that the room's earlier
    /// rooms (`room-before-*.json`) hold, and that `history`, the store's when none is given, says was taken out by hand
    /// (decision 1725): none is given to a new element (decision 1054).
    static func usedIDs(_ store: ProjectStore, history: FeatureHistory? = nil) -> Set<String> {
        var ids = (history ?? FeatureHistory.read(store)).removedIDs
        for layout in store.rawLayouts() {
            for zone in layout.zones {
                switch zone.focalPoint {
                case .wallPoint(let wallID, _): ids.insert(wallID)
                case .opening(let id), .feature(let id): ids.insert(id)
                case .item, nil: break
                }
            }
            ids.formUnion(layout.proposedSurfaces?.wallFinishes.map(\.wallID) ?? [])
            ids.formUnion(layout.proposedCoverings?.map(\.openingID) ?? [])
            // An ignore is kept when what it names goes, so a new door with its ID would be ignored too. Its problems
            // hold IDs among their words.
            for ignore in layout.ignoredFindings ?? [] {
                ids.formUnion(ignore.identity.openingIDs + ignore.acceptedOpeningIDs + ignore.identity.featureIDs)
                if let closetID = ignore.identity.closetID { ids.insert(closetID) }
                ids.formUnion(ignore.problems.flatMap { $0.split(separator: " ").map(String.init) })
            }
        }
        for room in store.beforeRooms() {
            ids.formUnion(room.walls.map(\.id))
            ids.formUnion(room.openings.map(\.id))
            ids.formUnion(room.allFixedFeatures.map(\.id))
            ids.formUnion((room.closets ?? []).map(\.id))
        }
        return ids
    }

    /// The variants of `layouts` with a zone whose focal point is on a fixed feature, valid or not, by the feature's ID,
    /// in the order given (decision 1375).
    static func variantsFacingFeatures(_ layouts: [(variant: String, layout: Layout)]) -> [String: [String]] {
        var facing: [String: [String]] = [:]
        for (variant, layout) in layouts {
            let ids = layout.zones.compactMap { zone -> String? in
                if case .feature(let id) = zone.focalPoint { id } else { nil }
            }
            for id in Set(ids) { facing[id, default: []].append(variant) }
        }
        return facing
    }

    /// The items of `layouts` standing in each closet of `room`, by the closet's ID and the variant.
    static func closetContents(_ layouts: [(variant: String, layout: Layout)], in room: Room) -> ClosetContents {
        guard room.closets?.isEmpty == false else { return [:] }
        var contents: ClosetContents = [:]
        for (variant, layout) in layouts {
            for closet in ClosetRegions.split(layout, in: room).closets where !closet.items.isEmpty {
                contents[closet.closetID, default: [:]][variant] = closet.items.map(\.id).sorted()
            }
        }
        return contents
    }

    /// What stands in each closet of `room` that holds anything, by the closet's ID, over all the room's layouts.
    public static func closetItems(_ store: ProjectStore, in room: Room) -> [String: ClosetHoldings] {
        let variants = (try? store.manifest().variants) ?? []
        return closetContents(store.rawLayoutsByVariant(), in: room).mapValues { items in
            ClosetHoldings(
                count: Set(items.values.joined()).count,
                layouts: variants.filter { items[$0.name] != nil }.map { $0.title ?? $0.name })
        }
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
        return FurnitureImportPlan(furniture: furniture, catalog: pieces, names: SymbolNames(house: house))
    }

    /// Applies `review`: the room and the new variants in one store operation (`ProjectStore.updateRoom`), then the
    /// import record's found room marked `updated` with the room's remaining values to measure and MagicPlan's
    /// proposals, and its closets' found rooms attached to the room, then the furniture added to the catalog. A failure
    /// after the room's write is a warning: the room stays updated (decision 1050). A rereading leaves the import record
    /// as it was.
    public static func apply(
        _ review: RoomUpdateReview, house: House, at date: Date = Date()
    ) throws(RoomUpdateError) -> RoomUpdateOutcome {
        if let first = review.plan.issues.first { throw .roomDoesNotValidate(first) }
        if let first = RoomUpdateText.whyUpdateIsOff(review.plan).first { throw .closetHasNoPlace(first) }
        let store: ProjectStore
        do throws(HouseError) {
            store = try house.store(forRoom: review.slug)
        } catch {
            throw .house(error)
        }
        let active = review.newActiveVariant
        let gone = review.plan.before.allFixedFeatures.map(\.id).filter { review.plan.room.placedFeature($0) == nil }
        var write = RoomUpdateWrite(
            room: review.plan.room, expected: review.plan.before, variants: review.newVariants, activeVariant: active,
            record: RoomUpdateRecord(
                importID: review.recordID, foundRoom: review.found.name, floor: review.found.floor,
                sourceUID: review.plan.room.sourceUID, beforeFile: "", addedVariants: []),
            historyVariant: review.activeVariant, timestamp: date,
            expectedVariants: review.variantNames.isEmpty ? nil : review.variantNames,
            expectedActiveVariant: review.activeVariant,
            copiedFrom: Dictionary(
                review.layouts.compactMap { outcome in outcome.original.map { (outcome.variant, $0) } },
                uniquingKeysWith: { first, _ in first }))
        write.goneFeatures = Dictionary(
            gone.map { ($0, review.facing[$0] ?? []) }, uniquingKeysWith: { first, _ in first })
        // The closets taken out or given another outline, with the furniture the review saw in each.
        for closet in review.plan.before.closets ?? []
        where review.plan.room.closet(closet.id)?.outline != closet.outline {
            write.closetItems[closet.id] = review.closetContents[closet.id] ?? [:]
        }
        write.unreadVariants = review.unread
        let result: RoomUpdateResult
        do throws(ProjectStoreError) {
            result = try store.updateRoom(write)
        } catch {
            throw .store(error)
        }
        var warnings: [String] = []
        let library = ImportLibrary(house: house)
        var isMarked = false
        if !review.isRereading {
            do throws(ImportLibraryError) {
                var record = try library.record(review.recordID)
                if record.rooms.indices.contains(review.plan.match.foundIndex) {
                    var found = record.rooms[review.plan.match.foundIndex]
                    // The found room stays as MagicPlan gave it, so the next update can tell what MagicPlan changed
                    // (decision 1052); the values to measure and the proposals are by the house room's IDs.
                    found.status = .updated(slug: review.slug)
                    found.houseUnconfirmed = review.plan.unconfirmed
                    found.houseProposals = review.plan.magicPlanProposals
                    record.rooms[review.plan.match.foundIndex] = found
                    attach(review.plan.attachments, toRoom: review.slug, in: &record, library: library)
                    try library.save(record)
                    isMarked = true
                }
            } catch {
                warnings.append("The import record could not be marked: \(error.description)")
            }
        }
        // Only now that this record asks for the closets' ceilings may the others stop asking (decision 1463).
        for attachment in review.plan.attachments where isMarked {
            do throws(ImportLibraryError) {
                try library.confirmClosetCeiling(
                    attachment.closetID, forRoom: review.slug, except: review.recordID)
            } catch {
                warnings.append(
                    "\(attachment.closetID)'s ceiling may be asked for twice, since an earlier import record could not "
                        + "be marked: \(error.description)")
            }
        }
        // A closet the room no longer has is attached to nothing (decision 1324), whether or not the record above was
        // written. One an earlier update dropped and could not detach goes with it (decision 1463).
        let detached =
            review.isRereading
            ? []
            : library.records().records.closetsAttached(toRoom: review.slug)
                .subtracting((review.plan.room.closets ?? []).map(\.id))
        if !detached.isEmpty {
            do throws(ImportLibraryError) {
                try library.detach(detached, fromRoom: review.slug)
            } catch {
                warnings.append(
                    "\(RoomUpdateText.list(detached.sorted())) could not be taken off the import records: "
                        + error.description)
            }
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

    /// The found room of `record` that each closet of `room`, the house room `slug`, is, by the closet's ID: the one with
    /// its uid, which no other of either has, else the one the record attached as it.
    private static func closetsRead(of room: Room, slug: String, in record: ImportRecord) -> [String: Int] {
        let closets = room.closets ?? []
        var found: [String: Int] = [:]
        for closet in closets {
            if let uid = closet.sourceUID {
                let same = record.rooms.indices.filter { record.rooms[$0].room.sourceUID == uid }
                if same.count == 1, closets.filter({ $0.sourceUID == uid }).count == 1 { found[closet.id] = same[0] }
                if !same.isEmpty { continue }
            }
            found[closet.id] = record.rooms.firstIndex { room in
                (room.attachments ?? []).contains { $0.slug == slug && $0.closetID == closet.id }
            }
        }
        return found
    }

    /// Records in `record`, a newer plan's, the found rooms that are closets of the updated room `slug`, each with a note
    /// when its fixed objects could not be read (decisions 1380 and 1463).
    private static func attach(
        _ attachments: [PlannedAttachment], toRoom slug: String, in record: inout ImportRecord, library: ImportLibrary
    ) {
        let unread = library.unreadBuiltIns(in: record, at: attachments.map(\.foundIndex))
        for attachment in attachments where record.rooms.indices.contains(attachment.foundIndex) {
            let index = attachment.foundIndex
            record.rooms[index].attach(
                ClosetAttachment(
                    slug: slug, closetID: attachment.closetID, ceilingUnconfirmed: attachment.ceilingUnconfirmed))
            record.rooms[index].note(unreadBuiltIns: unread[index])
        }
    }
}
