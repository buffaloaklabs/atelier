import AtelierCore
import Foundation

/// The model the app judges pieces' styles with, as the owner chose it once in Settings or the piece sheet (decision
/// 1069): a registry name in the app's own defaults under `pieceStyleJudgeModel`, kept on this Mac. Until one is chosen
/// nothing judges a piece on its own: judging on add waits for the choice, and Judge Style asks for it first, since
/// every call spends the owner's subscription.
public struct PieceStyleJudgeSetting: @unchecked Sendable {
    public static let key = "pieceStyleJudgeModel"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The chosen model when it is one of `available`; `nil` when none was chosen or the choice is no longer offered.
    public func chosenModel(among available: [String]) -> String? {
        guard let name = defaults.string(forKey: Self.key), available.contains(name) else { return nil }
        return name
    }

    /// The name stored, offered or not.
    public var storedModel: String? { defaults.string(forKey: Self.key) }

    public func choose(_ name: String) {
        defaults.set(name, forKey: Self.key)
    }

    public func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
