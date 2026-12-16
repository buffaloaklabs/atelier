import AtelierCore
import Foundation

extension CatalogTerms.AutomatedAccess {
    /// 0 for `none`, the most restrictive, to 2 for `allowed`.
    fileprivate var permissiveness: Int {
        switch self {
        case .none: 0
        case .feed: 1
        case .allowed: 2
        }
    }
}

extension SuggestionSourceTerms {
    /// The terms a catalog file's header states, with the version they carry (decisions 910 and 912).
    public init(_ catalog: CatalogTerms, termsVersion: String) {
        self.init(
            mayStoreProducts: catalog.mayStoreProducts, mayKeepPhotos: catalog.mayKeepPhotos,
            mayShowInApp: catalog.mayShowInApp, refreshDays: catalog.refreshDays,
            mayKeepModels: catalog.mayKeepModels, removalDeadlineDays: catalog.removalDeadlineDays,
            automatedAccess: catalog.automatedAccess, attribution: catalog.attribution, termsVersion: termsVersion)
    }

    /// Field by field, the more restrictive of these terms and `other`: false beats true, the smaller refresh and
    /// removal days win (`nil` is unlimited), `none` beats `feed` beats `allowed`, a non-nil attribution beats `nil`.
    /// Symmetric: where both name an attribution or a version, the lesser attribution and the greater version win.
    public func stricter(than other: SuggestionSourceTerms) -> SuggestionSourceTerms {
        func smaller(_ a: Int?, _ b: Int?) -> Int? {
            switch (a, b) {
            case (let a?, let b?): min(a, b)
            case (let a?, nil): a
            case (nil, let b?): b
            case (nil, nil): nil
            }
        }
        func pick(_ a: String?, _ b: String?, _ choose: (String, String) -> String) -> String? {
            switch (a, b) {
            case (let a?, let b?): choose(a, b)
            case (let a?, nil): a
            case (nil, let b?): b
            case (nil, nil): nil
            }
        }
        return SuggestionSourceTerms(
            mayStoreProducts: mayStoreProducts && other.mayStoreProducts,
            mayKeepPhotos: mayKeepPhotos && other.mayKeepPhotos,
            mayShowInApp: mayShowInApp && other.mayShowInApp,
            refreshDays: smaller(refreshDays, other.refreshDays),
            mayKeepModels: mayKeepModels && other.mayKeepModels,
            removalDeadlineDays: smaller(removalDeadlineDays, other.removalDeadlineDays),
            automatedAccess: automatedAccess.permissiveness <= other.automatedAccess.permissiveness
                ? automatedAccess : other.automatedAccess,
            attribution: pick(attribution, other.attribution) { min($0, $1) },
            termsVersion: pick(termsVersion, other.termsVersion) { max($0, $1) })
    }

    /// Whether the studio may show this source: shown in the app. A source that requires attribution is shown with its
    /// credit (decision 951, amending 913, which hid it until the studio displayed one).
    public var showableInStudio: Bool { mayShowInApp }
}
