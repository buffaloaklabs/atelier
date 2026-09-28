import Testing

@testable import AtelierCore

struct CaptureExportGateTests {
    @Test func writesWhenNothingHasBeenExported() {
        #expect(
            CaptureExportGate.alreadySaved(
                changeCount: 12, exportedChangeCount: nil, wantsMeshes: false, lastExportHasMeshes: false,
                lastFileName: nil) == nil)
    }

    /// Pressing Export again with nothing captured since names the file that already holds the capture.
    @Test func doesNotWriteAgainWhenNothingChanged() {
        #expect(
            CaptureExportGate.alreadySaved(
                changeCount: 12, exportedChangeCount: 12, wantsMeshes: false, lastExportHasMeshes: false,
                lastFileName: "vision-1.json") == "vision-1.json")
        #expect(
            CaptureExportGate.alreadySaved(
                changeCount: 12, exportedChangeCount: 12, wantsMeshes: true, lastExportHasMeshes: true,
                lastFileName: "vision-1.json") == "vision-1.json")
    }

    @Test func writesWhenAnythingArrivedSinceTheLastExport() {
        #expect(
            CaptureExportGate.alreadySaved(
                changeCount: 13, exportedChangeCount: 12, wantsMeshes: false, lastExportHasMeshes: false,
                lastFileName: "vision-1.json") == nil)
    }

    /// Asking for meshes the last export did not write is a reason to write again.
    @Test func writesWhenMeshesAreWantedAndTheLastExportLacksThem() {
        #expect(
            CaptureExportGate.alreadySaved(
                changeCount: 12, exportedChangeCount: 12, wantsMeshes: true, lastExportHasMeshes: false,
                lastFileName: "vision-1.json") == nil)
    }
}
