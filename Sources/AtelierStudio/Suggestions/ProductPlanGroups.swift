import AtelierCore
import Foundation

/// Items of one kind and a matching size that one product can furnish together (decision 1222).
public struct ProductPlanGroup: Sendable, Equatable {
    /// In layout order; the first names the group.
    public var itemIDs: [String]
    public var kind: FurnitureKind

    public init(itemIDs: [String], kind: FurnitureKind) {
        self.itemIDs = itemIDs
        self.kind = kind
    }
}

/// Groups a layout's items for one product each (decision 1222).
public enum ProductPlanGroups {
    /// Groups `items` in layout order: an item joins the first earlier group of its kind every member of which agrees
    /// with it in size both ways; otherwise it starts one. A locked item is always alone. Requiring every member to
    /// agree keeps a group from chaining: 0.40, 0.52 and 0.64 m side tables make two groups, not one.
    public static func groups(of items: [PlacedItem]) -> [ProductPlanGroup] {
        var groups: [(members: [PlacedItem], open: Bool)] = []
        for item in items {
            let index =
                item.locked
                ? nil
                : groups.firstIndex { group in
                    group.open && group.members[0].kind == item.kind
                        && group.members.allSatisfy { sizesAgree($0, item) }
                }
            if let index {
                groups[index].members.append(item)
            } else {
                groups.append(([item], !item.locked))
            }
        }
        return groups.map { ProductPlanGroup(itemIDs: $0.members.map(\.id), kind: $0.members[0].kind) }
    }

    /// `SuggestionMatcher.isWithinTolerance` of each item's size, read as a `ProductSize`, against the other.
    public static func sizesAgree(_ a: PlacedItem, _ b: PlacedItem) -> Bool {
        SuggestionMatcher.isWithinTolerance(productSize(of: a), item: b)
            && SuggestionMatcher.isWithinTolerance(productSize(of: b), item: a)
    }

    private static func productSize(of item: PlacedItem) -> ProductSize {
        ProductSize(width: item.size.width, depth: item.size.depth, height: item.size.height, readFrom: .fields)
    }
}
