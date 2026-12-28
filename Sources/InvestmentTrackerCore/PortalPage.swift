import Foundation

/// What the portal window's bar and failure message are worked out from. No UI: the window draws these.
public enum PortalPage {
    public static let failureMessage = "Couldn't open this page. Check your connection or the portal address."

    public enum Security: Equatable { case secure, notSecure, unknown }
    public enum Back: Equatable { case none, history, hideFailure }

    /// The site's name, without the path or query (which may hold tokens).
    public static func host(_ url: URL?) -> String { url?.host() ?? "" }

    /// `secure` only when the page came over https and so did everything on it. An https page that isn't known to be
    /// wholly secure (still loading, or mixed) claims nothing.
    public static func security(_ url: URL?, onlySecureContent: Bool) -> Security {
        switch url?.scheme?.lowercased() {
        case "https": onlySecureContent ? .secure : .unknown
        case "http": .notSecure
        default: .unknown
        }
    }

    /// False for the errors that don't leave the page unopened: a load cancelled because another took its place, and
    /// one that turned into a download.
    public static func isFailure(_ error: Error) -> Bool {
        let e = error as NSError
        return !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled)
            && !(e.domain == "WebKitErrorDomain" && e.code == 102)
    }

    /// The address that failed, for trying it again.
    public static func failedURL(_ error: Error) -> URL? { (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL }

    /// What Back does. A link that never loaded leaves the page it was on underneath the message, so Back returns to it.
    public static func back(failedBeforeLoading: Bool, hasPage: Bool, canGoBack: Bool) -> Back {
        if failedBeforeLoading && hasPage { return .hideFailure }
        return canGoBack ? .history : .none
    }
}
