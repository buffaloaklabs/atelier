import Foundation

/// Why a wallpaper's, tile's or floor's page could not be read for its tile (decision 1189).
public enum SurfacePageError: Error, Sendable, Equatable, CustomStringConvertible {
    case notAWebAddress
    case load(PageLoadError)

    public var description: String {
        switch self {
        case .notAWebAddress:
            "Paste a wallpaper's, tile's or floor's page, a web address starting http:// or https://."
        case .load(let error): error.description
        }
    }
}
