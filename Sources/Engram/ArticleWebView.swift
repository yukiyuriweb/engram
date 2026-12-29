import AppKit
import SwiftUI
import WebKit

/// Serves only the active article's `./assets/` directory via `engram-asset://<articleID>/<name>`,
/// preventing rendered HTML from reading any other file in the Vault or filesystem.
final class ArticleAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    private static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "avif"]

    var assetsDirectory: URL?
    var expectedArticleID: String?
    /// When set (for local folder Markdown browsing), allows resolving relative image subdirectories
    /// strictly within this root directory.
    var allowedRootURL: URL?

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let assetsDir = assetsDirectory
        else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        if let expectedArticleID, url.host != expectedArticleID {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }

        let ext = url.pathExtension.lowercased()
        guard Self.allowedExtensions.contains(ext) else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }

        let fileURL: URL
        if let allowedRootURL {
            let relPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !relPath.isEmpty, !relPath.split(separator: "/").contains("..") else {
                urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
                return
            }
            let rootResolved = allowedRootURL.standardizedFileURL.resolvingSymlinksInPath()
            let candidate = assetsDir.appendingPathComponent(relPath).standardizedFileURL.resolvingSymlinksInPath()
            guard candidate.path.hasPrefix(rootResolved.path + "/") else {
                urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
                return
            }
            fileURL = candidate
        } else {
            let name = url.lastPathComponent
            guard !name.isEmpty, !name.contains(".."), !name.contains("/") else {
                urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
                return
            }
            let candidate = assetsDir.appendingPathComponent(name).standardizedFileURL
            guard candidate.path.hasPrefix(assetsDir.standardizedFileURL.path + "/") else {
                urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
                return
            }
            fileURL = candidate
        }

        guard let data = try? Data(contentsOf: fileURL) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let mime = Self.mimeType(for: ext)
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": mime,
                "Content-Length": "\(data.count)",
                "Cache-Control": "no-store",
            ]
        ) else {
            urlSchemeTask.didFailWithError(URLError(.cannotDecodeRawData))
            return
        }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "avif": return "image/avif"
        default: return "application/octet-stream"
        }
    }
}

/// Serves bundled read-only library assets (KaTeX, Mermaid, highlight.js) from `Contents/Resources/<folder>/`.
final class BundledResourceSchemeHandler: NSObject, WKURLSchemeHandler {
    private let baseURL: URL?

    init(folder: String) {
        self.baseURL = Bundle.main.resourceURL?.appendingPathComponent(folder, isDirectory: true)
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let base = baseURL else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let relPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !relPath.isEmpty, !relPath.contains("..") else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }
        let fileURL = base.appendingPathComponent(relPath).standardizedFileURL
        guard fileURL.path.hasPrefix(base.standardizedFileURL.path + "/"),
              let data = try? Data(contentsOf: fileURL)
        else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let mime: String
        switch fileURL.pathExtension.lowercased() {
        case "js": mime = "text/javascript"
        case "css": mime = "text/css"
        case "woff2": mime = "font/woff2"
        default: mime = "application/octet-stream"
        }
        let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil)
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

struct ArticleWebView: NSViewRepresentable {
    let article: SavedArticleBundle
    let fontSize: Double
    let initialScroll: Double
    var localFolderRoot: URL? = nil
    let onScrollChange: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScrollChange: onScrollChange)
    }

    func makeNSView(context: Context) -> WKWebView {
        let handler = ArticleAssetSchemeHandler()
        let katexHandler = BundledResourceSchemeHandler(folder: "katex")
        let mermaidHandler = BundledResourceSchemeHandler(folder: "mermaid")
        let hljsHandler = BundledResourceSchemeHandler(folder: "hljs")
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(handler, forURLScheme: MarkdownHTMLRenderer.assetScheme)
        config.setURLSchemeHandler(katexHandler, forURLScheme: MarkdownHTMLRenderer.katexScheme)
        config.setURLSchemeHandler(mermaidHandler, forURLScheme: MarkdownHTMLRenderer.mermaidScheme)
        config.setURLSchemeHandler(hljsHandler, forURLScheme: MarkdownHTMLRenderer.hljsScheme)
        // Inject bundled JS libraries as user scripts so they execute even when an article uses
        // `baseURL: https://engram.local/` (required for YouTube embeds / Referer header).
        for (folder, file) in [
            ("katex", "katex.min.js"),
            ("mermaid", "mermaid.min.js"),
            ("hljs", "highlight.min.js"),
        ] {
            if let scriptURL = Bundle.main.resourceURL?.appendingPathComponent(folder).appendingPathComponent(file),
               let source = try? String(contentsOf: scriptURL, encoding: .utf8)
            {
                config.userContentController.addUserScript(
                    WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
                )
            }
        }
        config.userContentController.add(context.coordinator, name: "scroll")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.schemeHandler = handler
        context.coordinator.katexHandler = katexHandler
        context.coordinator.mermaidHandler = mermaidHandler
        context.coordinator.hljsHandler = hljsHandler
        return webView
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "scroll")
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onScrollChange = onScrollChange
        if let localFolderRoot {
            context.coordinator.schemeHandler?.assetsDirectory = article.folderURL
            context.coordinator.schemeHandler?.allowedRootURL = localFolderRoot
        } else {
            context.coordinator.schemeHandler?.assetsDirectory = article.assetsURL
            context.coordinator.schemeHandler?.allowedRootURL = nil
        }
        context.coordinator.schemeHandler?.expectedArticleID = article.id

        if context.coordinator.loadedArticleID != article.id || context.coordinator.loadedBody != article.body {
            context.coordinator.loadedArticleID = article.id
            context.coordinator.loadedBody = article.body
            context.coordinator.pendingScroll = initialScroll > 0.02 && initialScroll < 0.98 ? initialScroll : nil
            let linkCards: [String: LinkCardInfo]
            if localFolderRoot == nil {
                let cardsURL = article.assetsURL.appendingPathComponent("cards.json")
                linkCards = (try? Data(contentsOf: cardsURL))
                    .flatMap { try? JSONDecoder().decode([String: LinkCardInfo].self, from: $0) } ?? [:]
            } else {
                linkCards = [:]
            }
            let html = MarkdownHTMLRenderer.renderDocument(
                metadata: article.metadata,
                markdown: article.body,
                fontSize: fontSize,
                linkCards: linkCards,
                allowRelativeAssets: localFolderRoot != nil
            )
            // Only set an HTTPS baseURL when YouTube embeds are present (to supply a Referer header and
            // avoid Error 153). Using `nil` otherwise keeps custom scheme stylesheets and fonts working.
            let baseURL: URL? = html.contains("youtube-nocookie.com/embed/")
                ? URL(string: "https://engram.local/")
                : nil
            webView.loadHTMLString(html, baseURL: baseURL)
            context.coordinator.loadedFontSize = fontSize
        } else if context.coordinator.loadedFontSize != fontSize {
            context.coordinator.loadedFontSize = fontSize
            webView.evaluateJavaScript("window.__engramSetFontSize(\(Int(fontSize.rounded())))")
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var schemeHandler: ArticleAssetSchemeHandler?
        var katexHandler: BundledResourceSchemeHandler?
        var mermaidHandler: BundledResourceSchemeHandler?
        var hljsHandler: BundledResourceSchemeHandler?
        var loadedArticleID: String?
        var loadedBody: String?
        var loadedFontSize: Double?
        var pendingScroll: Double?
        var onScrollChange: (Double) -> Void

        init(onScrollChange: @escaping (Double) -> Void) {
            self.onScrollChange = onScrollChange
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let pos = pendingScroll {
                pendingScroll = nil
                webView.evaluateJavaScript("window.__engramRestoreScroll(\(pos))")
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    NSWorkspace.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "scroll", let pos = message.body as? Double else { return }
            Task { @MainActor in
                onScrollChange(pos)
            }
        }
    }
}
