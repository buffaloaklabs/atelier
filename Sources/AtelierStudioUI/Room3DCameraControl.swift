#if os(macOS)
    import SceneKit
    import simd

    /// The 3D view's camera moved by command, in place of a drag or a scroll (decision 1710).
    enum Room3DCameraMove: Equatable {
        case turnLeft
        case turnRight
        case zoomIn
        case zoomOut
        case reset

        /// One command's turn, in degrees, and how much closer one zoom comes. Changeable.
        static let turnDegrees: Float = 15
        static let zoomFactor: Float = 0.8

        /// `camera` after the move about `target`, or `nil` for a reset, which frames the room afresh. A turn swings the
        /// camera around the room's vertical through `target`; a zoom brings it along the line to `target`.
        func moved(_ camera: simd_float4x4, about target: SIMD3<Float>) -> simd_float4x4? {
            switch self {
            case .turnLeft: Self.turned(camera, about: target, degrees: -Self.turnDegrees)
            case .turnRight: Self.turned(camera, about: target, degrees: Self.turnDegrees)
            case .zoomIn: Self.scaled(camera, about: target, by: Self.zoomFactor)
            case .zoomOut: Self.scaled(camera, about: target, by: 1 / Self.zoomFactor)
            case .reset: nil
            }
        }

        private static func turned(
            _ camera: simd_float4x4, about target: SIMD3<Float>, degrees: Float
        ) -> simd_float4x4 {
            let turn = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: [0, 1, 0]))
            return translation(target) * turn * translation(-target) * camera
        }

        private static func scaled(
            _ camera: simd_float4x4, about target: SIMD3<Float>, by factor: Float
        ) -> simd_float4x4 {
            let position = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
            var moved = camera
            moved.columns.3 = SIMD4(target + (position - target) * factor, 1)
            return moved
        }

        private static func translation(_ by: SIMD3<Float>) -> simd_float4x4 {
            var matrix = matrix_identity_float4x4
            matrix.columns.3 = SIMD4(by, 1)
            return matrix
        }
    }

    /// The last move asked for; `number` tells two of the same apart.
    struct Room3DCameraRequest: Equatable {
        var move: Room3DCameraMove
        var number: Int
    }

    extension StudioModel {
        /// Whether View > Turn Left and the rest are on: the 3D view shows a room, under no sheet.
        var canMoveRoom3DCamera: Bool {
            showsRoom3D && room3D.scene != nil && !isPresentingSheet
        }

        func moveRoom3DCamera(_ move: Room3DCameraMove) {
            guard canMoveRoom3DCamera else { return }
            room3DCameraRequest = Room3DCameraRequest(move: move, number: (room3DCameraRequest?.number ?? 0) + 1)
        }
    }

    extension RoomSceneCanvas {
        /// Moves `view`'s camera as `move` asks, about the point its drags circle.
        static func move(_ view: SCNView, _ move: Room3DCameraMove) {
            guard let room = view.scene, let camera = view.pointOfView else { return }
            view.defaultCameraController.stopInertia()
            let target = SIMD3<Float>(view.defaultCameraController.target)
            if let moved = move.moved(camera.simdWorldTransform, about: target) {
                camera.simdWorldTransform = moved
            } else {
                frame(room, with: camera, in: view)
            }
        }
    }
#endif
