#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing
    import simd

    @testable import AtelierUSD

    /// The split into legs, frame and upholstery (decision 540) and its cleanups by connectivity (decision 546), over
    /// made-up stools and a pouf whose every triangle's part is known.
    struct FinishSplitTests {
        private typealias Model = SyntheticFinishModel

        private static func split(_ kind: Model.Kind) -> (Model.Built, FinishSplit.Result) {
            let built = Model.build(kind)
            return (built, FinishSplit.split(built.mesh, texture: built.texture))
        }

        @Test func aLeggedStoolsLegsAreFound() throws {
            let (stool, result) = Self.split(.leggedStool(.init()))
            #expect(result.legClusters == 4)
            #expect(abs(try #require(result.legTop) - stool.legHeight) < stool.height / 30)
            #expect(stool.triangles(.leg).allSatisfy { result.parts[$0] == .legs })
            #expect(stool.triangles(.seat).allSatisfy { result.parts[$0] == .upholstery })
        }

        @Test func aFrameTheColorOfTheLegsIsFinishedWithThem() {
            let (stool, result) = Self.split(.leggedStool(.init(apron: .legColor)))
            #expect(!stool.triangles(.apron).isEmpty)
            #expect(stool.triangles(.apron).allSatisfy { result.parts[$0] == .legs })
            #expect(stool.triangles(.seat).allSatisfy { result.parts[$0] == .upholstery })
        }

        @Test func aModelWithoutLegsHasNoLegPart() {
            let (pouf, result) = Self.split(.pouf)
            #expect(result.legTop == nil && !result.parts.contains(.legs))
            #expect(result.notes.contains("No legs were found, so the legs' finish is not applied."))
            #expect(pouf.triangles(.trim).allSatisfy { result.parts[$0] == nil })
        }

        @Test func shadingDoesNotSplitTheFabric() {
            // The pouf's sides run from L 40 to 80; all of it is one fabric.
            let (pouf, result) = Self.split(.pouf)
            #expect(pouf.triangles(.body).allSatisfy { result.parts[$0] == .upholstery })
        }

        @Test func specklesOnTheWoodJoinTheWood() {
            let (stool, result) = Self.split(.leggedStool(.init(speckledLegs: true)))
            #expect(stool.triangles(.leg).allSatisfy { result.parts[$0] == .legs })
        }

        @Test func aLitRailIsWood() {
            let (stool, result) = Self.split(.leggedStool(.init(apron: .lit)))
            #expect(stool.triangles(.apron).allSatisfy { result.parts[$0] == .legs })
        }

        @Test func aDetachedUpholsteryPatchOnTheFrameIsWood() {
            let (stool, result) = Self.split(.leggedStool(.init(back: .bandOnPost)))
            let band = stool.triangles(.band)
            #expect(!band.isEmpty)
            #expect(band.allSatisfy { result.parts[$0] == .legs })
            #expect(stool.triangles(.post).allSatisfy { result.parts[$0] == .legs })
        }

        @Test func aSecondCushionStaysUpholstery() {
            let (stool, result) = Self.split(.leggedStool(.init(back: .cushion)))
            #expect(stool.triangles(.cushion).allSatisfy { result.parts[$0] == .upholstery })
        }
    }
#endif
