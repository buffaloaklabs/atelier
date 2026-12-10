import AtelierStudio
import Foundation
import SafariServices

/// Send to Drawing Room's native half (decision 504): takes the page the popup read and writes it to the app group's
/// `listing-queue/` through `ListingQueue.send`, then answers with the popup's sentence or the reason it could not.
/// It reads nothing else and makes no network call.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    /// The app group Drawing Room shares with the extension; `LiveListingInbox` names it too (decision 505).
    static let appGroup = "2T9N6267MP.com.buffaloak.Atelier"

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any]
        let reply: [String: String]
        if let page = message?["page"] as? String {
            reply = Self.keep(page)
        } else {
            reply = ["error": "The popup sent no page."]
        }
        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }

    /// The page written to the inbox: the popup's sentence, or why it was not.
    static func keep(_ page: String) -> [String: String] {
        guard
            let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        else { return ["error": "The extension cannot reach Drawing Room's shared folder."] }
        let inbox = container.appending(path: ListingQueue.inboxFolderName)
        do {
            let receipt = try ListingQueue.send(pageJSON: Data(page.utf8), to: inbox, now: Date())
            return ["message": receipt.message]
        } catch {
            return ["error": error.description]
        }
    }
}
