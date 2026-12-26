import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginRefresh")
struct PluginRefreshTests {
    static let now = Date(timeIntervalSince1970: 1_797_315_300)

    static func summary(
        refreshDays: Int? = 7, fetched: Date? = nil, ran: Bool = true, intact: Bool = true,
        missing: Bool = false, store: Bool = true, complete: Bool = true, crawls: Bool = false,
        access: CatalogTerms.AutomatedAccess = .feed
    ) -> PluginSummary {
        let manifest = PluginManifestValidatorTests.manifest()
        var terms = SuggestionSourceTerms(manifest.terms.catalogTerms, termsVersion: manifest.terms.termsVersion)
        terms.refreshDays = refreshDays
        terms.mayStoreProducts = store
        terms.automatedAccess = access
        var summary = PluginSummary(
            id: "example-furniture", name: "Example Furniture", version: "1.0.0", tier: 1, program: nil,
            license: "MIT", hosts: [], terms: terms, manifestTerms: manifest.terms, tightenings: TermsTightenings(),
            origin: "folder", intact: intact,
            lastRun: ran ? PluginSummary.LastRun(fetchedAt: fetched, products: 1, complete: complete) : nil,
            expiredProducts: 0,
            settings: [
                PluginSummary.SettingStatus(
                    key: "feedToken", label: "Feed token", secret: true, required: true, isSet: !missing,
                    plainValue: nil)
            ])
        summary.crawlsPages = crawls
        return summary
    }

    @Test func whatIsDue() {
        let day = 86_400.0
        typealias Verdict = PluginRefresh.Verdict
        func verdict(_ summary: PluginSummary, all: Bool = false) -> Verdict {
            PluginRefresh.verdict(summary, now: Self.now, all: all)
        }
        #expect(verdict(Self.summary(ran: false)) == .due("it was never run"))
        #expect(verdict(Self.summary(fetched: nil)) == .due("its last fetch time is unknown"))
        #expect(
            verdict(Self.summary(fetched: Self.now.addingTimeInterval(-6.5 * day)))
                == .due("its catalog goes out of date within a day"))
        #expect(
            verdict(Self.summary(fetched: Self.now.addingTimeInterval(-8 * day))) == .due("its catalog is out of date"))
        if case .notDue = verdict(Self.summary(fetched: Self.now.addingTimeInterval(-2 * day))) {
        } else {
            Issue.record("a fresh catalog is not due")
        }
        #expect(verdict(Self.summary(refreshDays: nil, fetched: Self.now)) == .notDue("its terms set no refresh limit"))
        #expect(
            verdict(Self.summary(refreshDays: nil, fetched: Self.now), all: true) == .due("every plugin was asked for"))
        for blocked in [Self.summary(intact: false), Self.summary(missing: true), Self.summary(store: false)] {
            if case .cannot = verdict(blocked, all: true) {} else { Issue.record("\(blocked) can run") }
        }
    }

    @Test func anIncompleteLastRunIsDueAndACrawlTightenedToFeedCannotRun() {
        let fresh = Self.now.addingTimeInterval(-86_400)
        #expect(
            PluginRefresh.verdict(Self.summary(fetched: fresh, complete: false), now: Self.now, all: false)
                == .due("its last run was incomplete"))
        let tightened = Self.summary(fetched: fresh, crawls: true, access: .feed)
        if case .cannot = PluginRefresh.verdict(tightened, now: Self.now, all: true) {
        } else {
            Issue.record("a crawl its terms forbid is not refused")
        }
        if case .notDue = PluginRefresh.verdict(
            Self.summary(fetched: fresh, crawls: true, access: .allowed), now: Self.now, all: false)
        {
        } else {
            Issue.record("an allowed crawl is refused")
        }
    }
}
