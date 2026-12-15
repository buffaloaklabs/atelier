import Foundation
import Synchronization

/// A git address to check out: an `https` one, or a local repository, which only tests and nothing else use
/// (`PluginInstallSource.parse` never produces it).
public enum GitRemote: Sendable, Equatable {
    case https(URL)
    case localRepository(URL)
}

/// A checkout: a folder holding the plugin's files (no `.git`) and the commit it is at.
public struct GitCheckoutResult: Sendable, Equatable {
    public var folder: URL
    public var commit: String

    public init(folder: URL, commit: String) {
        self.folder = folder
        self.commit = commit
    }
}

/// The seam git sits behind (decision 915): `GitCheckout` in `AtelierListing` is the only live one, and every test binds
/// `StandInSourceFetcher`.
public protocol PluginSourceFetching: Sendable {
    /// Checks `remote` out into `folder`, a folder that does not exist yet, without recursing into submodules and with
    /// no `.git` left behind, and says which commit it is at.
    func fetch(_ remote: GitRemote, into folder: URL) async throws(PluginInstallError) -> GitCheckoutResult
}

/// A made-up git: each address answers with a plugin folder copied into place and a commit, and every request is
/// recorded. An address it was not given fails as a missing repository would.
public final class StandInSourceFetcher: PluginSourceFetching {
    private let answers: [String: (folder: URL, commit: String)]
    private let log = Mutex<[GitRemote]>([])

    /// `answers` maps an address's absolute string to the folder it serves and its commit.
    public init(_ answers: [String: (folder: URL, commit: String)] = [:]) {
        self.answers = answers
    }

    /// Every remote asked for, in order.
    public var requests: [GitRemote] { log.withLock { $0 } }

    public func fetch(_ remote: GitRemote, into folder: URL) async throws(PluginInstallError) -> GitCheckoutResult {
        log.withLock { $0.append(remote) }
        let key: String
        switch remote {
        case .https(let url), .localRepository(let url): key = url.absoluteString
        }
        guard let answer = answers[key] else { throw .checkoutFailed("the repository could not be found") }
        do {
            try FileManager.default.copyItem(at: answer.folder, to: folder)
            try? FileManager.default.removeItem(at: folder.appending(path: ".git"))
        } catch {
            throw .checkoutFailed("the stand-in could not copy its folder")
        }
        return GitCheckoutResult(folder: folder, commit: answer.commit)
    }
}
