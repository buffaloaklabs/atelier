import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A paint color read from a made-up page and filled into a finish form (decision 838). No test loads a page: each
/// reads a page the loader's reading of the made-up HTML, saved as JSON.
struct PaintPageTests {
    private func page(_ name: String) throws -> ProductPage {
        try SnapshotPageLoaderTests.fixturePage(name)
    }

    @Test func readsAnIndexPagesLabeledFields() throws {
        let paint = try PaintPageReader.read(try page("paint-labeled")).get()
        #expect(paint.name == "Harbor Fog")
        #expect(paint.brand == "Larkspur Paint")
        #expect(paint.code == "LP-218")
        // The specifications' hex, not the similar color's further down.
        #expect(paint.hex == "#5A7380")
        #expect(paint.lab == LabColor(l: 47.0, a: -5.8, b: -10.1))
        #expect(paint.pageLRV == 47)
        #expect(paint.label == "Larkspur Paint Harbor Fog LP-218")
    }

    /// The page's "LRV" is its L*; the form takes the LRV computed from the color, and says why.
    @Test func importComputesTheLRVAndIgnoresThePagesLightness() throws {
        let paint = try PaintPageReader.read(try page("paint-labeled")).get()
        let made = FinishForm(nil).importing(paint)
        #expect(made.form.kind == .paint && made.form.entry == .hex && made.form.hex == "#5A7380")
        #expect(made.form.name == "Larkspur Paint Harbor Fog LP-218")
        // The L*a*b* fields hold the hex's own conversion, so switching the entry keeps the color.
        let fields = try #require(
            [made.form.l, made.form.a, made.form.b].compactMap(Double.init).count == 3
                ? LabColor(l: Double(made.form.l)!, a: Double(made.form.a)!, b: Double(made.form.b)!) : nil)
        #expect(FinishForm.hex(of: fields) == "#5A7380")
        var switched = made.form
        switched.entry = .lab
        #expect(try FinishForm.hex(of: #require(switched.finish().get().color)) == "#5A7380")
        #expect(made.form.lrv == "16")
        #expect(made.offeredLRV == nil)
        #expect(made.notes.contains("LRV 16 is computed from the color."))
        #expect(made.notes.contains { $0.contains("LRV 47 is its L*") })
        let finish = try made.form.finish().get()
        #expect(finish.source == .hex && finish.lrv == 16 && finish.name == "Larkspur Paint Harbor Fog LP-218")
        #expect(finish.color == LabColor(srgbHex: "5A7380"))
    }

    /// No labels: the hex and LRV written in the meta description, the name from the title.
    @Test func readsTheGenericFallback() throws {
        let paint = try PaintPageReader.read(try page("paint-generic")).get()
        #expect(paint.hex == "#8A9A7B" && paint.lab == nil && paint.brand == nil && paint.code == nil)
        #expect(paint.name == "Quiet Moss")
        #expect(paint.pageLRV == 30)
        let made = FinishForm(nil).importing(paint)
        #expect(made.form.lrv == "30" && made.form.name == "Quiet Moss")
        // The page's 30 agrees with the computed 29.9, so no note says otherwise.
        #expect(!made.notes.contains { $0.contains("not used") })
    }

    @Test func aPageWithLabOnlyIsEnteredAsLab() throws {
        let page = ProductPage(
            finalURL: "https://www.example.com/paint", title: "Made-Up Cinder",
            visibleText: "Color name: Made-Up Cinder\nCIELAB: 30.5, 2.1, -4.0\nLRV: 25")
        let paint = try PaintPageReader.read(page).get()
        #expect(paint.lab == LabColor(l: 30.5, a: 2.1, b: -4.0) && paint.hex == nil && paint.name == "Made-Up Cinder")
        let made = FinishForm(nil).importing(paint)
        #expect(made.form.entry == .lab && made.form.lrv == "6")
        #expect(made.notes.contains("The page gives LRV 25, which does not match its color, so it is not used."))
        #expect(try made.form.finish().get().source == .lab)
    }

    @Test func aPageWithNoColorIsRefused() throws {
        #expect(PaintPageReader.read(try page("visible-text-only")) == .failure(.noColor))
        #expect(PaintPageError.noColor.description.contains("No paint color"))
    }

    /// An LRV the person typed is kept, and the computed one offered; the image and kind change only as the import
    /// says, and nothing is saved anywhere: the form is a value.
    @Test func theOwnersLRVIsKept() throws {
        var form = FinishForm(SurfaceFinish(kind: .wood, lrv: 20, name: "Old", source: .lab))
        form.lrv = "20"
        let paint = try PaintPageReader.read(try page("paint-labeled")).get()
        let made = form.importing(paint)
        #expect(made.form.lrv == "20" && made.offeredLRV == "16")
        #expect(made.notes.contains("Your LRV 20 is kept; the color gives 16."))
        #expect(made.form.kind == .paint && made.form.original == form.original)
        // The same LRV typed is no question, compared as a number.
        for same in ["16", "16.0", " 16.00 "] {
            form.lrv = same
            #expect(form.importing(paint).offeredLRV == nil, "\(same)")
        }
    }

    /// Coordinating colors' swatches before the color's own details are passed over for the color nearest its name
    /// and code.
    @Test func relatedSwatchesBeforeTheDetailsAreIgnored() throws {
        let paint = try PaintPageReader.read(try page("paint-related-first")).get()
        #expect(paint.hex == "#6B8E8A")
        #expect(paint.lab == LabColor(l: 56.4, a: -13.1, b: -1.9))
        #expect(paint.label == "Fernhill Made-Up Paints Tidewater FH-301")
        #expect(paint.pageLRV == 24)
    }

    /// The page's own color in L*, a* and b* lines; its similar color's hex is never taken as its own.
    @Test func ownLabIsNotPairedWithASimilarColorsHex() throws {
        let paint = try PaintPageReader.read(try page("paint-lab-only")).get()
        #expect(paint.lab == LabColor(l: 38.2, a: 24.5, b: 18.1))
        #expect(paint.hex == nil)
        #expect(paint.name == "Ember" && paint.code == "MU-77")
        let made = FinishForm(nil).importing(paint)
        #expect(made.form.entry == .lab && made.form.l == "38.2" && made.form.lrv == "10")
    }

    /// A Lab far from the hex, past the window, is not paired with it.
    @Test func aDistantLabIsNotPaired() throws {
        let filler = Array(repeating: "Made-up text", count: PaintPageReader.window + 5).joined(separator: "\n")
        let page = ProductPage(
            finalURL: "https://www.example.com/paint", title: "Made-Up Dune",
            visibleText: "Name\nMade-Up Dune\nHex\n#C2B280\n\(filler)\nLab\n12.0, 3.0, 4.0")
        let paint = try PaintPageReader.read(page).get()
        #expect(paint.hex == "#C2B280" && paint.lab == nil)
    }

    @Test func commonLabAndHexFormsAreRead() {
        let expected = LabColor(l: 42.8, a: -6.7, b: -9.9)
        for text in [
            "42.8, -6.7, -9.9", "L* 42.8 a* -6.7 b* -9.9", "L 42.8, a -6.7, b -9.9", "(42.8; -6.7; -9.9)",
            "D65/2°: 42.8, -6.7, -9.9",
        ] {
            #expect(PaintPageReader.lab(text) == expected, "\(text)")
        }
        #expect(PaintPageReader.hex("#4E6") == "#44EE66")
        #expect(PaintPageReader.hex("abc") == "#AABBCC")
        #expect(PaintPageReader.hex("#4E69") == nil)
        let lines = ProductPage(
            finalURL: "https://www.example.com/paint", title: "Made-Up Ash",
            visibleText: "Name: Made-Up Ash\nL*: 42.8\na*: -6.7\nb*: -9.9")
        #expect((try? PaintPageReader.read(lines).get())?.lab == expected)
        let short = ProductPage(
            finalURL: "https://www.example.com/paint", title: "Made-Up Ash", visibleText: "Name: Made-Up Ash\nHex: #ABC"
        )
        #expect((try? PaintPageReader.read(short).get())?.hex == "#AABBCC")
    }

    @Test func valuesAreReadStrictly() {
        #expect(PaintPageReader.hex("4e6975") == "#4E6975")
        #expect(PaintPageReader.hex("#4E6975FF") == nil)
        #expect(PaintPageReader.lab("42.8, -6.7, -9.9") == LabColor(l: 42.8, a: -6.7, b: -9.9))
        #expect(PaintPageReader.lab("142, 0, 0") == nil)
        #expect(PaintPageReader.lrv("43 (Medium Light)") == 43)
        #expect(PaintPageReader.lrv("High") == nil)
    }

    /// LRV as `100 × Y`: L* 50 is Y 18.4%, and white and black are 100 and 0.
    @Test func relativeLuminanceInvertsLightness() {
        #expect(abs(LabColor(l: 50, a: 0, b: 0).relativeLuminance - 0.18419) < 0.0001)
        #expect(LabColor(l: 100, a: 0, b: 0).relativeLuminance == 1)
        #expect(LabColor(l: 0, a: 0, b: 0).relativeLuminance == 0)
        let gray = LabColor(red: 0.5, green: 0.5, blue: 0.5)
        #expect(abs(gray.relativeLuminance - 0.21404) < 0.0001)
    }

    /// Decimal commas are read as points when something else parts the numbers (decision 2028).
    @Test func aLabWithDecimalCommasIsRead() {
        let expected = LabColor(l: 42.8, a: -6.7, b: -9.9)
        for value in ["42,8 / -6,7 / -9,9", "L* 42,8 a* -6,7 b* -9,9", "42,8; -6,7; -9,9"] {
            #expect(PaintPageReader.lab(value) == expected, "\(value)")
        }
        #expect(PaintPageReader.lab("43, 7, 10") == LabColor(l: 43, a: 7, b: 10))
        #expect(PaintPageReader.lab("43,7,10") == LabColor(l: 43, a: 7, b: 10))
        for text in ["L*a*b*: 42,8 / -6,7 / -9,9", "L*: 42,8\na*: -6,7\nb*: -9,9"] {
            let page = ProductPage(
                finalURL: "https://www.example.com/paint", title: "Made-Up Ash",
                visibleText: "Name: Made-Up Ash\n\(text)")
            #expect((try? PaintPageReader.read(page).get())?.lab == expected, "\(text)")
        }
    }
}
