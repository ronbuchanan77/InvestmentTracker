import Foundation
import Testing
@testable import InvestmentTrackerCore

private func url(_ s: String) -> URL { URL(string: s)! }
private func error(_ domain: String, _ code: Int, _ info: [String: Any] = [:]) -> Error {
    NSError(domain: domain, code: code, userInfo: info)
}

@Test func portalBarShowsTheHostOnly() {
    #expect(PortalPage.host(url("https://online.mybank.com/sign-in?token=abc#x")) == "online.mybank.com")
    #expect(PortalPage.host(url("about:blank")) == "")
    #expect(PortalPage.host(nil) == "")
}

@Test func portalLockIsOnlyForAWhollySecurePage() {
    #expect(PortalPage.security(url("https://mybank.com"), onlySecureContent: true) == .secure)
    #expect(PortalPage.security(url("https://mybank.com"), onlySecureContent: false) == .unknown) // still loading, or mixed
    #expect(PortalPage.security(url("http://mybank.com"), onlySecureContent: false) == .notSecure)
    #expect(PortalPage.security(nil, onlySecureContent: true) == .unknown)
}

@Test func portalOfflineAndBadAddressesAreFailures() {
    for code in [NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorTimedOut,
                 NSURLErrorServerCertificateUntrusted] {
        #expect(PortalPage.isFailure(error(NSURLErrorDomain, code)))
    }
}

@Test func portalInterruptedLoadsAreNotFailures() {
    #expect(!PortalPage.isFailure(error(NSURLErrorDomain, NSURLErrorCancelled))) // another page took over
    #expect(!PortalPage.isFailure(error("WebKitErrorDomain", 102))) // turned into a download
}

@Test func portalFailureRemembersTheAddressToRetry() {
    let e = error(NSURLErrorDomain, NSURLErrorNotConnectedToInternet, [NSURLErrorFailingURLErrorKey: url("https://mybank.com/a")])
    #expect(PortalPage.failedURL(e) == url("https://mybank.com/a"))
    #expect(PortalPage.failedURL(error(NSURLErrorDomain, NSURLErrorTimedOut)) == nil)
}

@Test func portalBackReturnsToWhatWasThere() {
    // A link that never loaded: the page it was on is still there underneath the message.
    #expect(PortalPage.back(failedBeforeLoading: true, hasPage: true, canGoBack: false) == .hideFailure)
    #expect(PortalPage.back(failedBeforeLoading: true, hasPage: false, canGoBack: false) == .none) // the first page
    #expect(PortalPage.back(failedBeforeLoading: false, hasPage: true, canGoBack: true) == .history)
    #expect(PortalPage.back(failedBeforeLoading: false, hasPage: true, canGoBack: false) == .none)
}
