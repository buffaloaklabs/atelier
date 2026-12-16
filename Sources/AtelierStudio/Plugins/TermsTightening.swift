import AtelierCore
import Foundation

/// Why a tightening was refused. Each case reads as a sentence.
public enum TighteningError: Error, Sendable, Equatable, CustomStringConvertible {
    /// A day count below one; names the option.
    case belowOne(String)
    /// A request that would loosen the manifest's value; names the option, the request and the manifest's.
    case loosens(option: String, requested: String, manifest: String)

    public var description: String {
        switch self {
        case .belowOne(let option): "\(option) must be at least 1."
        case .loosens(let option, let requested, let manifest):
            "\(option) \(requested) would loosen the manifest's \(manifest): tightening only."
        }
    }
}

/// The owner's tightening of a plugin's terms as data (decision 915), the rules `atelier plugins tighten` and the
/// Catalogs pane share: terms only ever become stricter than the manifest's, and an earlier stricter tightening stays.
public enum TermsTightening {
    /// What the owner asks for. A flag set to `true` turns that permission off.
    public struct Request: Sendable, Equatable {
        public var noStore = false
        public var noPhotos = false
        public var noModels = false
        public var noShow = false
        public var refreshDays: Int?
        public var removalDays: Int?
        public var access: CatalogTerms.AutomatedAccess?
        /// Forget every tightening before applying the rest.
        public var clear = false

        public init(
            noStore: Bool = false, noPhotos: Bool = false, noModels: Bool = false, noShow: Bool = false,
            refreshDays: Int? = nil, removalDays: Int? = nil, access: CatalogTerms.AutomatedAccess? = nil,
            clear: Bool = false
        ) {
            self.noStore = noStore
            self.noPhotos = noPhotos
            self.noModels = noModels
            self.noShow = noShow
            self.refreshDays = refreshDays
            self.removalDays = removalDays
            self.access = access
            self.clear = clear
        }
    }

    /// `current` with `request` applied against `manifest`'s terms, or the first reason it may not be.
    public static func apply(
        _ request: Request, to current: TermsTightenings, manifest: PluginTerms
    ) throws(TighteningError) -> TermsTightenings {
        var tightenings = request.clear ? TermsTightenings() : current
        if request.noStore { tightenings.storeProducts = false }
        if request.noPhotos { tightenings.keepPhotos = false }
        if request.noModels { tightenings.keepModels = false }
        if request.noShow { tightenings.showInApp = false }
        try tighten(
            &tightenings.refreshDays, to: request.refreshDays, manifest: manifest.refreshDays, name: "--refresh-days")
        try tighten(
            &tightenings.removalDeadlineDays, to: request.removalDays, manifest: manifest.removalDeadlineDays,
            name: "--removal-days")
        if let wanted = request.access {
            guard rank(wanted) <= rank(manifest.automatedAccess) else {
                throw .loosens(
                    option: "--access", requested: wanted.rawValue, manifest: manifest.automatedAccess.rawValue)
            }
            if let existing = tightenings.automatedAccess, rank(existing) < rank(wanted) {
                // An earlier, stricter tightening stays.
            } else {
                tightenings.automatedAccess = wanted
            }
        }
        return tightenings
    }

    /// Sets `current` to `requested` when that is stricter than both the manifest and what is already set.
    private static func tighten(
        _ current: inout Int?, to requested: Int?, manifest: Int?, name: String
    ) throws(TighteningError) {
        guard let requested else { return }
        guard requested >= 1 else { throw .belowOne(name) }
        if let manifest, requested > manifest {
            throw .loosens(option: name, requested: "\(requested)", manifest: "\(manifest)")
        }
        current = min(current ?? requested, requested)
    }

    private static func rank(_ access: CatalogTerms.AutomatedAccess) -> Int {
        switch access {
        case .none: 0
        case .feed: 1
        case .allowed: 2
        }
    }
}
