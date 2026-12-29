import AtelierCore
import Foundation

/// A layout's references to its room carried onto an updated room (decision 1046): focal points on a wall projected
/// onto the wall that corresponds, proposed per-wall finishes kept on a wall matched one to one and dropped otherwise,
/// proposed coverings kept on an opening that can still take one. A reference with nowhere to go is left dangling, so
/// the layout no longer validates and goes down the repair path, where `withoutDangling` drops it.
public struct LayoutRemap: Sendable, Equatable {
    /// The layout with every reference that could be carried carried, and the dangling ones as they were.
    public var layout: Layout
    /// What moved or was dropped, in words: "zone-1's focal point moved onto wall-5", "wall-2's proposed finish dropped
    /// (the wall split)".
    public var changes: [String]
    /// The references with nowhere to go, in words: "zone-1's focal point, window-2 (the window is gone)".
    public var dangling: [String]
    /// The layout with the dangling focal points cleared, and the zones of items that now stand in a closet.
    public var withoutDangling: Layout

    public static func remap(_ layout: Layout, plan: RoomUpdatePlan) -> LayoutRemap {
        let match = plan.correspondence
        let room = plan.room
        var remapped = layout
        var cleared = layout
        var changes: [String] = []
        var dangling: [String] = []
        for index in remapped.zones.indices {
            let zone = remapped.zones[index]
            guard let focal = zone.focalPoint else { continue }
            switch focal {
            case .item:
                break
            case .wallPoint(let wallID, let offset):
                if let projected = match.project(wallID: wallID, offset: offset, in: plan.before) {
                    if projected.wallID != wallID || abs(projected.offset - offset) > 1e-6 {
                        remapped.zones[index].focalPoint = .wallPoint(
                            wallID: projected.wallID, offset: projected.offset)
                        cleared.zones[index].focalPoint = remapped.zones[index].focalPoint
                        changes.append("\(zone.id)'s focal point moved onto \(projected.wallID)")
                    }
                } else {
                    dangling.append("\(zone.id)'s focal point on \(wallID) (the wall is gone)")
                    cleared.zones[index].focalPoint = nil
                }
            case .opening(let id):
                if room.opening(id) == nil {
                    dangling.append("\(zone.id)'s focal point, \(id) (it is gone)")
                    cleared.zones[index].focalPoint = nil
                }
            case .feature(let id):
                if room.fixedFeature(id) == nil {
                    dangling.append("\(zone.id)'s focal point, \(id) (it is gone)")
                    cleared.zones[index].focalPoint = nil
                }
            }
        }
        if let surfaces = layout.proposedSurfaces {
            var kept = surfaces
            kept.wallFinishes = surfaces.wallFinishes.filter { entry in
                guard match.isOneToOne(entry.wallID) else {
                    changes.append(
                        "\(entry.wallID)'s proposed finish dropped (\(RoomUpdatePlan.wallFate(entry.wallID, match)))")
                    return false
                }
                return true
            }
            let value = kept.isEmpty ? nil : kept.sorted(by: room.walls)
            remapped.proposedSurfaces = value
            cleared.proposedSurfaces = value
        }
        if let coverings = layout.proposedCoverings {
            let kept = coverings.filter { covering in
                let opening = room.opening(covering.openingID)
                guard opening?.canTakeCovering == true else {
                    let why = opening == nil ? "it is gone" : "it can no longer take a covering"
                    changes.append("\(covering.openingID)'s proposed covering dropped (\(why))")
                    return false
                }
                return true
            }
            let value = kept.isEmpty ? nil : kept.sorted(by: room.openings)
            remapped.proposedCoverings = value
            cleared.proposedCoverings = value
        }
        // An item in a closet belongs to no zone (decision 1314), and the update may have put a closet where one stands.
        for (index, item) in layout.items.enumerated() {
            guard let closetID = ClosetRegions.closetID(of: item, in: room) else { continue }
            if let zoneID = item.zoneID {
                dangling.append("\(item.id)'s zone, \(zoneID) (it stands in \(closetID) now)")
                cleared.items[index].zoneID = nil
            }
            for zone in cleared.zones.indices where cleared.zones[zone].focalPoint == .item(id: item.id) {
                dangling.append("\(cleared.zones[zone].id)'s focal point, \(item.id) (it stands in \(closetID) now)")
                cleared.zones[zone].focalPoint = nil
            }
        }
        return LayoutRemap(layout: remapped, changes: changes, dangling: dangling, withoutDangling: cleared)
    }
}

/// What an update does to one saved layout (decision 1046).
public struct LayoutOutcome: Sendable, Equatable, Identifiable {
    public enum Fate: Sendable, Equatable {
        /// Valid in the updated room with no hard failure, and nothing of it remapped: left as it is.
        case kept
        /// Saved as the new variant `name`, beside the old: remapped, and repaired when `repaired`. One that is not
        /// repaired and has `failures` still fails them: the old one will not open, so it is saved all the same
        /// (decision 1955).
        case saved(name: String, layout: Layout, repaired: Bool)
        /// Left as it is, invalid in the updated room, because repair could not clear it.
        case rejected(reason: String)
        /// Left as it is, and it will not open in the updated room, nor would any copy (decision 1955).
        case willNotOpen(reason: String)
        /// Already unreadable or invalid in the room before the update; left alone.
        case alreadyUnreadable(reason: String)
        /// Already failing a hard rule in the room before the update, and it still opens in the updated one: left as it
        /// is, not copied, the active variant left where it is (decision 1057).
        case alreadyInvalid
    }

    public var variant: String
    /// Soft scores in the old and the updated room, where the layout validates there.
    public var before: Double?
    public var after: Double?
    public var fate: Fate
    /// What the remap moved or dropped, and the dangling references cleared on the saved copy.
    public var changes: [String]
    /// The hard failures in the updated room, before repair if it was repaired: "Door swing: armchair-1".
    public var failures: [String]
    /// The layout as it was read, which a copy must still match when it is written (decision 1053); `nil` when it did
    /// not read.
    public var original: Layout? = nil
    /// A closet's ID to the items of `failures` that stood in it before the update and no longer do, in the layout's
    /// order: the closet was taken out or changed.
    public var stoodIn: [String: [String]] = [:]

    public var id: String { variant }
}

/// Every saved layout checked against an updated room (decision 1046): kept when nothing of it changes and it passes;
/// else remapped, cleared of dangling references, repaired by `LayoutRepairer` when it fails a hard rule, and saved as a
/// new variant beside the old, which is never written; or rejected with the reason. One that would no longer open gets a
/// copy that does, even one that fails a hard rule (decision 1955).
public enum RoomUpdateLayouts {
    /// The variants of `store`, in manifest order, checked against `plan`'s room; empty when that room does not
    /// validate.
    public static func check(store: ProjectStore, plan: RoomUpdatePlan) -> [LayoutOutcome] {
        guard plan.issues.isEmpty, let manifest = try? store.manifest() else { return [] }
        let layouts = manifest.variants.map { info in
            (info.name, Result { () throws(ProjectStoreError) -> Layout in try store.layout(variant: info.name) })
        }
        return check(layouts, taken: Set(manifest.variants.map(\.name)), plan: plan)
    }

    /// `check(store:plan:)` over layouts already read, each the layout or why it did not read; `taken` holds every
    /// variant name the project has.
    public static func check(
        _ layouts: [(name: String, layout: Result<Layout, ProjectStoreError>)], taken: Set<String>,
        plan: RoomUpdatePlan
    ) -> [LayoutOutcome] {
        guard plan.issues.isEmpty, let oldRoom = try? PreparedRoom(plan.before),
            let newRoom = try? PreparedRoom(plan.room)
        else { return [] }
        var taken = taken
        var outcomes: [LayoutOutcome] = []
        for (name, read) in layouts {
            let layout: Layout
            switch read {
            case .success(let value): layout = value
            case .failure(let error):
                outcomes.append(
                    LayoutOutcome(
                        variant: name, before: nil, after: nil, fate: .alreadyUnreadable(reason: error.description),
                        changes: [], failures: []))
                continue
            }
            let beforeReport = RuleCatalog.standard.evaluate(prepared: oldRoom, layout: layout, mode: .scores)
            let before = beforeReport.softScore
            // A lost reference keeps the file from opening, and only an open layout can be repaired or edited.
            let stillOpens = (try? layout.validated(in: plan.room)) != nil
            guard beforeReport.isValid || !stillOpens else {
                outcomes.append(
                    LayoutOutcome(
                        variant: name, before: before, after: nil, fate: .alreadyInvalid, changes: [], failures: []))
                continue
            }
            let remap = LayoutRemap.remap(layout, plan: plan)
            if remap.changes.isEmpty, remap.dangling.isEmpty, let valid = try? remap.layout.validated(in: plan.room) {
                let report = RuleCatalog.standard.evaluate(prepared: newRoom, layout: valid, mode: .full)
                if report.isValid {
                    outcomes.append(
                        LayoutOutcome(
                            variant: name, before: before, after: report.softScore, fate: .kept, changes: [],
                            failures: []))
                    continue
                }
            }
            let changes = remap.changes + remap.dangling.map { "cleared \($0)" }
            let candidate: Layout
            do {
                candidate = try remap.withoutDangling.validated(in: plan.room)
            } catch {
                let reason = error.issues.map(\.description).joined(separator: "; ")
                outcomes.append(
                    LayoutOutcome(
                        variant: name, before: before, after: nil,
                        fate: stillOpens ? .rejected(reason: reason) : .willNotOpen(reason: reason),
                        changes: changes, failures: []))
                continue
            }
            let report = RuleCatalog.standard.evaluate(prepared: newRoom, layout: candidate, mode: .full)
            let failures = Self.failures(report)
            let stoodIn = Self.stoodIn(layout, failing: report, plan: plan)
            let newName = variantName(for: name, taken: taken)
            if report.isValid {
                taken.insert(newName)
                outcomes.append(
                    LayoutOutcome(
                        variant: name, before: before, after: report.softScore,
                        fate: .saved(name: newName, layout: candidate, repaired: false), changes: changes,
                        failures: [], original: layout))
                continue
            }
            // One that failed before is the owner's work in progress, so its copy is not repaired.
            let repair = beforeReport.isValid ? LayoutRepairer.repair(candidate, in: newRoom) : nil
            if let repair, let repaired = repair.layout {
                taken.insert(newName)
                outcomes.append(
                    LayoutOutcome(
                        variant: name, before: before, after: repair.report.softScore,
                        fate: .saved(name: newName, layout: repaired, repaired: true), changes: changes,
                        failures: failures, original: layout, stoodIn: stoodIn))
            } else if !stillOpens {
                taken.insert(newName)
                outcomes.append(
                    LayoutOutcome(
                        variant: name, before: before, after: report.softScore,
                        fate: .saved(name: newName, layout: candidate, repaired: false), changes: changes,
                        failures: failures, original: layout, stoodIn: stoodIn))
            } else {
                outcomes.append(
                    LayoutOutcome(
                        variant: name, before: before, after: report.softScore,
                        fate: .rejected(reason: repair?.rejection?.message ?? "repair found no layout"),
                        changes: changes, failures: failures, stoodIn: stoodIn))
            }
        }
        return outcomes
    }

    /// The new variant's name for the old variant `name`: `<name>-updated`, numbered `-updated-2`, … past every name
    /// in `taken`, at most 80 characters (decision 1046).
    public static func variantName(for name: String, taken: Set<String>) -> String {
        Slug.unique(base: "\(name)-updated", maximumLength: 80) { taken.contains($0) }
    }

    /// The items of `layout` a hard finding of `report` names that stood in a closet of the room before the update and
    /// no longer stand in it, by the closet's ID.
    static func stoodIn(_ layout: Layout, failing report: RuleReport, plan: RoomUpdatePlan) -> [String: [String]] {
        let failing = Set(report.findings.filter { $0.status == .fail && $0.severity == .hard }.flatMap(\.itemIDs))
        var stood: [String: [String]] = [:]
        for item in layout.items where failing.contains(item.id) {
            guard let closetID = ClosetRegions.closetID(of: item, in: plan.before),
                ClosetRegions.closetID(of: item, in: plan.room) != closetID
            else { continue }
            stood[closetID, default: []].append(item.id)
        }
        return stood
    }

    /// Each failing hard finding: the rule's name for people and the items it names.
    static func failures(_ report: RuleReport) -> [String] {
        report.findings.filter { $0.status == .fail && $0.severity == .hard }.map { finding in
            let subjects = finding.itemIDs + finding.openingIDs + finding.featureIDs
            let name = RuleCatalog.displayName(of: finding.ruleID)
            return subjects.isEmpty ? name : "\(name): \(subjects.joined(separator: ", "))"
        }
    }
}
