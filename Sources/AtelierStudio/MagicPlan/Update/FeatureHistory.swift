import AtelierCore
import Foundation

/// What a room's history says of the fixed objects changed by hand, for an update from a plan (decision 1728): read
/// in one walk, the newest line first, that passes over a line it cannot read and goes on.
struct FeatureHistory: Equatable, Sendable {
    /// The MagicPlan uids of the objects taken out by hand. One the room has again was brought back since.
    var removedUIDs: Set<String> = []
    /// The IDs of the objects taken out by hand, which no new one takes.
    var removedIDs: Set<String> = []
    /// The objects whose newest change by hand left them a `builtIn`: they are not cabinets waiting for their kind.
    var builtInByHand: Set<String> = []
    /// Whether a line was passed over, so an object may have been taken out without this saying so.
    var hasUnreadLines = false

    static let none = FeatureHistory()

    /// The history of the room `store` holds. A room with no history has nothing to say, and one whose history cannot
    /// be read at all may have had anything taken out.
    static func read(_ store: ProjectStore) -> FeatureHistory {
        var result = FeatureHistory()
        var isSettled = Set<String>()
        do throws(ProjectStoreError) {
            try store.visitHistoryFromNewest { _, line in
                guard case .entry(let entry) = line else {
                    result.hasUnreadLines = true
                    return true
                }
                switch entry.roomAnswer {
                case .removeFixedFeatures(let ids, let uids):
                    result.removedIDs.formUnion(ids)
                    result.removedUIDs.formUnion(uids.values)
                case .setFixedFeatures(let features, _):
                    for feature in features where isSettled.insert(feature.id).inserted {
                        if feature.kind == .builtIn { result.builtInByHand.insert(feature.id) }
                    }
                default: break
                }
                return true
            }
        } catch .missingFile {
            return .none
        } catch {
            result.hasUnreadLines = true
        }
        return result
    }
}
