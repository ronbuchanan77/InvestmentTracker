import InvestmentTrackerCore
import SwiftUI
import WebKit

/// The portal window's content: a slim bar (Back, Reload, the site's name and lock, a spinner) over the web page,
/// and a message in the page's place when it can't be loaded.
struct PortalWindowView: View {
    let portal: Portal
    let webView: WKWebView

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            WebPage(webView: webView)
                .overlay { if portal.failure != nil { failureMessage } }
        }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Button { portal.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(portal.backAction == .none)
                .help("Back").accessibilityLabel("Back")
            Button { portal.reload() } label: { Image(systemName: "arrow.clockwise") }
                .help("Reload").accessibilityLabel("Reload")
            HStack(spacing: 5) {
                switch portal.security {
                case .secure: Image(systemName: "lock.fill").accessibilityLabel("Secure connection")
                case .notSecure:
                    Image(systemName: "lock.open.fill").foregroundStyle(Theme.warn).accessibilityHidden(true)
                    Text("Not secure").foregroundStyle(Theme.warn)
                case .unknown: EmptyView()
                }
                Text(portal.host).lineLimit(1).truncationMode(.head) // the end of a host is the part that says whose it is
            }
            .font(.system(size: 13))
            .frame(maxWidth: .infinity)
            ProgressView().controlSize(.small)
                .opacity(portal.isLoading ? 1 : 0)
                .accessibilityLabel("Loading").accessibilityHidden(!portal.isLoading)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.surface)
    }

    private var failureMessage: some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 34)).foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            Text(PortalPage.failureMessage).font(.system(size: 15)).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Edit Address") { portal.editAddress() }
                Button("Try Again") { portal.reload() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
    }
}

private struct WebPage: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
