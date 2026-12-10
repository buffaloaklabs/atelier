#if os(macOS)
    import AtelierStudio
    import Foundation

    /// Send to Drawing Room's live inbox: `listing-queue/` in the app group container Drawing Room shares with its
    /// Safari extension (decisions 501 and 502). The only code in `Sources/` that names the group or asks for its
    /// container; the extension's handler holds the other copy of the name, and no test names either
    /// (`SafariExtensionGuardTests`).
    public enum LiveListingInbox {
        /// The app group Drawing Room and Send to Drawing Room share.
        static let appGroup = "2T9N6267MP.com.buffaloak.Atelier"

        /// `listing-queue/` in the app group container, created when missing; `nil` when the app has no such group,
        /// as a build without the entitlement does.
        public static func url() -> URL? {
            guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            else { return nil }
            let inbox = container.appending(path: ListingQueue.inboxFolderName, directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            } catch {
                return nil
            }
            return inbox
        }
    }
#endif
