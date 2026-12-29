import Foundation

/// A plugin's plain setting as typed (decision 916): the check `atelier plugins set` and the Catalogs pane share.
public enum PluginSettingEntry {
    /// `value` when it is not empty and holds no line break or control character, which no URL or header may carry.
    public static func checkedPlain(_ value: String, key: String) throws(PluginSettingsError) -> String {
        guard !value.isEmpty else { throw .missing(key) }
        guard !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw .invalidValue(key)
        }
        return value
    }

    /// What Save and Return write for a plain setting's field: the text typed, empty to clear the setting, or `nil`,
    /// nothing to write, when nothing was typed or it reads as what is saved (decision 1977).
    public static func plainToSave(typed: String?, saved: String?) -> String? {
        guard let typed, typed != saved ?? "" else { return nil }
        return typed
    }
}
