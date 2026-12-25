import AtelierCore
import Foundation

/// The model the app judges pieces' styles with, as the owner chose it once in Settings or the piece sheet (decision
/// 1069): a registry name in the app's own defaults under `pieceStyleJudgeModel`, kept on this Mac. Until one is chosen
/// nothing judges a piece on its own: judging on add waits for the choice, and Judge Style asks for it first, since
/// every call spends the owner's subscription.
public struct PieceStyleJudgeSetting: @unchecked Sendable {
    public static let key = "pieceStyleJudgeModel"

    private let defaults: UserDefaults?

    /// The setting in `defaults`; `nil` holds no choice and keeps none, so a launch from the command line or a test
    /// that names no suite never judges on its own (decision 1076).
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    /// No defaults: never a choice.
    public static let none = PieceStyleJudgeSetting(defaults: nil)

    /// Whether a choice made here is kept.
    public var keepsChoice: Bool { defaults != nil }

    /// The chosen model when it is one of `available`; `nil` when none was chosen or the choice is not offered, such as
    /// a model that cannot read images (decision 1073).
    public func chosenModel(among available: [String]) -> String? {
        guard let name = storedModel, available.contains(name) else { return nil }
        return name
    }

    /// The name stored, offered or not.
    public var storedModel: String? { defaults?.string(forKey: Self.key) }

    /// Why the stored choice judges nothing, a sentence, when it is not one of `available`; `nil` otherwise.
    public func unusableChoice(among available: [String]) -> String? {
        guard let name = storedModel, !available.contains(name) else { return nil }
        return "\(ModelNameText.readable(name)) cannot judge a style from a photo, so nothing is judged until another "
            + "model is chosen."
    }

    public func choose(_ name: String) {
        defaults?.set(name, forKey: Self.key)
    }

    public func clear() {
        defaults?.removeObject(forKey: Self.key)
    }
}
