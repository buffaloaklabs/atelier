import AtelierCore
import AtelierDesigner
import CoreGraphics
import Foundation
import Testing

@testable import AtelierEvals

/// The small eval of matching looks (decision 2126): its made-up cases, their drawn photos and the pass rule. No model
/// is called.
struct LookRequestCaseTests {
    private static let file = repositoryRoot.appending(path: "Evals/look-requests/cases.json")

    @Test func thereAreTwentyMadeUpCasesAndTwoThatNothingSuits() throws {
        let set = try LookRequestSet.load(from: Self.file)
        #expect(set.cases.count == 20 && Set(set.cases.map(\.words)).count == 20)
        #expect(set.cases.count { $0.best.isEmpty } == 2)
        #expect(set.products.allSatisfy { $0.name.hasPrefix("Made-Up ") })
        // Naming the first product offered is not enough to do well.
        #expect(set.cases.count { $0.products.first.map($0.best.contains) == true } == 0)
        for item in set.cases {
            let shown = set.products(for: item)
            #expect(shown.map(\.id) == item.products)
            // One with no photo is never good, so none is expected first.
            #expect(shown.allSatisfy { $0.photo != nil || !item.best.contains($0.id) }, "\(item.words)")
        }
    }

    @Test func aCaseNamingAProductItDoesNotOfferIsRefused() throws {
        var set = try LookRequestSet.load(from: Self.file)
        set.cases[0].best = ["made-up-9"]
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let broken = directory.appending(path: "cases.json")
        try ContractCoding.encoder.encode(set).write(to: broken)
        let error = #expect(throws: EvalSuiteError.self) { try LookRequestSet.load(from: broken) }
        #expect(error?.description.contains("made-up-9") == true)
    }

    @Test func thePassRuleReadsTheFirstAndThoseThatDoNotSuit() {
        func answer(_ id: String, good: Bool = true) -> LookMatchAnswer {
            LookMatchAnswer(id: id, isGood: good, misses: nil)
        }
        let item = LookRequestCase(
            words: "Made up", current: "Made up", products: ["a", "b", "c"], best: ["a"], never: ["c"])
        #expect(item.passes([answer("a")]) && item.passes([answer("a", good: false), answer("b", good: false)]))
        #expect(!item.passes([answer("b"), answer("a")]))
        #expect(!item.passes([answer("a"), answer("c", good: false)]))
        #expect(!item.passes([]))
        // The app tries a good one before a close one, wherever they were named.
        #expect(!item.passes([answer("a", good: false), answer("b")]))
        #expect(item.passes([answer("b", good: false), answer("a")]))
        var none = item
        none.best = []
        #expect(none.passes([]) && !none.passes([answer("b", good: false)]) && !none.passes([answer("b")]))
    }

    /// A photo shows its color where the piece is, on white.
    @Test(arguments: LookPicture.Shape.allCases)
    func aPictureShowsItsColorOnWhite(shape: LookPicture.Shape) throws {
        let image = try #require(LookPicture(shape: shape, color: "#1f5a35", accent: "#222222").image())
        let bytes = try #require(image.dataProvider?.data as Data?)
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let start = y * image.bytesPerRow + x * 4
            return Array(bytes[start..<start + 3])
        }
        #expect(pixel(2, 2) == [255, 255, 255])
        // Rows count from the top: the lamp's shade is above the middle.
        #expect(pixel(128, shape == .lamp ? 80 : 116) == [0x1f, 0x5a, 0x35])
        #expect(LookPicture(shape: shape, color: "green", accent: "#222222").image() == nil)
    }
}
