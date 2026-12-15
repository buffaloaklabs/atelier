import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A source's reader and terms behind the seam (decision 874).
struct SuggestionSourceTests {
    @Test func theMadeUpFeedIsTheOneSource() throws {
        #expect(SuggestionSources.all.map(\.id) == ["made-up"])
        let source = try #require(SuggestionSources.source(id: "made-up"))
        #expect(source.fileExtensions == ["csv"])
        let feed = try Data(contentsOf: FeedReaderTests.feedURL)
        #expect(source.read(feed) == MadeUpFeedReader.read(feed))
        #expect(SuggestionSources.source(id: "some-network") == nil)
    }

    @Test func termsInWordsAndStaleness() {
        let terms = SuggestionSourceTerms(
            mayStoreProducts: true, mayKeepPhotos: false, mayShowInApp: false, refreshDays: 1)
        #expect(
            terms.words
                == "products kept, photos deleted once judged, not shown in the app, refreshed within 1 day, models not kept"
        )
        let read = Date(timeIntervalSince1970: 1_797_000_000)
        #expect(!terms.isStale(lastRead: read, now: read.addingTimeInterval(3_600)))
        #expect(terms.isStale(lastRead: read, now: read.addingTimeInterval(90_000)))
        #expect(!MadeUpFeedSource().terms.isStale(lastRead: read, now: read.addingTimeInterval(9e9)))
    }
}
