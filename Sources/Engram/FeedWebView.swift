import AppKit
import SwiftUI
import WebKit

/// Holds the active feed article `WKWebView` so saving to Read Later / a Tome can extract
/// directly from the already-loaded page without fetching it again.
@MainActor
final class LiveFeedWebViewHolder: ObservableObject {
    weak var webView: WKWebView?
    var isEditingText = false
}

struct FeedWebView: NSViewRepresentable {
    private static let focusTrackerScript = """
    (() => {
      const isEditable = (el) => {
        if (!el) return false;
        const tag = (el.tagName || "").toUpperCase();
        if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT") return true;
        return !!el.isContentEditable;
      };
      const report = () => {
        window.webkit?.messageHandlers?.engramFocus?.postMessage(isEditable(document.activeElement));
      };
      document.addEventListener("focusin", report, true);
      document.addEventListener("focusout", () => setTimeout(report, 0), true);
    })();
    """

    let urlString: String
    let pageZoom: Double
    @ObservedObject var holder: LiveFeedWebViewHolder

    func makeCoordinator() -> Coordinator {
        Coordinator(holder: holder)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "engramFocus")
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
        controller.addUserScript(
            WKUserScript(
                source: focusTrackerScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: false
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

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "engramFocus")
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        holder.webView = webView
        if abs(webView.pageZoom - pageZoom) > 0.001 {
            webView.pageZoom = pageZoom
        }
        if context.coordinator.loadedURL != urlString, let url = URL(string: urlString) {
            context.coordinator.loadedURL = urlString
            holder.isEditingText = false
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var loadedURL: String?
        weak var holder: LiveFeedWebViewHolder?

        init(holder: LiveFeedWebViewHolder) {
            self.holder = holder
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "engramFocus", let editing = message.body as? Bool {
                Task { @MainActor in
                    holder?.isEditingText = editing
                }
            }
        }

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
