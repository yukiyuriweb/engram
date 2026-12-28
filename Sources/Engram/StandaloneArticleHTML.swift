import CryptoKit
import Foundation

/// Renders a saved article as one HTML file with every image, stylesheet, font, and script inlined,
/// so the Android app can cache it and display it offline without the `engram-*` URL schemes.
enum StandaloneArticleHTML {
    /// Bump when the generated HTML changes, so that clients discard their cached copies.
    private static let formatVersion = 1

    private static let assetSourceRegex = try! NSRegularExpression(
        pattern: "src=\"\(MarkdownHTMLRenderer.assetScheme)://[^/\"]+/([^\"]+)\""
    )
    private static let katexFontRegex = try! NSRegularExpression(
        pattern: #"src:url\((fonts/[A-Za-z0-9_-]+\.woff2)\)[^;}]*"#
    )

    /// Identifies the content of an article. Unlike `saved`, it changes when the article is re-fetched.
    static func revision(metadata: ArticleMetadata, body: String) -> String {
        let source = [metadata.title, metadata.url, metadata.author.joined(separator: ","), metadata.site ?? "", metadata.published ?? "", body]
            .joined(separator: "\u{0}")
        let digest = SHA256.hash(data: Data(source.utf8))
        return "\(formatVersion)-" + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func render(article: SavedArticleBundle, resourcesURL: URL?) -> String {
        let cardsURL = article.assetsURL.appendingPathComponent("cards.json")
        let linkCards = (try? Data(contentsOf: cardsURL))
            .flatMap { try? JSONDecoder().decode([String: LinkCardInfo].self, from: $0) } ?? [:]
        var html = MarkdownHTMLRenderer.renderDocument(
            metadata: article.metadata,
            markdown: article.body,
            linkCards: linkCards
        )

        // Only include the libraries this article uses: Mermaid alone is 2.5 MB.
        // `class="` keeps the checks from matching the document's own CSS and script.
        var head: [String] = []
        if html.contains("class=\"engram-math-") {
            head.append(katexStylesheet(resourcesURL: resourcesURL))
            head.append(script("katex/katex.min.js", resourcesURL: resourcesURL))
        }
        if html.contains("class=\"engram-mermaid\"") {
            head.append(script("mermaid/mermaid.min.js", resourcesURL: resourcesURL))
        }
        // Code blocks start a line; the `<pre>` inside a Mermaid block does not, and needs no highlighting.
        if html.contains("\n<pre>") {
            head.append(stylesheet("hljs/github.min.css", media: "(prefers-color-scheme: light)", resourcesURL: resourcesURL))
            head.append(stylesheet("hljs/github-dark.min.css", media: "(prefers-color-scheme: dark)", resourcesURL: resourcesURL))
            head.append(script("hljs/highlight.min.js", resourcesURL: resourcesURL))
        }
        head.append("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">")
        head.append("<style>@media (max-width: 600px) { body { padding: 24px 18px 72px; } .link-card-thumb { flex-basis: 110px; width: 110px; } }</style>")

        html = html.replacingFirst(
            MarkdownHTMLRenderer.contentSecurityPolicy,
            with: MarkdownHTMLRenderer.standaloneContentSecurityPolicy
        )
        html = html.replacingFirst(MarkdownHTMLRenderer.libraryStylesheetLinks, with: "")
        html = html.replacingFirst("</head>", with: head.joined(separator: "\n") + "\n</head>")
        return inlineAssets(in: html, assetsURL: article.assetsURL)
    }

    private static func inlineAssets(in html: String, assetsURL: URL) -> String {
        let assetsDir = assetsURL.standardizedFileURL.resolvingSymlinksInPath()
        return html.replacingMatches(of: assetSourceRegex) { rawName in
            let escaped = rawName.replacingOccurrences(of: "&amp;", with: "&")
            let name = escaped.removingPercentEncoding ?? escaped
            let ext = (name as NSString).pathExtension.lowercased()
            let fileURL = assetsDir.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
            guard LocalSyncServer.isSafeSegment(name),
                  LocalSyncServer.allowedAssetExtensions.contains(ext),
                  fileURL.path.hasPrefix(assetsDir.path + "/"),
                  let data = try? Data(contentsOf: fileURL)
            else { return "src=\"\"" }
            return "src=\"\(dataURI(data, mime: LocalSyncServer.mimeType(for: ext)))\""
        }
    }

    private static func katexStylesheet(resourcesURL: URL?) -> String {
        guard let folder = resourcesURL?.appendingPathComponent("katex"),
              let css = try? String(contentsOf: folder.appendingPathComponent("katex.min.css"), encoding: .utf8)
        else { return "" }
        let inlined = css.replacingMatches(of: katexFontRegex) { path in
            guard let font = try? Data(contentsOf: folder.appendingPathComponent(path)) else { return "src:local(\"\")" }
            return "src:url(\(dataURI(font, mime: "font/woff2"))) format(\"woff2\")"
        }
        return "<style>\(inlined)</style>"
    }

    private static func stylesheet(_ path: String, media: String, resourcesURL: URL?) -> String {
        guard let url = resourcesURL?.appendingPathComponent(path),
              let css = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return "<style media=\"\(media)\">\(css)</style>"
    }

    /// Uses a data URI rather than an inline body, because library code may contain `</script>` or `<!--`.
    private static func script(_ path: String, resourcesURL: URL?) -> String {
        guard let url = resourcesURL?.appendingPathComponent(path), let data = try? Data(contentsOf: url) else { return "" }
        return "<script src=\"\(dataURI(data, mime: "text/javascript;charset=utf-8"))\"></script>"
    }

    private static func dataURI(_ data: Data, mime: String) -> String {
        "data:\(mime);base64,\(data.base64EncodedString())"
    }
}

private extension String {
    func replacingFirst(_ target: String, with replacement: String) -> String {
        guard let range = range(of: target) else { return self }
        return replacingCharacters(in: range, with: replacement)
    }

    /// Replaces each match with the result of `transform`, which receives the first capture group.
    func replacingMatches(of regex: NSRegularExpression, transform: (String) -> String) -> String {
        var result = ""
        var cursor = startIndex
        for match in regex.matches(in: self, range: NSRange(startIndex..., in: self)) {
            guard let whole = Range(match.range, in: self), let group = Range(match.range(at: 1), in: self) else { continue }
            result += self[cursor..<whole.lowerBound]
            result += transform(String(self[group]))
            cursor = whole.upperBound
        }
        result += self[cursor...]
        return result
    }
}
