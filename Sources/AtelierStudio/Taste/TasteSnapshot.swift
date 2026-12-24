import AtelierCore
import Foundation

/// What the taste log keeps of a layout: what Core measured, never the layout itself. A fit or a measure of agreement
/// reads these, so neither needs the layout's file, and both survive the layout's deletion (decision 1243).
public struct TasteSnapshot: Codable, Sendable, Equatable {
    /// The SHA-256 of the layout, without its ignored findings, as `ContractCoding.encoder` writes it, which tells one layout from another and an
    /// edited one from itself.
    public var digest: String
    /// The profile the layout's provenance names; `nil` with none.
    public var profileID: String?
    public var readings: TendencyReadings
    /// The soft score evaluated with no profile and nothing ignored, so all layouts are on one scale.
    public var plainScore: Double
    /// Each soft rule's score by its ID, evaluated the same way; a rule with nothing to judge in the layout is left out.
    public var ruleScores: [String: Double]

    public init(
        digest: String, profileID: String?, readings: TendencyReadings, plainScore: Double,
        ruleScores: [String: Double]
    ) {
        self.digest = digest
        self.profileID = profileID
        self.readings = readings
        self.plainScore = plainScore
        self.ruleScores = ruleScores
    }

    /// The digest of `layout`. Ignoring a finding leaves it as it was: that settles one finding and is no new opinion of
    /// the layout, so a rating still stands. A layout read back from its file has the digest it had when written.
    public static func digest(of layout: Layout) -> String {
        // Only a layout with ignores is stripped, since that also sets its version.
        let layout = layout.ignoredFindings == nil ? layout : layout.withoutIgnoredFindings()
        // A layout holds nothing the encoder refuses but a number that is not finite, which validation reports. Such a
        // layout has the digest of no bytes, and `make(room:layout:)` throws before it gives one.
        return SHA256Digest.hex(of: (try? ContractCoding.encoder.encode(layout)) ?? Data())
    }

    /// `layout` measured in `room`, both validated first. It runs every rule, so call it off the main actor.
    public static func make(room: Room, layout: Layout) throws(ValidationError) -> TasteSnapshot {
        let prepared = try PreparedRoom(room)
        let validated = try layout.validated(in: prepared.room)
        let report = RuleCatalog.standard.evaluate(prepared: prepared, layout: validated, mode: .scores, ignores: .none)
        var ruleScores: [String: Double] = [:]
        for summary in report.summaries where summary.severity != .hard {
            ruleScores[summary.ruleID.rawValue] = summary.score
        }
        return TasteSnapshot(
            digest: digest(of: layout), profileID: layout.provenance.profileID,
            readings: TendencyReadings.measure(validated, in: prepared), plainScore: report.softScore,
            ruleScores: ruleScores)
    }
}

/// How the log and the ratings name a house.
public enum TasteHouseKey {
    /// The first 16 hexadecimal characters of the SHA-256 of the house's name, so the log holds no house's name. A
    /// house has no ID, so a renamed one has a new key (decision 1243), to which the studio moves its ratings and its
    /// part of the log (decision 1481).
    public static func of(houseName: String) -> String {
        String(SHA256Digest.hex(of: Data(houseName.utf8)).prefix(16))
    }

    /// The key of ratings imported from an eval run, whose layouts are in no house.
    public static let evalRuns = "eval"
}
