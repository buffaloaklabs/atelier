import AtelierCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@testable import AtelierEvals

/// What the bake-off's tests share: the shipped profiles, a made-up personal profile, and a made-up sample.
enum BakeoffTestSupport {
    /// The four shipped profiles, read from the repository's `Playbook/`.
    static let shippedProfiles: [DesignProfile] = {
        (try? Playbook.load(from: repositoryRoot.appending(path: "Playbook")).profiles) ?? []
    }()

    /// A made-up personal profile: Japandi's, renamed.
    static var personalProfile: DesignProfile {
        var profile = shippedProfiles.first { $0.id == "japandi" }!
        profile.id = "made-up-personal"
        profile.title = "Made-Up Personal"
        profile.kind = .personal
        profile.materials = ["made-up cork", "oak"]
        return profile
    }

    /// The shipped profiles and the made-up personal one.
    static var profiles: [DesignProfile] { shippedProfiles + [personalProfile] }

    /// A made-up sample of 240 products in eight kinds.
    static let sample: BakeoffSample = BakeoffSample.draw(
        from: BakeoffSampleTests.listings(perKind: BakeoffSampleTests.nineKinds), seed: 11)

    /// A fresh bake-off folder in a temporary data directory; the caller removes `folder.dataDirectory`.
    static func folder() throws -> BakeoffFolder {
        BakeoffFolder(dataDirectory: try temporaryDirectory())
    }

    /// A small made-up photo, drawn as a PNG.
    static let photoData: Data = {
        let context = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.4, green: 0.6, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }()

    /// Writes `photoData` as each sampled product's photo in `folder`.
    static func drawPhotos(in folder: BakeoffFolder) throws {
        try FileManager.default.createDirectory(at: folder.photos, withIntermediateDirectories: true)
        for product in sample.products { try photoData.write(to: folder.photo(of: product.listing)) }
    }
}
