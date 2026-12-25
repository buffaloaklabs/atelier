#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing
    import simd

    @testable import AtelierStudioUI

    @MainActor
    struct Room3DCameraMoveTests {
        @Test func theCameraTurnsAndZoomsAboutItsTarget() throws {
            let target = SIMD3<Float>(1, 0, 2)
            var camera = matrix_identity_float4x4
            camera.columns.3 = [1, 3, 6, 1]
            func position(_ matrix: simd_float4x4) -> SIMD3<Float> {
                SIMD3(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
            }
            let left = try #require(Room3DCameraMove.turnLeft.moved(camera, about: target))
            #expect(abs(simd_distance(position(left), target) - 5) < 1e-4)
            #expect(position(left).x < 1 && abs(position(left).y - 3) < 1e-5)
            let back = try #require(Room3DCameraMove.turnRight.moved(left, about: target))
            #expect(simd_distance(position(back), position(camera)) < 1e-4)
            let closer = try #require(Room3DCameraMove.zoomIn.moved(camera, about: target))
            #expect(abs(simd_distance(position(closer), target) - 4) < 1e-4)
            #expect(Room3DCameraMove.reset.moved(camera, about: target) == nil)
        }
    }
#endif
