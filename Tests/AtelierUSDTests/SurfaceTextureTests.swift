import Testing

@testable import AtelierUSD

/// Where a point of a surface samples its image, turned in quarter turns (decision 824).
struct SurfaceTextureTests {
    static let corners: [(Double, Double)] = [(0, 0), (1, 0), (1, 1), (0, 1), (0.25, 0.75)]

    @Test func noTurnIsTheIdentity() {
        for (u, v) in Self.corners {
            let st = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 0)
            #expect(st.s == u && st.t == v)
        }
    }

    @Test func oneTurnPutsTheLeftEdgeAlongTheTop() {
        let topLeft = SurfaceTexture.coordinate(u: 0, v: 1, quarterTurns: 1)
        #expect(topLeft.s == 0 && topLeft.t == 0)
        let topRight = SurfaceTexture.coordinate(u: 1, v: 1, quarterTurns: 1)
        #expect(topRight.s == 0 && topRight.t == 1)
        let point = SurfaceTexture.coordinate(u: 0.25, v: 0.75, quarterTurns: 1)
        #expect(point.s == 0.25 && point.t == 0.25)
    }

    @Test func fourTurnsAreNone() {
        for (u, v) in Self.corners {
            let four = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 4)
            let none = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 0)
            #expect(four.s == none.s && four.t == none.t)
            let two = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 2)
            #expect(two.s == 1 - u && two.t == 1 - v)
        }
    }
}
