import Foundation

/// The model that reads photo instructions, as Settings > Generation chose it (decision 1333): a registry name in the
/// app's own defaults under `photoInstructionModel`, kept on this Mac, or `offValue` for Off. Until the owner picks one,
/// the first model that can see is used, since the spec fills the box with a model's suggestion when one is offered;
/// Off is remembered, and then only the template fills the box.
public struct PhotoInstructionSetting: @unchecked Sendable {
    public static let key = "photoInstructionModel"
    /// The stored value that means Off: "off", which no registry name is.
    public static let offValue = "off"

    private let defaults: UserDefaults?

    /// The setting in `defaults`; `nil` holds no choice, keeps none and chooses no model, so a launch from the
    /// command line or a test that names no suite never calls a model on its own (as decision 1076 holds for styles).
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    /// No defaults: never a model.
    public static let none = PhotoInstructionSetting(defaults: nil)

    /// Whether a choice made here is kept; `false` for `none`, whose picker would keep nothing.
    public var keepsChoice: Bool { defaults != nil }

    /// The model to read with: `nil` with no defaults, when Off, when the stored choice is not one of `available`, or
    /// when `available` is empty; else the stored choice, or the first of `available` when none was stored.
    public func chosenModel(among available: [String]) -> String? {
        guard defaults != nil, !isOff else { return nil }
        guard let name = storedModel else { return available.first }
        return available.contains(name) ? name : nil
    }

    /// The name stored, offered or not; `offValue` when Off.
    public var storedModel: String? { defaults?.string(forKey: Self.key) }

    /// Whether the owner turned it Off.
    public var isOff: Bool { storedModel == Self.offValue }

    /// Why the stored choice reads nothing, a sentence, when it is a model not among `available`; `nil` otherwise.
    public func unusableChoice(among available: [String]) -> String? {
        guard let name = storedModel, name != Self.offValue, !available.contains(name) else { return nil }
        return "\(ModelNameText.readable(name)) cannot read a photo, so no instruction is suggested until another "
            + "model is chosen."
    }

    public func choose(_ name: String) {
        defaults?.set(name, forKey: Self.key)
    }

    /// Off: remembered, so no model reads an instruction until one is chosen again.
    public func turnOff() {
        defaults?.set(Self.offValue, forKey: Self.key)
    }

    /// Forgets the choice, so the first model that can see is used again.
    public func clear() {
        defaults?.removeObject(forKey: Self.key)
    }
}
