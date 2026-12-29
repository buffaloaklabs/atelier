import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What one Suggest… query costs over a large made-up index and a full house (decision 1978): 20,000 products, 3,000 of
/// them sofas, and 50 pieces with makers and pages. In release it prints the times and holds the ranking to a limit; in
/// debug, where times are not comparable, it checks a small index alone.
struct SuggestionRankingCostTests {
    /// The most one query's matching may take, in milliseconds, in release: 38 to 43 were measured, and over 1,000 when
    /// each product read every piece again, so a slower or busier Mac still passes and that fault does not.
    static let limitMilliseconds = 150.0

    static func products(_ count: Int, sofas: Int) -> [SuggestionProduct] {
        (0..<count).map { index in
            var product = SuggestionMatcherTests.product(
                "p-\(index)", kind: index < sofas ? .sofa : .rug, width: 2.0 + Double(index % 40) / 100,
                maker: "Made-Up Maker \(index % 200)")
            product.identifiers = [ProductIdentifier.canonicalURL(product.pageURL)].compactMap { $0 }
            return product
        }
    }

    static func pieces(_ count: Int) -> [Piece] {
        (0..<count).map { index in
            Piece(
                id: "piece-\(index)", name: "Made-Up Piece \(index)", maker: "MADE-UP  Maker \(index * 7)",
                productURL: "https://shop.example.com/p-\(index * 11)?utm_source=made-up", kind: .sofa,
                size: ItemSize(width: 2.2, depth: 0.95, height: 0.85), status: .owned)
        }
    }

    /// The matches as each product once found them: every piece's maker folded and its address read again.
    static func perProduct(_ product: SuggestionProduct, _ pieces: [Piece]) -> [String] {
        pieces.filter { piece in
            if !product.makerKey.isEmpty, let maker = piece.maker, DatasetText.makerKey(maker) == product.makerKey {
                return true
            }
            guard let url = piece.productURL else { return false }
            let identifiers = ProductIdentifier.fromWebAddress(url)
            return ProductIdentifier.sameProduct(identifiers, product.identifiers)
                || ProductIdentifier.samePage(identifiers, product.identifiers)
        }.map(\.id)
    }

    /// The median of `runs` runs of `work`, in milliseconds.
    static func median(_ runs: Int, _ work: () throws -> Void) rethrows -> Double {
        var times: [Double] = []
        for _ in 0..<runs {
            let start = ContinuousClock.now
            try work()
            times.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        return times.sorted()[runs / 2]
    }

    @Test func aQueryOverALargeIndexIsQuick() throws {
        #if DEBUG
            let (products, pieces, runs) = (Self.products(200, sofas: 100), Self.pieces(50), 1)
        #else
            let (products, pieces, runs) = (Self.products(20_000, sofas: 3_000), Self.pieces(50), 5)
        #endif
        let taste = SuggestionMatcher.TastePieces(pieces)
        let sofas = products.filter { $0.kind == .sofa }
        #expect(sofas.allSatisfy { taste.matches($0) == Self.perProduct($0, pieces) })
        #expect(sofas.contains { !taste.matches($0).isEmpty })

        let query = SuggestionQuery(item: SuggestionMatcherTests.sofa, profile: nil, tastePieces: pieces)
        let ranking = Self.median(runs) {
            _ = SuggestionMatcher.candidates(query, products: products, judgments: [:])
        }
        #if !DEBUG
            let before = Self.median(runs) { for sofa in sofas { _ = Self.perProduct(sofa, pieces) } }
            let after = Self.median(runs) { for sofa in sofas { _ = taste.matches(sofa) } }
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try store.write(products: products)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let lines = try products.map { product in
                let line = SuggestionMatcherTests.judged(product.id, .typical).1
                return String(decoding: try encoder.encode(line), as: UTF8.self)
            }
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: store.judgmentsFile)
            let decoding = try Self.median(3) { _ = try store.products() }
            let judging = try Self.median(3) { _ = try store.judgments() }
            print(
                "Suggestion costs, ms: query \(ranking), pieces read per product \(before), once \(after), "
                    + "products.json \(decoding), judgments.jsonl \(judging)")
            #expect(ranking < Self.limitMilliseconds)
        #else
            #expect(ranking > 0)
        #endif
    }
}
