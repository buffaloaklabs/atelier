/// A critic's answers, as JSON a `ScriptedLanguageModel` returns: reviews and choices for `CritiqueLoop`'s tests and the
/// studio's.
public enum ScriptedCritiqueAnswers {
    /// A review that keeps the candidate as it is.
    public static let keep = #"{"keep": true, "rationale": "It works as it is.", "revisions": []}"#

    /// A review proposing `revisions`, each a JSON object.
    public static func revise(_ revisions: String..., rationale: String = "Revise it.") -> String {
        #"{"keep": false, "rationale": "\#(rationale)", "revisions": [\#(revisions.joined(separator: ", "))]}"#
    }

    public static func move(_ itemID: String, _ x: Double, _ z: Double) -> String {
        #"{"operation": "move", "itemID": "\#(itemID)", "x": \#(x), "z": \#(z)}"#
    }

    public static func rotate(_ itemID: String, _ yaw: Double) -> String {
        #"{"operation": "rotate", "itemID": "\#(itemID)", "yawDegrees": \#(yaw)}"#
    }

    public static func remove(_ itemID: String) -> String {
        #"{"operation": "remove", "itemID": "\#(itemID)"}"#
    }

    /// Read only by a critic that may add (`CritiqueLoop.addPlacer`).
    public static func add(_ kind: String, zone zoneID: String) -> String {
        #"{"operation": "add", "kind": "\#(kind)", "zoneID": "\#(zoneID)"}"#
    }

    public static func choose(_ id: String, rationale: String = "Balanced.") -> String {
        #"{"candidateID": "\#(id)", "rationale": "\#(rationale)"}"#
    }
}
