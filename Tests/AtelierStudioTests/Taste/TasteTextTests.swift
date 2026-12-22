import Testing

@testable import AtelierStudio

/// A rating's words and stars (decision 1247).
struct TasteTextTests {
    @Test func starsAndLabels() {
        #expect(TasteText.stars(3) == "★★★☆☆")
        #expect(TasteText.stars(0) == "☆☆☆☆☆" && TasteText.stars(5) == "★★★★★")
        #expect(TasteText.menuTitle(1) == "1 Star" && TasteText.menuTitle(4) == "4 Stars")
        #expect(
            TasteText.accessibilityLabel(.stale(stars: 3, note: "Made-up note"))
                == "Rated 3 of 5 stars, before your edits")
        #expect(TasteText.accessibilityLabel(.current(stars: 3, note: "")) == "Rated 3 of 5 stars")
        #expect(TasteText.accessibilityLabel(.none) == "Not rated")
    }

    @Test func aNoteIsOneShortLine() {
        #expect(TasteRatings.Entry.note(from: "  Made up,\non two lines \n") == "Made up, on two lines")
        #expect(TasteRatings.Entry.note(from: String(repeating: "a", count: 600)).count == 500)
        #expect(TasteRatings.Entry.note(from: " \n ") == "")
    }
}
