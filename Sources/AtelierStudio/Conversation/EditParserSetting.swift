import Foundation

/// The model the owner chose, once in Settings, to read a request the on-device model could not (decision 1212): a
/// registry name in the app's own defaults under `editParserModel`, kept on this Mac, as `PieceStyleJudgeSetting` keeps
/// the style judge's (decision 1069). No model is chosen for the owner, since each call spends their subscription.
public struct EditParserSetting: @unchecked Sendable {
    public static let key = "editParserModel"

    private let defaults: UserDefaults?

    /// The setting in `defaults`; `nil` holds no choice and keeps none, for a test or a launch from the command line.
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    /// No defaults: never a choice.
    public static let none = EditParserSetting(defaults: nil)

    /// The chosen model when it is one of `available`; `nil` when none was chosen or the choice is not offered.
    public func chosenModel(among available: [String]) -> String? {
        guard let name = defaults?.string(forKey: Self.key), available.contains(name) else { return nil }
        return name
    }

    public func choose(_ name: String) {
        defaults?.set(name, forKey: Self.key)
    }

    public func clear() {
        defaults?.removeObject(forKey: Self.key)
    }
}
