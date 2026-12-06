import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `DesignVariantName`: a designer result named for its style and the run's start, a critic's choice for the layout it
/// chose (decision 372).
struct DesignVariantNameTests {
    private let date = ISO8601DateFormatter().date(from: "2026-12-05T22:32:00Z")!
    private let pacific = TimeZone(identifier: "America/Los_Angeles")!

    @Test func aNameIsTheStyleAndTheTime() {
        #expect(
            DesignVariantName.make(profileID: "japandi", at: date, timeZone: pacific, taken: [])
                == "japandi-20261205-1432")
        #expect(DesignVariantName.make(profileID: nil, at: date, timeZone: pacific, taken: []) == "none-20261205-1432")
        #expect(
            DesignVariantName.make(profileID: "japandi", at: date, timeZone: TimeZone(identifier: "UTC")!, taken: [])
                == "japandi-20261205-2232")
    }

    @Test func aTakenNameGetsTheNextSuffix() {
        let taken: Set = ["none-20261205-1432", "none-20261205-1432-2"]
        #expect(
            DesignVariantName.make(profileID: nil, at: date, timeZone: pacific, taken: taken) == "none-20261205-1432-3")
    }

    @Test func aCritiqueNameFitsEightyCharacters() {
        let chosen = String(repeating: "a", count: 78)
        let name = DesignVariantName.critique(chosen: chosen, at: date, timeZone: pacific, taken: [])
        #expect(name.count == 80)
        #expect(name.hasSuffix("-critic-20261205-1432"))
        let next = DesignVariantName.critique(chosen: chosen, at: date, timeZone: pacific, taken: [name])
        #expect(next.count == 80)
        #expect(next.hasSuffix("-critic-20261205-1432-2"))
        #expect(
            DesignVariantName.critique(chosen: "style-japandi", at: date, timeZone: pacific, taken: [])
                == "style-japandi-critic-20261205-1432")
    }

    @Test func everyNameIsAValidStem() {
        let ids: [String?] = [
            nil, "japandi", "mid-century-modern", "classical-symmetry", "Odd ID!", String(repeating: "x", count: 90),
        ]
        for id in ids {
            for taken in [Set<String>(), Set((1...12).map { "x-\($0)" })] {
                let name = DesignVariantName.make(profileID: id, at: date, timeZone: pacific, taken: taken)
                #expect(name.count <= 80)
                #expect(name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") })
                #expect(!name.hasPrefix("-") && !name.contains("--"))
            }
        }
    }
}
