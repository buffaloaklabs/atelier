import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Testing

@testable import AtelierStudio

/// The owner's tightenings applied to data already stored, through the function `plugins update` shares (decision
/// 992). Over the mock plugin, a stand-in network (`StandInTransport`) and in-memory secrets (`InMemoryPluginSecrets`).
@Suite("StoredTerms")
struct StoredTermsTests {
    typealias Rig = PluginUpdaterTests.Rig

    static func tighten(
        _ rig: Rig, _ id: String, _ tightenings: TermsTightenings, at now: Date = PluginUpdaterTests.now
    )
        throws -> StoredTermsEffect
    {
        try TermsTightening.record(tightenings, for: id, plugins: rig.plugins, suggestions: rig.suggestions, now: now)
    }

    @Test func noStoreDeletesTheStoredProducts() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        let effect = try Self.tighten(rig, mock.id, TermsTightenings(storeProducts: false))
        #expect((effect.removed?.productsDropped ?? 0) > 0)
        #expect(try rig.suggestions.products().isEmpty && PluginUpdaterTests.photoCount(rig) == 0)
        #expect(try rig.plugins.readTrust().plugins[mock.id]?.tightenings == TermsTightenings(storeProducts: false))
        #expect(TermsTightening.effectLines(effect).first?.hasPrefix("Products are no longer kept") == true)
    }

    @Test func noPhotosDeletesThePhotosAndKeepsTheProducts() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { $0.terms.mayKeepPhotos = true }
        let count = try rig.suggestions.products().count
        let effect = try Self.tighten(rig, mock.id, TermsTightenings(keepPhotos: false))
        #expect(effect.photosDeleted == count && PluginUpdaterTests.photoCount(rig) == 0)
        #expect(try rig.suggestions.products().count == count)
    }

    @Test func shorterRemovalDaysPurgeWithTheNewGrace() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        let later = PluginUpdaterTests.now.addingTimeInterval(33 * 86_400)
        let effect = try Self.tighten(rig, mock.id, TermsTightenings(removalDeadlineDays: 1), at: later)
        #expect((effect.purged?.productsDropped ?? 0) > 0)
        #expect(try rig.suggestions.products().isEmpty)
    }

    @Test func aLaterTighteningOfAnotherFieldDoesNotRepeatTheDeletion() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { $0.terms.mayKeepPhotos = true }
        #expect(try Self.tighten(rig, mock.id, TermsTightenings(keepModels: false)).isEmpty)
        #expect(try Self.tighten(rig, mock.id, TermsTightenings(keepModels: false)).isEmpty)
        #expect(try !rig.suggestions.products().isEmpty && PluginUpdaterTests.photoCount(rig) > 0)
    }
}
