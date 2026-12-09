import AtelierCore
import AtelierStudio
import Foundation
import Testing

/// `generation.json`: the cap and the keys' references, never a key (decision 441).
struct GenerationSettingsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func defaultsWhenMissing() throws {
        let data = try folder()
        defer { try? FileManager.default.removeItem(at: data) }
        let settings = try GenerationSettings.read(dataDirectory: data)
        #expect(settings == GenerationSettings())
        #expect(settings.monthlyCapUSD == 10)
        #expect(settings.tripoKeyReference == nil)
    }

    @Test func roundTrips() throws {
        let data = try folder()
        defer { try? FileManager.default.removeItem(at: data) }
        let settings = GenerationSettings(
            monthlyCapUSD: Decimal(string: "7.25")!, tripoKeyReference: "op://Made-Up/Tripo/credential")
        try settings.write(to: data)
        #expect(try GenerationSettings.read(dataDirectory: data) == settings)
    }

    @Test(arguments: [
        "tsk_made-up-key", "op:/Made-Up/Tripo/credential", "op://Made-Up", "op://Made-Up/Tripo",
        "op://Made-Up//credential",
        "op://Made-Up/Tripo /credential",
    ])
    func refusesANonOpReference(_ reference: String) throws {
        let data = try folder()
        defer { try? FileManager.default.removeItem(at: data) }
        let settings = GenerationSettings(tripoKeyReference: reference)
        #expect(!settings.problems.isEmpty)
        #expect(throws: GenerationSettingsError.self) { try settings.write(to: data) }
        #expect(!FileManager.default.fileExists(atPath: GenerationSettings.url(dataDirectory: data).path))
    }

    @Test func standInSpendingCapsAndSettles() async throws {
        let spending = StandInSpending(capUSD: 10, spentUSD: Decimal(string: "9.50")!)
        let first = try await spending.reserve(
            estimate: Money(amount: Decimal(string: "0.30")!, currency: "USD"), service: "tripo")
        await #expect(
            throws: SpendingError.capReached(
                "This month's generations come to $9.80 of the $10.00 cap; this one would cost $0.30.")
        ) {
            _ = try await spending.reserve(
                estimate: Money(amount: Decimal(string: "0.30")!, currency: "USD"), service: "tripo")
        }
        await spending.settle(first, cost: Money(amount: Decimal(string: "0.30")!, currency: "USD"))
        #expect(try await spending.monthToDate().words == "$9.80")
        #expect(spending.settled.map(\.words) == ["$0.30"])
    }
}
