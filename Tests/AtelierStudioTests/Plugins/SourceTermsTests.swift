import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("SourceTerms")
struct SourceTermsTests {
    typealias Terms = SuggestionSourceTerms

    static let open = Terms(
        mayStoreProducts: true, mayKeepPhotos: true, mayShowInApp: true, refreshDays: nil, mayKeepModels: true,
        removalDeadlineDays: nil, automatedAccess: .allowed, attribution: nil, termsVersion: "2026-01-01")
    static let tight = Terms(
        mayStoreProducts: false, mayKeepPhotos: false, mayShowInApp: false, refreshDays: 3, mayKeepModels: false,
        removalDeadlineDays: 1, automatedAccess: .none, attribution: "Products from Example Furniture",
        termsVersion: "2026-06-01")
    static let mixed = Terms(
        mayStoreProducts: true, mayKeepPhotos: false, mayShowInApp: true, refreshDays: 7, mayKeepModels: true,
        removalDeadlineDays: 5, automatedAccess: .feed, attribution: nil, termsVersion: nil)
    static let other = Terms(
        mayStoreProducts: true, mayKeepPhotos: true, mayShowInApp: false, refreshDays: 30, mayKeepModels: false,
        removalDeadlineDays: nil, automatedAccess: .allowed, attribution: "Example Shades Co.", termsVersion: "1")

    static let pairs: [(Terms, Terms)] = [
        (open, tight), (open, mixed), (open, other), (tight, mixed), (tight, other), (mixed, other),
        (open, open), (tight, tight), (mixed, mixed), (other, tight), (mixed, open), (other, open),
    ]

    /// Whether `a` is at least as restrictive as `b` on every field.
    static func atLeastAsStrict(_ a: Terms, than b: Terms) -> Bool {
        func rank(_ access: CatalogTerms.AutomatedAccess) -> Int {
            [CatalogTerms.AutomatedAccess.none, .feed, .allowed].firstIndex(of: access)!
        }
        func days(_ x: Int?, _ y: Int?) -> Bool { y == nil || (x != nil && x! <= y!) }
        return (!a.mayStoreProducts || b.mayStoreProducts) && (!a.mayKeepPhotos || b.mayKeepPhotos)
            && (!a.mayKeepModels || b.mayKeepModels) && (!a.mayShowInApp || b.mayShowInApp)
            && days(a.refreshDays, b.refreshDays) && days(a.removalDeadlineDays, b.removalDeadlineDays)
            && rank(a.automatedAccess) <= rank(b.automatedAccess)
            && (a.attribution != nil || b.attribution == nil)
    }

    @Test(arguments: pairs.indices) func stricterNeverLoosens(_ index: Int) {
        let (a, b) = Self.pairs[index]
        let result = a.stricter(than: b)
        #expect(result == b.stricter(than: a))
        #expect(Self.atLeastAsStrict(result, than: a))
        #expect(Self.atLeastAsStrict(result, than: b))
    }

    @Test func refreshDaysNilIsUnlimited() {
        func terms(_ days: Int?) -> Terms {
            Terms(mayStoreProducts: true, mayKeepPhotos: true, mayShowInApp: true, refreshDays: days)
        }
        #expect(terms(nil).stricter(than: terms(7)).refreshDays == 7)
        #expect(terms(7).stricter(than: terms(nil)).refreshDays == 7)
        #expect(terms(nil).stricter(than: terms(nil)).refreshDays == nil)
        #expect(terms(3).stricter(than: terms(7)).refreshDays == 3)
    }

    @Test func automatedAccessOrdersNoneFirst() {
        func access(_ value: CatalogTerms.AutomatedAccess) -> Terms {
            Terms(
                mayStoreProducts: true, mayKeepPhotos: true, mayShowInApp: true, refreshDays: nil,
                automatedAccess: value)
        }
        #expect(access(.none).stricter(than: access(.feed)).automatedAccess == .none)
        #expect(access(.allowed).stricter(than: access(.feed)).automatedAccess == .feed)
        #expect(access(.allowed).stricter(than: access(.none)).automatedAccess == .none)
        #expect(access(.allowed).stricter(than: access(.allowed)).automatedAccess == .allowed)
    }

    @Test func anAttributionIsShownWithTheSourceNotHidingIt() {
        var terms = Self.open
        #expect(terms.showableInStudio)
        terms.attribution = "Products from Example Furniture"
        #expect(terms.showableInStudio)
        terms.mayShowInApp = false
        terms.attribution = nil
        #expect(!terms.showableInStudio)
    }

    @Test func existingWordsAreUnchanged() {
        #expect(MadeUpFeedSource().terms.words == "products kept, photos kept, shown in the app, no refresh limit")
    }

    @Test func newTermsHaveWords() {
        #expect(
            Self.tight.words
                == "products not kept, photos deleted once judged, not shown in the app, refreshed within 3 days, "
                + "models not kept, removed within 1 day of being dropped, automated access not allowed, "
                + "attribution required")
        #expect(Self.other.words.hasSuffix("models not kept, crawling allowed, attribution required"))
    }

    @Test func oldTermsStillBuild() {
        let old = Terms(mayStoreProducts: true, mayKeepPhotos: false, mayShowInApp: true, refreshDays: 7)
        let spelled = Terms(
            mayStoreProducts: true, mayKeepPhotos: false, mayShowInApp: true, refreshDays: 7, mayKeepModels: false,
            removalDeadlineDays: nil, automatedAccess: .feed, attribution: nil, termsVersion: nil)
        #expect(old == spelled)
    }

    @Test func catalogTermsConvertWithTheirVersion() {
        let catalog = CatalogTerms(
            mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false, mayShowInApp: true, refreshDays: 7,
            removalDeadlineDays: 2, automatedAccess: .feed, attribution: "Example")
        let terms = Terms(catalog, termsVersion: "2026-12-01")
        #expect(terms.termsVersion == "2026-12-01")
        #expect(terms.removalDeadlineDays == 2)
        #expect(terms.attribution == "Example")
        #expect(terms.refreshDays == 7)
    }
}
