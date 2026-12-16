import Foundation

/// What the sidebar shows of one waiting product (decision 509): its name, site and when it was sent, worked out once
/// when its file is read, so drawing a row never parses a page. The page itself is read only when the product opens.
public struct WaitingListing: Sendable, Equatable, Identifiable {
    public var id: UUID
    /// `QueuedProductPage.displayName`: the parsed product's name, else the page's title, else its site.
    public var name: String
    /// The page's host without `www.`.
    public var site: String
    public var sentAt: Date
    /// The page's address, `http` or `https` with a host.
    public var pageURL: URL
    /// The page's address without its fragment: one waiting product is kept per address (decision 512).
    public var address: String
    /// `catalog/queue/<id>.json`.
    public var file: URL
    /// What became of the page for a catalog plugin that reads its site's pages: "Added to …'s catalog.", or why not;
    /// `nil` when no plugin reads them (decision 999).
    public var catalogNote: String?

    public init(_ queued: QueuedProductPage, pageURL: URL, file: URL) {
        self.id = queued.id
        self.name = queued.displayName
        self.site = ProductPage.site(of: queued.page.finalURL)
        self.sentAt = queued.sentAt
        self.pageURL = pageURL
        self.address = WaitingListing.address(of: pageURL)
        self.file = file
    }

    /// `url` without its fragment, the key two sends of one page share.
    public static func address(of url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.fragment = nil
        return components.string ?? url.absoluteString
    }

    /// "Sent today", "Sent yesterday", "Sent 3 days ago" (decision 506).
    public func sentText(now: Date, calendar: Calendar = .current) -> String {
        QueuedProductPage.sentText(sentAt: sentAt, now: now, calendar: calendar)
    }

    /// Whether `self` was sent after `other`: the later `sentAt`, and on a tie the larger ID, so the order is total.
    func isNewer(than other: WaitingListing) -> Bool {
        sentAt != other.sentAt ? sentAt > other.sentAt : id.uuidString > other.id.uuidString
    }
}
