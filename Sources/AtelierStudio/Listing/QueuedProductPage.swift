import AtelierCore
import Foundation

/// A page Send to Drawing Room captured in Safari, waiting to be imported (decision 501): the `ProductPage` the shared
/// reading script returned, wrapped with its own ID, when it was sent and a version. Written as
/// `listing-queue/<id>.json` in the app group's container by the extension, and moved into `catalog/queue/` by the
/// app, through `ContractCoding`. It is not a Core contract and has no generated schema; a newer `schemaVersion` is
/// refused.
public struct QueuedProductPage: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = 1
    /// The largest queue file read or written: 8 MiB.
    public static let maximumBytes: Int64 = 8 * 1024 * 1024

    public var schemaVersion: Int
    public var id: UUID
    public var sentAt: Date
    public var page: ProductPage

    public init(id: UUID = UUID(), sentAt: Date, page: ProductPage) {
        self.schemaVersion = QueuedProductPage.currentSchemaVersion
        self.id = id
        self.sentAt = sentAt
        self.page = page
    }

    /// The file name it is kept under: the lowercased UUID and `.json`.
    public var fileName: String { QueuedProductPage.fileName(for: id) }

    static func fileName(for id: UUID) -> String { "\(id.uuidString.lowercased()).json" }

    /// The name a person reads: the parsed product's name, else the page's title, else its site.
    public var displayName: String {
        if let name = ListingParser.parse(page).name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let title = page.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? ProductPage.site(of: page.finalURL) : title
    }

    /// `page.finalURL` as a URL when it is `http` or `https` with a host; else `nil`.
    public var pageURL: URL? { QueuedProductPage.webURL(page.finalURL) }

    static func webURL(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }

    /// The product's name, or `nil` when the page is a refusal or shows no product: the test `ListingJob.read` makes.
    var productName: String? {
        guard page.refusal == nil else { return nil }
        let listing = ListingParser.parse(page)
        guard listing.name != nil || !listing.identifiers.isEmpty else { return nil }
        return displayName
    }

    /// "Sent today", "Sent yesterday", "Sent 3 days ago": whole calendar days in `calendar` (decision 506).
    public func sentText(now: Date, calendar: Calendar = .current) -> String {
        QueuedProductPage.sentText(sentAt: sentAt, now: now, calendar: calendar)
    }

    static func sentText(sentAt: Date, now: Date, calendar: Calendar) -> String {
        let days =
            calendar.dateComponents([.day], from: calendar.startOfDay(for: sentAt), to: calendar.startOfDay(for: now))
            .day ?? 0
        switch days {
        case ...0: return "Sent today"
        case 1: return "Sent yesterday"
        default: return "Sent \(days) days ago"
        }
    }
}
