import Foundation

/// Whether a capture app's Export button should write the recording again.
///
/// It lives in Core, not in the capture apps, so a unit test can reach it: the apps have no test target.
public enum CaptureExportGate {
    /// The file name of the last export when nothing has been captured since it was written, so pressing Export again
    /// would only write the same capture under a new name; `nil` when Export should write.
    ///
    /// `changeCount` counts every anchor update the app has received; `exportedChangeCount` is its value when the last
    /// export was written, or `nil` when nothing has been exported. Asking for meshes that the last export does not
    /// have is a reason to write again.
    public static func alreadySaved(
        changeCount: Int,
        exportedChangeCount: Int?,
        wantsMeshes: Bool,
        lastExportHasMeshes: Bool,
        lastFileName: String?
    ) -> String? {
        guard let exportedChangeCount, exportedChangeCount == changeCount, let lastFileName else { return nil }
        guard !wantsMeshes || lastExportHasMeshes else { return nil }
        return lastFileName
    }
}
