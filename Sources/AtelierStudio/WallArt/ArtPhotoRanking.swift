import Foundation

/// A page's photos of wall art ranked best first (decision 1196): the photo the art fills alone, cut cleanly from a
/// plain wall, first.
public enum ArtPhotoRanking {
    /// Best first. The order: a found rectangle before `.alreadyTheArt` before any other whole image; then a crop
    /// whose aspect agrees with the page's width and height (`ArtAspect`); then the larger `fill`; then page order.
    /// With no width or height every aspect agrees.
    public static func order(_ candidates: [ArtCandidate], width: Double?, height: Double?) -> [ArtCandidate] {
        func tier(_ candidate: ArtCandidate) -> Int {
            switch candidate.finding.whole {
            case nil: 0
            case .alreadyTheArt: 1
            case .noPlainMargin, .faintEdge, .tooSmall: 2
            }
        }
        func aspectRank(_ candidate: ArtCandidate) -> Int {
            let crop = candidate.finding.crop
            let disagrees = ArtAspect.disagrees(
                pixelWidth: crop.width, pixelHeight: crop.height, quarterTurns: 0, width: width, height: height)
            return disagrees ? 1 : 0
        }
        let keyed = candidates.map { (candidate: $0, tier: tier($0), aspect: aspectRank($0)) }
        return keyed.sorted { a, b in
            if a.tier != b.tier { return a.tier < b.tier }
            if a.aspect != b.aspect { return a.aspect < b.aspect }
            if a.candidate.finding.fill != b.candidate.finding.fill {
                return a.candidate.finding.fill > b.candidate.finding.fill
            }
            return a.candidate.pageIndex < b.candidate.pageIndex
        }.map(\.candidate)
    }
}
