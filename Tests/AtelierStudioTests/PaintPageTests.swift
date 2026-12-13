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
        #expect([made.form.l, made.form.a, made.form.b] == ["47", "-5.8", "-10.1"])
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
        // The same LRV typed is no question.
        form.lrv = "16"
        #expect(form.importing(paint).offeredLRV == nil)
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
}
