import Foundation
import Testing

@testable import AtelierCore

struct ThisDeviceTests {
    /// The modules the phone app shares with the Mac name the machine through `ThisDevice` (decision 1781), so the phone
    /// never says "this Mac". `AtelierStudio` holds the Mac window's own words too, so only the file whose sentences the
    /// phone can reach is read there.
    @Test func noSentenceThePhoneSharesSaysThisMac() throws {
        let sources = try FixtureCatalog().root.deletingLastPathComponent().appending(path: "Sources")
        var files = [sources.appending(path: "AtelierStudio/SurfaceImageLibrary.swift")]
        for module in ["AtelierCore", "AtelierUSD", "AtelierPhoneKit"] {
            let found = FileManager.default.enumerator(
                at: sources.appending(path: module), includingPropertiesForKeys: nil)
            while let url = found?.nextObject() as? URL {
                if url.pathExtension == "swift" { files.append(url) }
            }
        }
        #expect(files.count > 100)
        for url in files where url.lastPathComponent != "ThisDevice.swift" {
            for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                #expect(!code.contains("this Mac"), "\(url.lastPathComponent): \(code)")
            }
        }
        #if os(macOS)
            #expect(ThisDevice.name == "this Mac")
        #endif
    }
}
