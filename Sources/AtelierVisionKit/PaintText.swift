import Foundation

/// The headset's words for its paint (decision 845).
public enum PaintText {
    public static let missing = "Some finishes are missing until your Mac sends again."

    /// "Painting 2 walls and 1 rug.", "Painting 1 wall.", "Painting 1 rug."; nil when nothing is painted.
    public static func summary(walls: Int, rugs: Int) -> String? {
        func count(_ number: Int, _ noun: String) -> String? {
            number > 0 ? "\(number) \(noun)\(number == 1 ? "" : "s")" : nil
        }
        let parts = [count(walls, "wall"), count(rugs, "rug")].compactMap(\.self)
        guard !parts.isEmpty else { return nil }
        return "Painting " + parts.joined(separator: " and ") + "."
    }

    /// The line for a painted wall no real wall was found near.
    public static func notFound(_ wallID: String) -> String {
        "\(wallID): no real wall found near the plan's. Look at that wall, or choose Adjust."
    }
}
