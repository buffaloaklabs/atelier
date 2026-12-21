import Foundation

/// Made-up swatches drawn in pure Swift (decisions 1187 and 1188): a repeating motif on a lattice and a plank floor,
/// for the repeat and plank finders' tests and the `--surface-page` screenshots. Nothing here comes from a real
/// product.
public enum MadeUpSwatches {
    /// `across × down` cells of `cell` pixels, each holding the same motif: an ellipse and a smaller rectangle off its
    /// center, on a pale ground, so the motif has no symmetry the finder could mistake for a repeat.
    ///
    /// `shear` places the cells: 1 is a straight grid; 2 is a half drop, each column dropped by half a cell's height
    /// from the one to its left; 3 or 4 is an offset, each row of cells shifted right by `1/shear` of a cell's width
    /// from the row above. `gradient` dims the light from the top-left corner to the bottom-right, by that fraction at
    /// the far corner, as a swatch photographed under a lamp is; `noise` adds a seeded uniform jitter of up to that much
    /// (in 0…1 units) to every pixel's three channels alike.
    public static func lattice(
        cell: (width: Int, height: Int), shear: Int, across: Int, down: Int, gradient: Double = 0, noise: Double = 0,
        seed: UInt64 = 1
    ) -> SwatchImage {
        let cellWidth = max(cell.width, 1)
        let cellHeight = max(cell.height, 1)
        let width = max(cellWidth * across, 0)
        let height = max(cellHeight * down, 0)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        var random = SplitMix(state: seed)
        let ground = (0.86, 0.80, 0.70)
        let ellipseColor = (0.22, 0.33, 0.55)
        let blockColor = (0.72, 0.30, 0.24)
        let centerX = 0.34 * Double(cellWidth)
        let centerY = 0.38 * Double(cellHeight)
        let radiusX = 0.22 * Double(cellWidth)
        let radiusY = 0.24 * Double(cellHeight)
        let blockLeft = 0.64 * Double(cellWidth)
        let blockRight = 0.86 * Double(cellWidth)
        let blockTop = 0.70 * Double(cellHeight)
        let blockBottom = 0.88 * Double(cellHeight)
        rgba.withUnsafeMutableBufferPointer { bytes in
            for y in 0..<height {
                for x in 0..<width {
                    var localX = x
                    var localY = y
                    if shear == 2 {
                        let column = x / cellWidth
                        localY = y - column * (cellHeight / 2)
                    } else if shear >= 3 {
                        let row = y / cellHeight
                        localX = x - row * cellWidth / shear
                    }
                    localX = ((localX % cellWidth) + cellWidth) % cellWidth
                    localY = ((localY % cellHeight) + cellHeight) % cellHeight
                    let u = Double(localX) + 0.5
                    let v = Double(localY) + 0.5
                    let ex = (u - centerX) / radiusX
                    let ey = (v - centerY) / radiusY
                    var color = ground
                    if ex * ex + ey * ey <= 1 {
                        color = ellipseColor
                    } else if u >= blockLeft && u < blockRight && v >= blockTop && v < blockBottom {
                        color = blockColor
                    }
                    var light = 1.0
                    if gradient != 0 {
                        light = 1 - gradient * (Double(x) / Double(width) + Double(y) / Double(height)) / 2
                    }
                    var jitter = 0.0
                    if noise != 0 {
                        jitter = (random.nextUnit() * 2 - 1) * noise
                    }
                    let offset = (y * width + x) * 4
                    bytes[offset] = byte(color.0 * light + jitter)
                    bytes[offset + 1] = byte(color.1 * light + jitter)
                    bytes[offset + 2] = byte(color.2 * light + jitter)
                }
            }
        }
        return SwatchImage(width: width, height: height, rgba: rgba)
    }

    /// A made-up plank floor (decision 1188): planks of `widths` pixels stacked down the image with the grain along x,
    /// `length` pixels long, the image `length × widths.sum()`. Each plank has its own tone, a darkened row along each
    /// long edge (`seamStrength`, so two planks meet in a two-pixel seam and the image's top and bottom rows are a
    /// plank's edge), and three to five soft dark grain streaks at seeded places across it, each up to `streakStrength`
    /// deep and fading along the grain. `buttJoints` adds one end joint per plank at a seeded place along it, a dark
    /// line across the plank of `seamStrength` with the tone changing past it, as a new board starts.
    ///
    /// `angleDegrees` turns the floor counterclockwise as seen about the image's center, the image keeping its size:
    /// the planks repeat across it in the order given, so a floor turned near a quarter shows more of them. A turned
    /// floor is drawn with four samples a pixel. `seed` draws the tones, streaks, joints and a fine noise.
    public static func planks(
        widths: [Int], length: Int, buttJoints: Bool, seamStrength: Double, streakStrength: Double,
        angleDegrees: Double = 0, seed: UInt64 = 1
    ) -> SwatchImage {
        let plankWidths = widths.map { max($0, 1) }
        let width = max(length, 0)
        let height = plankWidths.reduce(0, +)
        guard width > 0, height > 0 else { return SwatchImage(width: width, height: height, rgba: []) }
        var random = SplitMix(state: seed)
        struct Streak {
            var center: Double
            var halfWidth: Double
            var depth: Double
            var wavelength: Double
            var phase: Double
        }
        struct Board {
            var top: Double
            var width: Double
            var tone: Double
            var jointTone: Double
            var joint: Double?
            var streaks: [Streak]
        }
        var boards = [Board]()
        var top = 0.0
        for plankWidth in plankWidths {
            let side = Double(plankWidth)
            let tone = (random.nextUnit() * 2 - 1) * 0.06
            let jointTone = (random.nextUnit() * 2 - 1) * 0.06
            let joint: Double? = buttJoints ? random.nextUnit() * Double(width) : nil
            let streakCount = 3 + Int(random.nextUnit() * 3)
            var streaks = [Streak]()
            for _ in 0..<streakCount {
                streaks.append(
                    Streak(
                        center: 2 + random.nextUnit() * max(side - 4, 0), halfWidth: 0.8 + random.nextUnit() * 1.2,
                        depth: streakStrength * (0.5 + 0.5 * random.nextUnit()),
                        wavelength: Double(width) * (0.4 + random.nextUnit()), phase: random.nextUnit() * 2 * .pi))
            }
            boards.append(
                Board(top: top, width: side, tone: tone, jointTone: jointTone, joint: joint, streaks: streaks))
            top += side
        }
        let total = Double(height)
        let wood = (0.62, 0.45, 0.30)
        let radians = angleDegrees * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        let halfWidth = Double(width) / 2
        let halfHeight = Double(height) / 2
        let samples: [(Double, Double)] =
            angleDegrees == 0 ? [(0.5, 0.5)] : [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]

        /// The floor's brightness at a point of the plank frame: u along the grain, v across it.
        func shade(_ u: Double, _ v: Double) -> Double {
            let across = (v.truncatingRemainder(dividingBy: total) + total).truncatingRemainder(dividingBy: total)
            var index = 0
            while index < boards.count - 1 && across >= boards[index].top + boards[index].width {
                index += 1
            }
            let board = boards[index]
            let t = across - board.top
            var light = 1.0
            if let joint = board.joint {
                light += abs(u - joint) < 1 ? -seamStrength : (u > joint ? board.jointTone : board.tone)
            } else {
                light += board.tone
            }
            for streak in board.streaks {
                let reach = 1 - abs(t - streak.center) / streak.halfWidth
                guard reach > 0 else { continue }
                let fade = 0.75 + 0.25 * sin(2 * .pi * u / streak.wavelength + streak.phase)
                light *= 1 - streak.depth * reach * fade
            }
            if t < 1 || t >= board.width - 1 {
                light *= 1 - seamStrength
            }
            return light
        }

        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var light = 0.0
                for sample in samples {
                    let dx = Double(x) + sample.0 - halfWidth
                    let dy = Double(y) + sample.1 - halfHeight
                    let u = dx * cosine - dy * sine + halfWidth
                    let v = dx * sine + dy * cosine + halfHeight
                    light += shade(u, v)
                }
                light /= Double(samples.count)
                light += (random.nextUnit() * 2 - 1) * 0.015
                let offset = (y * width + x) * 4
                rgba[offset] = byte(wood.0 * light)
                rgba[offset + 1] = byte(wood.1 * light)
                rgba[offset + 2] = byte(wood.2 * light)
            }
        }
        return SwatchImage(width: width, height: height, rgba: rgba)
    }

    private static func byte(_ value: Double) -> UInt8 {
        UInt8((min(max(value, 0), 1) * 255).rounded())
    }

    /// SplitMix64, so a seed draws the same noise on every machine.
    private struct SplitMix {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// A value in [0, 1).
        mutating func nextUnit() -> Double {
            Double(next() >> 11) / Double(UInt64(1) << 53)
        }
    }
}
