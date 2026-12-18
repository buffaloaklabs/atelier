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

    @Test func aTighteningWaitsForNoRunAndPreviewsItsLoss() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        let count = try rig.suggestions.products().count
        let loss = TermsTightening.preview(
            TermsTightenings(storeProducts: false), for: mock.id, suggestions: rig.suggestions,
            now: PluginUpdaterTests.now)
        #expect(loss.removesAll && loss.products == count)
        let held = try rig.plugins.lockPlugin(mock.id)
        #expect(throws: PluginInstallError.busy(mock.id)) {
            try Self.tighten(rig, mock.id, TermsTightenings(storeProducts: false))
        }
        #expect(try rig.plugins.readTrust().plugins[mock.id]?.tightenings == TermsTightenings())
        #expect(try rig.suggestions.products().count == count)
        held.release()
        _ = try Self.tighten(rig, mock.id, TermsTightenings(storeProducts: false))
        #expect(try rig.suggestions.products().isEmpty)
    }

    // MARK: A shorter refresh limit (decision 1030)

    static func expiries(_ rig: Rig, _ id: String) throws -> [Date?] {
        try rig.suggestions.products().flatMap(\.sources).filter { $0.source == id }.map(\.expiresAt)
    }

    @Test func aShorterRefreshTighteningMovesTheStoredExpiryEarlierAndClearingItDoesNotExtendIt() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        let fetched = PluginUpdaterTests.now
        let before = try Self.expiries(rig, mock.id)
        #expect(!before.isEmpty && before.allSatisfy { $0 == fetched.addingTimeInterval(30 * 86_400) })
        let effect = try Self.tighten(rig, mock.id, TermsTightenings(refreshDays: 10))
        #expect(effect.expiryMoved == before.count && effect.purged == nil)
        #expect(try Self.expiries(rig, mock.id).allSatisfy { $0 == fetched.addingTimeInterval(10 * 86_400) })
        #expect(TermsTightening.effectLines(effect).contains { $0.contains("now expire sooner") })
        // Clearing the tightening makes the terms looser again, which never extends what is stored.
        let cleared = try Self.tighten(rig, mock.id, TermsTightenings())
        #expect(cleared.expiryMoved == 0)
        #expect(try Self.expiries(rig, mock.id).allSatisfy { $0 == fetched.addingTimeInterval(10 * 86_400) })
    }

    @Test func aShorterRefreshThatPutsListingsPastTheirGraceIsPreviewedAndPurged() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        let count = try rig.suggestions.products().count
        // Twenty days on, a ten-day limit and the week's grace put every listing past it; thirty days did not.
        let later = PluginUpdaterTests.now.addingTimeInterval(20 * 86_400)
        let loss = TermsTightening.preview(
            TermsTightenings(refreshDays: 10), for: mock.id, suggestions: rig.suggestions, now: later)
        #expect(loss.expiredListings == count && loss.products == count && !loss.removesAll)
        #expect(loss.words?.contains("past their removal deadline under the new terms") == true)
        let unchanged = TermsTightening.preview(
            TermsTightenings(refreshDays: 25), for: mock.id, suggestions: rig.suggestions, now: later)
        #expect(unchanged.expiredListings == 0 && unchanged.products == 0)
        let effect = try Self.tighten(rig, mock.id, TermsTightenings(refreshDays: 10), at: later)
        #expect(effect.purged?.productsDropped == count)
        #expect(try rig.suggestions.products().isEmpty)
    }

    @Test func anUpdateWithAShorterRefreshMovesTheExpiryAndALongerOneDoesNot() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        let fetched = PluginUpdaterTests.now
        let longer = try await PluginUpdaterTests.update(rig, mock) {
            $0.version = "1.1.0"
            $0.terms.refreshDays = 60
        }
        #expect(longer.stored.expiryMoved == 0)
        #expect(try Self.expiries(rig, mock.id).allSatisfy { $0 == fetched.addingTimeInterval(30 * 86_400) })
        let shorter = try await PluginUpdaterTests.update(rig, mock) {
            $0.version = "1.2.0"
            $0.terms.refreshDays = 7
        }
        let count = try Self.expiries(rig, mock.id).count
        #expect(count > 0 && shorter.stored.expiryMoved == count)
        #expect(try Self.expiries(rig, mock.id).allSatisfy { $0 == fetched.addingTimeInterval(7 * 86_400) })
        #expect(PluginUpdateSummary.outcomeLines(shorter).contains { $0.contains("now expire sooner") })
    }
}
