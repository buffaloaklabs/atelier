import Foundation
import Testing

@testable import AtelierCore

/// A fixed feature's elevation, finishes and source ID checked (decision 1362).
struct CabinetryValidationTests {
    private func issues(_ features: [FixedFeature], peak: Double? = nil) -> [ValidationIssue] {
        var room = Samples.room
        room.fixedFeatures = features
        room.ceilingPeakHeight = peak
        return room.normalized().issues
    }

    private func feature(
        _ kind: FixedFeature.Kind, id: String? = nil, _ change: (inout FixedFeature) -> Void
    ) -> FixedFeature {
        var feature = CabinetryContractTests.feature(kind)
        if let id { feature.id = id }
        change(&feature)
        return feature
    }

    @Test func aNegativeElevationIsReported() {
        #expect(
            issues([feature(.wallCabinet) { $0.elevation = -0.1 }])
                == [ValidationIssue(path: "/fixedFeatures/0/elevation", problem: "is negative")])
        for value in [Double.nan, .infinity] {
            #expect(
                issues([feature(.wallCabinet) { $0.elevation = value }])
                    == [ValidationIssue(path: "/fixedFeatures/0/elevation", problem: "is not finite")])
        }
        #expect(issues([feature(.wallCabinet) { $0.elevation = 0 }]).isEmpty)
    }

    @Test func aTopAboveTheCeilingIsReported() {
        let ceiling = Samples.room.ceilingHeight
        func hung(top: Double) -> FixedFeature { feature(.wallCabinet) { $0.elevation = top - $0.height } }
        #expect(
            issues([hung(top: ceiling + 0.02)])
                == [
                    ValidationIssue(
                        path: "/fixedFeatures/0/elevation", problem: "puts the feature's top above the ceiling")
                ])
        #expect(issues([hung(top: ceiling + 0.005)]).isEmpty)
        #expect(issues([hung(top: ceiling)]).isEmpty)
        // A feature with no elevation is not checked, however tall, so no earlier room gains an issue.
        #expect(issues([feature(.tallCabinet) { $0.height = ceiling + 1 }]).isEmpty)
    }

    @Test func aBadHeightIsNotAlsoBlamedOnTheElevation() {
        let ceiling = Samples.room.ceilingHeight
        for height in [Double.infinity, .nan, 0, -0.5] {
            let found = issues([
                feature(.wallCabinet) {
                    $0.height = height
                    $0.elevation = ceiling + 1
                }
            ])
            #expect(found.map(\.path) == ["/fixedFeatures/0/height"], "\(height)")
        }
    }

    @Test func aTopMayReachAVaultsPeak() {
        let peak = Samples.room.ceilingHeight + 0.8
        func hung(top: Double) -> FixedFeature { feature(.wallCabinet) { $0.elevation = top - $0.height } }
        #expect(issues([hung(top: peak)], peak: peak).isEmpty)
        #expect(issues([hung(top: peak + 0.02)], peak: peak).map(\.path) == ["/fixedFeatures/0/elevation"])
    }

    @Test(arguments: FixedFeature.Kind.allCases)
    func aCounterOnAWallCabinetIsReported(kind: FixedFeature.Kind) {
        let found = issues([feature(kind) { $0.counterFinish = CabinetryContractTests.stone }])
        if kind.takesCounter {
            #expect(found.isEmpty)
        } else {
            #expect(found.map(\.path) == ["/fixedFeatures/0/counterFinish"])
            #expect(found.first?.problem.hasSuffix("\(kind.rawValue) takes no counter finish") == true)
        }
        if kind == .wallCabinet {
            #expect(found.first?.problem == "a wallCabinet takes no counter finish")
        }
    }

    @Test func aFinishsOwnProblemsAreReportedAtItsPath() {
        let bad = SurfaceFinish(kind: .paint, lrv: 120, name: " ", source: .lab)
        let found = issues([
            feature(.baseCabinet) {
                $0.bodyFinish = bad
                $0.counterFinish = bad
            }
        ])
        #expect(
            found.map(\.path) == [
                "/fixedFeatures/0/bodyFinish/lrv", "/fixedFeatures/0/bodyFinish/name",
                "/fixedFeatures/0/counterFinish/lrv", "/fixedFeatures/0/counterFinish/name",
            ])
    }

    @Test func aStretchedImageOnAFeatureIsReported() {
        func finished(_ image: SurfaceImage) -> FixedFeature {
            feature(.island) {
                $0.bodyFinish = SurfaceFinish(kind: .wood, source: .image, image: image)
                $0.counterFinish = SurfaceFinish(kind: .tile, source: .image, image: image)
            }
        }
        let problem = "a feature's image must be tiled"
        #expect(
            issues([finished(Samples.wallImage)])
                == [
                    ValidationIssue(path: "/fixedFeatures/0/bodyFinish/image", problem: problem),
                    ValidationIssue(path: "/fixedFeatures/0/counterFinish/image", problem: problem),
                ])
        #expect(issues([finished(Samples.tiledImage)]).isEmpty)
    }

    @Test func anEmptyOrRepeatedUIDIsReported() {
        func tagged(_ id: String, _ uid: String?) -> FixedFeature { feature(.shelving, id: id) { $0.sourceUID = uid } }
        for empty in ["", "  ", "\n"] {
            #expect(
                issues([tagged("shelving-1", empty), tagged("shelving-2", empty)])
                    == (0...1).map { ValidationIssue(path: "/fixedFeatures/\($0)/sourceUID", problem: "is empty") })
        }
        #expect(
            issues([tagged("shelving-1", "x"), tagged("shelving-2", "y"), tagged("shelving-3", "x")])
                == [
                    ValidationIssue(
                        path: "/fixedFeatures/2/sourceUID", problem: "duplicates fixed feature 'shelving-1'")
                ])
        // White space around an ID does not make it another one.
        #expect(
            issues([tagged("shelving-1", "x"), tagged("shelving-2", " x ")])
                == [
                    ValidationIssue(
                        path: "/fixedFeatures/1/sourceUID", problem: "duplicates fixed feature 'shelving-1'")
                ])
        #expect(issues([tagged("shelving-1", nil), tagged("shelving-2", nil)]).isEmpty)
    }

    @Test(arguments: fixtureCatalog.rooms())
    func everyFixtureRoomStillValidatesWithNoNewIssue(name: String) throws {
        let data = try Data(contentsOf: fixtureCatalog.roomURL(name))
        #expect(try ContractCoding.decoder.decode(Room.self, from: data).normalized().issues.isEmpty)
    }

    /// Only a layout's proposal may hold a finish the designer suggested (decision 1263).
    @Test func aDesignersFinishIsReported() {
        let suggested = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .designer)
        let found = issues([
            feature(.baseCabinet) {
                $0.bodyFinish = suggested
                $0.counterFinish = suggested
            }
        ])
        #expect(
            found
                == ["bodyFinish", "counterFinish"].map {
                    ValidationIssue(
                        path: "/fixedFeatures/0/\($0)/source", problem: "is designer; the room records what is there")
                })
    }
}
