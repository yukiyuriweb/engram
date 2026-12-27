import AppKit
import SwiftUI
import WebKit

/// Holds the active feed article `WKWebView` so saving to Read Later / a Tome can extract
/// directly from the already-loaded page without fetching it again.
@MainActor
final class LiveFeedWebViewHolder: ObservableObject {
    weak var webView: WKWebView?
}

struct FeedWebView: NSViewRepresentable {
    let urlString: String
    @ObservedObject var holder: LiveFeedWebViewHolder

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        Self.installArticleOnlyScript(on: config.userContentController)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        holder.webView = webView
        Task { @MainActor in
            await ContentBlocker.shared.apply(to: config.userContentController)
            if ContentBlocker.shared.isEnabled, webView.url != nil {
                webView.reload()
            }
        }
        return webView
    }

    static func installArticleOnlyScript(on controller: WKUserContentController) {
        controller.addUserScript(
            WKUserScript(
                source: ArticleOnly.userScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )
    }

    @MainActor
    static func toggleArticleOnly(on webView: WKWebView?) {
        ArticleOnly.isEnabled.toggle()
        guard let webView else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        installArticleOnlyScript(on: controller)
        webView.evaluateJavaScript(ArticleOnly.updateScript, in: nil, in: .defaultClient)
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        holder.webView = webView
        if context.coordinator.loadedURL != urlString, let url = URL(string: urlString) {
            context.coordinator.loadedURL = urlString
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var loadedURL: String?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            // ⌘-click opens links in the system browser.
            if navigationAction.navigationType == .linkActivated,
               navigationAction.modifierFlags.contains(.command),
               let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = action.request.url {
                NSWorkspace.shared.open(url)
            }
            return nil
        }
    }
}
