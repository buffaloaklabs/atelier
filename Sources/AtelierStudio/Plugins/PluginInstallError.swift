import AtelierCore
import Foundation

/// Why a plugin could not be staged, installed, verified or removed (decision 915). Every text is safe to show: it names
/// a file or an id, never a secret.
public enum PluginInstallError: Error, Sendable, Equatable, CustomStringConvertible {
    /// An install source the host will not read, with why.
    case refusedSource(String)
    case notADirectory(String)
    /// A symlink or other special file, which a plugin folder may not hold.
    case notAPlainFile(String)
    /// A path that leaves the plugin's folder or names something the host will not copy.
    case escapes(String)
    case tooManyFiles(limit: Int)
    case tooLarge(limitBytes: Int)
    case missingManifest
    case invalidManifest(PluginManifestError)
    /// The manifest has an error the host's rules refuse; each finding is shown.
    case invalid([ManifestFinding])
    case invalidID(String)
    case idTaken(String)
    case notInstalled(String)
    /// An installed folder with no trust record, which the host will not run.
    case untrusted(String)
    /// The copy's bytes differ from what the owner accepted, so it will not run until accepted again.
    case changedSinceTrusted(String)
    case newerTrustVersion(Int)
    case unreadable(path: String, reason: String)
    case unwritable(path: String, reason: String)
    /// The source's git checkout failed, with why (never a prompt, never a secret).
    case checkoutFailed(String)
    /// A program plugin cannot be installed because the sandbox is not available here (decision 960).
    case sandboxUnavailable(String)
    /// An update's source holds another plugin (decision 990).
    case differentID(installed: String, found: String)
    /// The plugin's trust record changed between the update's question and its acceptance, other than a tightening
    /// (decision 993).
    case changedDuringUpdate(String)
    /// The trust record could not be written after the swap, nor the copies swapped back: the old accepted copy is
    /// left at `oldCopy` (decision 993).
    case updateInterrupted(String, oldCopy: String, reason: String)
    /// A run or an update of the plugin is under way (decision 993).
    case busy(String)
    /// The plugin's tightenings changed while the owner was asked about another (decision 1005).
    case tighteningsChanged(String)

    public var description: String {
        switch self {
        case .refusedSource(let why): "The plugin source is refused: \(why)"
        case .notADirectory(let path): "\(path) is not a folder."
        case .notAPlainFile(let path):
            "\(path) is a link or a special file; a plugin folder holds plain files and folders only."
        case .escapes(let path): "\(path) leaves the plugin's folder or is not an ordinary name."
        case .tooManyFiles(let limit): "The plugin holds more than \(limit) files."
        case .tooLarge(let limit): "The plugin is larger than \(limit / (1024 * 1024)) MiB."
        case .missingManifest: "The plugin has no plugin.json."
        case .invalidManifest(let error): "plugin.json does not read: \(error)"
        case .invalid(let findings):
            "plugin.json is refused: "
                + findings.filter { $0.severity == .error }.map(\.description).joined(separator: "; ")
        case .invalidID(let id): "\(id) is not a plugin id."
        case .idTaken(let id): "A plugin with the id \(id) is installed; remove it first."
        case .notInstalled(let id): "No plugin \(id) is installed."
        case .untrusted(let id): "The plugin \(id) has no trust record; install it again."
        case .changedSinceTrusted(let id):
            "The plugin \(id) changed since you accepted it, so it will not run. Update it from its source with "
                + "`atelier plugins update \(id)`, or remove it and install it again."
        case .newerTrustVersion(let version):
            "The trust file holds version \(version), written by a newer Drawing Room; update this one to read it."
        case .unreadable(let path, let reason): "\(path) could not be read: \(reason)"
        case .unwritable(let path, let reason): "\(path) could not be written: \(reason)"
        case .checkoutFailed(let why): "The plugin could not be fetched: \(why)"
        case .changedDuringUpdate(let id):
            "The plugin \(id) changed while you were asked (another update, or its record was rewritten); nothing was "
                + "updated. Run `atelier plugins update \(id)` again."
        case .updateInterrupted(let id, let oldCopy, let reason):
            "The update of \(id) could not be recorded or undone (\(reason)), so the plugin will not run until "
                + "`atelier plugins update \(id)` is run again, which does not need the old copy. The copy you "
                + "accepted before is left at \(oldCopy) for now; Drawing Room deletes it an hour from now."
        case .tighteningsChanged(let id):
            "The terms of \(id) were tightened again while you were asked, so nothing was changed or deleted; try again."
        case .busy(let id):
            "A run or an update of the plugin \(id) is under way; try again when it ends."
        case .differentID(let installed, let found):
            "The source holds the plugin \(found), not \(installed); an update keeps the plugin's id."
        case .sandboxUnavailable(let why):
            "This is a program plugin, and the sandbox it must run in is not available, so it is not installed: \(why)"
        }
    }
}
