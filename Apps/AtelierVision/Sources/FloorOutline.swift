import AtelierCore
import Foundation
import RealityKit
import UIKit

/// The room's outline on the floor, in the room's frame: a thin band along each wall, and the doors' gaps left open.
@MainActor
enum FloorOutline {
    static let bandWidth: Float = 0.03
    static let bandHeight: Float = 0.004

    static func make(_ room: Room) -> Entity {
        let root = Entity()
        let material = UnlitMaterial(color: UIColor(red: 0.25, green: 0.6, blue: 1, alpha: 0.9))
        for wall in room.walls where wall.length > 0.001 {
            let band = ModelEntity(
                mesh: .generateBox(width: Float(wall.length), height: bandHeight, depth: bandWidth),
                materials: [material])
            let middle = (wall.start + wall.end) * 0.5
            let along = wall.end - wall.start
            band.position = [Float(middle.x), bandHeight / 2, Float(middle.z)]
            // The band's length lies along local +x; turn +x onto the wall about +y, counterclockwise from above.
            band.orientation = simd_quatf(angle: Float(atan2(-along.z, along.x)), axis: [0, 1, 0])
            root.addChild(band)
        }
        return root
    }
}
