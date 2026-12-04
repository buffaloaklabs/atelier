// Writes a made-up style photo library for `just mac-app-shots`: flat drawn images, not photos, and an `index.json`
// in the format `StylePhotoLibrary` reads (decision 289). Nothing it writes is committed.
//
// Usage: swift Tools/SampleStylePhotos/main.swift <folder>

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: main.swift <folder>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// Each profile's wall, floor and furniture colors, and how many living-room images it gets.
let palettes: [(id: String, wall: [CGFloat], floor: [CGFloat], piece: [CGFloat], count: Int)] = [
    ("classical-symmetry", [0.93, 0.90, 0.84], [0.55, 0.40, 0.28], [0.35, 0.42, 0.55], 3),
    ("eclectic-bohemian", [0.88, 0.70, 0.52], [0.62, 0.36, 0.22], [0.55, 0.25, 0.40], 3),
    ("japandi", [0.92, 0.90, 0.86], [0.78, 0.68, 0.55], [0.45, 0.45, 0.42], 2),
    ("mid-century-modern", [0.90, 0.86, 0.76], [0.50, 0.32, 0.18], [0.20, 0.45, 0.45], 1),
]

func color(_ rgb: [CGFloat], _ shade: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: rgb[0] * shade, green: rgb[1] * shade, blue: rgb[2] * shade, alpha: 1)
}

/// A flat drawing of a wall, a floor and a long piece of furniture, varied by `variant`.
func drawing(wall: [CGFloat], floor: [CGFloat], piece: [CGFloat], variant: Int) -> CGImage {
    let width = 640
    let height = 440
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let horizon = CGFloat(150 + 30 * variant)
    context.setFillColor(color(wall))
    context.fill(CGRect(x: 0, y: horizon, width: CGFloat(width), height: CGFloat(height) - horizon))
    context.setFillColor(color(floor))
    context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: horizon))
    context.setFillColor(color(piece))
    let left = CGFloat(120 + 60 * variant)
    context.fill(CGRect(x: left, y: horizon - 40, width: 300, height: 110))
    context.setFillColor(color(piece, 0.8))
    context.fill(CGRect(x: left - 20, y: horizon - 40, width: 30, height: 140))
    context.fill(CGRect(x: left + 290, y: horizon - 40, width: 30, height: 140))
    context.setFillColor(color(wall, 0.85))
    context.fill(CGRect(x: 460 - 80 * CGFloat(variant), y: horizon + 120, width: 110, height: 140))
    return context.makeImage()!
}

var entries: [[String: String]] = []
for palette in palettes {
    for variant in 0..<palette.count {
        let name = "\(palette.id)-living-room-\(variant + 1).png"
        let destination = CGImageDestinationCreateWithURL(
            folder.appending(path: name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(
            destination, drawing(wall: palette.wall, floor: palette.floor, piece: palette.piece, variant: variant), nil)
        guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(name)") }
        entries.append([
            "profileID": palette.id, "roomType": "livingRoom", "file": name, "photographer": "Made-up sample",
            "sourcePage": "https://example.com/style-photos/\(name)", "license": "Sample, not a photo",
            "fetched": "2026-12-04",
        ])
    }
}
let index: [String: Any] = ["schemaVersion": 1, "photos": entries]
let data = try JSONSerialization.data(withJSONObject: index, options: [.prettyPrinted, .sortedKeys])
try data.write(to: folder.appending(path: "index.json"))
print("Wrote \(entries.count) sample images to \(folder.path)")
