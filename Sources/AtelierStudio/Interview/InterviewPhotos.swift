import AtelierCore
import Foundation

/// One photo a question about looks shows.
public struct InterviewPhoto: Sendable, Equatable, Identifiable {
    public var request: SuggestionThumbnailRequest
    public var name: String
    /// The credits the source's terms ask for near the product.
    public var credits: [String]
    /// The styles the product was judged typical of.
    var typicalOf: Set<String>

    public var id: String { request.productID }
}

/// The indexed products an interview may show, by the style they were judged typical of and their kind (decision 2155):
/// only those the studio may show, whose photos their sources' terms and hosts let it load.
public struct InterviewPhotos: Sendable, Equatable {
    /// How many photos stand for one style.
    public static let perSide = 3
    /// The most products kept of one style and kind from one source, and in all.
    static let perSource = 6
    static let perShelf = 24
    /// A product typical of more styles than this tells none of them apart.
    static let mostStyles = 3

    var shelves: [String: [FurnitureKind: [InterviewPhoto]]] = [:]

    public init() {}

    /// Reads `products`, each source's taking turns so that one store does not fill a side.
    public init(
        products: [SuggestionProduct], judgments: [String: SuggestionJudgmentLine], profileIDs: [String],
        registry: SourceRegistry, now: Date, hosts: (String) -> SuggestionThumbnailHosts,
        scripted: Bool = false
    ) {
        struct Slot: Hashable {
            var profileID: String
            var kind: FurnitureKind
        }
        let offered = Set(profileIDs)
        var found: [Slot: [String: [InterviewPhoto]]] = [:]
        for product in products {
            guard let kind = product.kind, kind != .other, let source = product.sources.first?.source,
                let judgment = judgments[product.id]?.judgment, !judgment.notFurniture
            else { continue }
            let typical = Set(judgment.verdicts.filter { $0.value == .typical }.keys).intersection(offered)
            guard !typical.isEmpty, typical.count <= Self.mostStyles else { continue }
            let open = typical.map { Slot(profileID: $0, kind: kind) }.filter {
                (found[$0]?[source]?.count ?? 0) < Self.perSource
            }
            guard !open.isEmpty,
                let request = SuggestionThumbnailPolicy.request(
                    for: product, registry: registry, now: now, hosts: hosts, scripted: scripted)
            else { continue }
            let photo = InterviewPhoto(
                request: request, name: product.name,
                credits: SuggestionAttribution.credits(for: product, registry: registry), typicalOf: typical)
            for slot in open { found[slot, default: [:]][source, default: []].append(photo) }
        }
        for (slot, bySource) in found {
            let lanes = bySource.sorted { $0.key < $1.key }.map(\.value)
            var shelf: [InterviewPhoto] = []
            for turn in 0..<Self.perSource {
                for lane in lanes where lane.indices.contains(turn) { shelf.append(lane[turn]) }
            }
            shelves[slot.profileID, default: [:]][slot.kind] = Array(shelf.prefix(Self.perShelf))
        }
    }

    /// The kinds each style has enough photos of to stand for it, which is what the model may ask about.
    public var kinds: [String: Set<FurnitureKind>] {
        shelves.mapValues { Set($0.filter { $0.value.count >= Self.perSide }.keys) }
    }

    /// The photos of each side of `looks`: of its style and of none of the others, those `shown` already left for last.
    public func sides(of looks: InterviewLooks, shown: Set<String> = []) -> [[InterviewPhoto]] {
        looks.profileIDs.map { id in
            let others = Set(looks.profileIDs).subtracting([id])
            let own = (shelves[id]?[looks.kind] ?? []).filter { $0.typicalOf.isDisjoint(with: others) }
            let fresh = own.filter { !shown.contains($0.id) }
            return Array((fresh + own.filter { shown.contains($0.id) }).prefix(Self.perSide))
        }
    }
}
