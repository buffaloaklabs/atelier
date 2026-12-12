import AtelierCore
import Foundation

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
}
