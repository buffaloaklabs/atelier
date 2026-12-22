import Foundation
import Testing

/// The app's live listing services pass every service `ListingServices` can take, so a feature behind a seam is not
/// left off in the app while its tests pass over stand-ins (decision 569, after Retexture with Tripo… shipped without its
/// retexturer). Read from the sources, so no test builds a live service.
struct LiveListingServicesTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The services the app leaves out on purpose, each with its reason.
    private static let leftOut: [String: String] = [
        "library": "the owner's model library is searched by no live service yet",
        "editor": "a paid photo edit is not wired until the owner approves it (decision 1337)",
    ]

    /// The labels of `ListingServices.init`'s parameters.
    static func parameters() throws -> [String] {
        let text = try String(
            contentsOf: root.appending(path: "Sources/AtelierStudio/Listing/ListingServices.swift"), encoding: .utf8)
        guard let start = text.range(of: "public init(\n"),
            let end = text.range(of: ") {", range: start.upperBound..<text.endIndex)
        else { return [] }
        let list = text[start.upperBound..<end.lowerBound]
        // Each parameter is `label: type`, split on commas outside parentheses.
        var labels: [String] = []
        var depth = 0
        var current = ""
        for character in list {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
            if character == "," && depth == 0 {
                labels.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        labels.append(current)
        return labels.compactMap { parameter in
            parameter.split(separator: ":").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }.filter { !$0.isEmpty }
    }

    @Test func theAppPassesEveryListingService() throws {
        let labels = try Self.parameters()
        #expect(labels.contains("retexturer") && labels.contains("generator"))
        let support = try String(
            contentsOf: Self.root.appending(path: "Sources/AtelierStudioModels/StudioAppSupport.swift"),
            encoding: .utf8)
        guard let start = support.range(of: "return ListingServices(") else {
            Issue.record("no live listing services")
            return
        }
        let call = support[start.upperBound...].prefix { $0 != "}" }
        let missing = labels.filter { !call.contains("\($0):") && Self.leftOut[$0] == nil }
        #expect(missing.isEmpty, "the live listing services leave out \(missing)")
    }
}
