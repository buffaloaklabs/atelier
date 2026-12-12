import AtelierCore
import Foundation
import Testing

@testable import AtelierEvals

/// The bake-off's labeling page (decision 783), drawn from a made-up sample.
struct LabelingPageTests {
    private let sample = BakeoffTestSupport.sample

    @Test func pilotPageListsTwentyAcrossEveryKind() {
        let html = LabelingPage.render(sample: sample, set: .pilot, profiles: BakeoffTestSupport.profiles)
        let pilot = sample.products.filter { $0.labelOrder < 20 }
        #expect(html.components(separatedBy: "<article class=\"product\"").count - 1 == 20)
        for product in pilot { #expect(html.contains("data-item=\"\(product.listing.itemID)\"")) }
        let later = sample.products.first { $0.labelOrder == 20 }!
        #expect(!html.contains("data-item=\"\(later.listing.itemID)\""))
        #expect(html.contains("20 products, about 20 to 30 minutes"))
        for kind in sample.kinds { #expect(html.contains(LabelingPage.words(kind))) }
        // The size, in feet and inches.
        #expect(html.contains(Length.feetAndInches(1)))
        #expect(html.contains("photos/\(pilot[0].listing.itemID).jpg"))
    }

    @Test func restPageListsTheOtherHundred() {
        let html = LabelingPage.render(sample: sample, set: .rest, profiles: BakeoffTestSupport.profiles)
        #expect(html.components(separatedBy: "<article class=\"product\"").count - 1 == 100)
        #expect(html.contains("100 products, about 1.5 to 2 hours"))
    }

    @Test func pageOffersEveryProfileAndNoneOfThese() {
        let html = LabelingPage.render(sample: sample, set: .pilot, profiles: BakeoffTestSupport.profiles)
        for profile in BakeoffTestSupport.profiles {
            #expect(html.contains(">\(profile.title)<"))
            #expect(html.contains("value=\"\(profile.id)\""))
        }
        #expect(html.contains("Made-Up Personal"))
        #expect(html.contains("None of these"))
        #expect(html.contains("Would consider"))
        #expect(html.contains("Would not"))
        #expect(html.contains("Export labels"))
        #expect(html.contains("localStorage"))
    }

    @Test func labelingPageHoldsThePilotFirstAndAllHundredTwenty() throws {
        let html = LabelingPage.render(sample: sample, set: .labeling, profiles: BakeoffTestSupport.profiles)
        #expect(html.components(separatedBy: "<article class=\"product\"").count - 1 == 120)
        #expect(html.contains("120 products, about 2 to 2.5 hours"))
        let items = html.components(separatedBy: "<article class=\"product\" data-item=\"").dropFirst()
            .map { String($0.prefix { $0 != "\"" }) }
        let ordered = sample.products.sorted { $0.labelOrder < $1.labelOrder }.map(\.listing.itemID)
        #expect(items == Array(ordered.prefix(120)))
        // The pilot's twenty first.
        #expect(Set(items.prefix(20)) == Set(sample.products.filter { $0.labelOrder < 20 }.map(\.listing.itemID)))
        // It needs no pilot labels imported.
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        try folder.write(sample, to: folder.sample)
        let url = try LabelingPage.write(
            sample: sample, set: .labeling, profiles: BakeoffTestSupport.profiles, folder: folder)
        #expect(url == folder.root.appending(path: "label-labeling.html"))
    }

    @Test func stylePagesShareThePilotsStorage() {
        func body(_ set: LabelingSet) -> String {
            let html = LabelingPage.render(sample: sample, set: set, profiles: BakeoffTestSupport.profiles)
            return String(html[html.range(of: "<body")!.lowerBound...].prefix { $0 != ">" })
        }
        // The pilot and rest pages keep their own keys, as before; the labeling page writes the pilot's.
        #expect(body(.pilot).contains("data-store=\"pilot\""))
        #expect(body(.rest).contains("data-store=\"rest\""))
        #expect(body(.labeling).contains("data-store=\"pilot\""))
        for set in [LabelingSet.pilot, .rest, .labeling] { #expect(body(set).contains("data-read=\"pilot,rest\"")) }
        #expect(body(.attributes).contains("data-store=\"attributes\" data-read=\"attributes\""))
    }

    @Test func pageOffersEveryStyleTagOnEachCard() {
        let html = LabelingPage.render(sample: sample, set: .pilot, profiles: BakeoffTestSupport.profiles)
        let item = sample.products.first { $0.labelOrder == 0 }!.listing.itemID
        #expect(html.components(separatedBy: "<fieldset class=\"tags\">").count - 1 == 20)
        let positions = StyleTag.all.compactMap { tag in
            html.range(of: "<input type=\"checkbox\" name=\"tag-\(item)\" value=\"\(tag.id)\">")?.lowerBound
        }
        // Every tag, in the list's order.
        #expect(positions.count == StyleTag.all.count)
        #expect(positions == positions.sorted())
        for tag in StyleTag.all { #expect(html.contains("<span>\(LabelingPage.escape(tag.title))</span>")) }
        #expect(html.contains("Retro (1960s–70s)"))
        #expect(html.contains("Modern / contemporary"))
        // The profile choice and the taste mark stand as they were.
        #expect(html.contains("<legend>Fits best</legend>"))
        #expect(html.contains("<legend>For your home</legend>"))
        // The script keeps, restores and exports the tags, under the same storage key.
        #expect(html.contains("styleTags"))
        #expect(html.contains("\"atelier-bakeoff-labels:\" + document.body.dataset.sample"))
    }

    @Test func attributePageOffersNoTags() {
        let html = LabelingPage.render(sample: sample, set: .attributes, profiles: BakeoffTestSupport.profiles)
        #expect(!html.contains("<fieldset class=\"tags\">"))
    }

    @Test func pageNamesNoAbsolutePath() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        try folder.write(sample, to: folder.sample)
        let url = try LabelingPage.write(
            sample: sample, set: .pilot, profiles: BakeoffTestSupport.profiles, folder: folder)
        #expect(url == folder.root.appending(path: "label-pilot.html"))
        let html = try String(contentsOf: url, encoding: .utf8)
        #expect(!html.contains("/Users/"))
        #expect(!html.contains(folder.dataDirectory.path))
        #expect(!html.contains("file://"))
    }

    @Test func pageEscapesNames() {
        var made = sample
        made.products[0].listing.name = "Made-Up <script>alert(1)</script> & \"Sofa\""
        made.products[0].listing.brand = "<b>Made-Up</b>"
        let html = LabelingPage.render(sample: made, set: .pilot, profiles: BakeoffTestSupport.profiles)
        #expect(!html.contains("<script>alert"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt; &amp; &quot;Sofa&quot;"))
        #expect(!html.contains("<b>Made-Up</b>"))
    }

    @Test func restPageWaitsForThePilot() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        try folder.write(sample, to: folder.sample)
        #expect(throws: LabelingPageError.pilotNotLabeled(missing: 20)) {
            _ = try LabelingPage.write(
                sample: sample, set: .rest, profiles: BakeoffTestSupport.profiles, folder: folder)
        }
        // Nineteen labels are not enough.
        let pilot = sample.products.filter { $0.labelOrder < 20 }
        let labels = pilot.prefix(19).map { product in
            LabelExport(
                itemID: product.listing.itemID, bestFit: "japandi", taste: .neutral, notes: "", labeledAt: Date())
        }
        try BakeoffLabelsTests.importing(labels, folder: folder, sample: sample)
        #expect(throws: LabelingPageError.pilotNotLabeled(missing: 1)) {
            _ = try LabelingPage.write(
                sample: sample, set: .rest, profiles: BakeoffTestSupport.profiles, folder: folder)
        }
        let last = pilot[19]
        try BakeoffLabelsTests.importing(
            [LabelExport(itemID: last.listing.itemID, bestFit: "none", taste: .wouldNot, notes: "", labeledAt: Date())],
            folder: folder, sample: sample)
        _ = try LabelingPage.write(sample: sample, set: .rest, profiles: BakeoffTestSupport.profiles, folder: folder)
        #expect(FileManager.default.fileExists(atPath: folder.root.appending(path: "label-rest.html").path))
    }
}
