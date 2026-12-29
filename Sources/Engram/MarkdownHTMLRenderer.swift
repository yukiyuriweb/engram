import Foundation

/// Converts saved Markdown articles into self-contained, sanitized HTML for `WKWebView`.
/// Raw HTML tags (including `<script>` and event handlers) and `javascript:` URLs are escaped or stripped.
/// Only YouTube and X/Twitter standalone URLs are upgraded to safe embeds.
enum MarkdownHTMLRenderer {
    static let assetScheme = "engram-asset"
    static let katexScheme = "engram-katex"
    static let mermaidScheme = "engram-mermaid"
    static let hljsScheme = "engram-hljs"

    static let contentSecurityPolicy = "default-src 'none'; img-src \(assetScheme): https: http: data:; style-src 'unsafe-inline' \(katexScheme): \(hljsScheme):; font-src \(katexScheme):; script-src 'unsafe-inline' \(katexScheme): \(mermaidScheme): \(hljsScheme): https://platform.twitter.com; frame-src https://www.youtube-nocookie.com https://platform.twitter.com; connect-src 'none';"
    /// Policy for `StandaloneArticleHTML`, where bundled libraries and images are data URIs.
    static let standaloneContentSecurityPolicy = "default-src 'none'; img-src https: http: data:; style-src 'unsafe-inline'; font-src data:; script-src 'unsafe-inline' data: https://platform.twitter.com; frame-src https://www.youtube-nocookie.com https://platform.twitter.com; connect-src 'none';"
    static let libraryStylesheetLinks = """
        <link rel="stylesheet" href="\(katexScheme)://bundle/katex.min.css">
        <link rel="stylesheet" href="\(hljsScheme)://bundle/github.min.css" media="(prefers-color-scheme: light)">
        <link rel="stylesheet" href="\(hljsScheme)://bundle/github-dark.min.css" media="(prefers-color-scheme: dark)">
        """

    private static let youtubeRegex = try! NSRegularExpression(
        pattern: #"^https?://(?:(?:www\.)?youtube\.com/watch\?[^\s]*v=([A-Za-z0-9_-]{6,})|youtu\.be/([A-Za-z0-9_-]{6,}))(?:[^\s]*)$"#,
        options: [.caseInsensitive]
    )
    private static let tweetRegex = try! NSRegularExpression(
        pattern: #"^https?://(?:www\.|mobile\.)?(?:twitter|x)\.com/([^/\s]+)/status/(\d+)(?:[^\s]*)$"#,
        options: [.caseInsensitive]
    )
    private static let tweetAttributionLinkRegex = try! NSRegularExpression(
        pattern: #"\[[^\]]+\]\((https?://(?:www\.|mobile\.)?(?:twitter|x)\.com/[^/\s]+/status/\d+[^)\s]*)\)\s*$"#,
        options: [.caseInsensitive]
    )

    static func renderDocument(
        metadata: ArticleMetadata,
        markdown: String,
        fontSize: Double = 16,
        linkCards: [String: LinkCardInfo] = [:],
        allowRelativeAssets: Bool = false
    ) -> String {
        let bodyHTML = renderBody(
            markdown,
            articleID: metadata.id,
            linkCards: linkCards,
            allowRelativeAssets: allowRelativeAssets
        )
        let titleHTML = escapeHTML(metadata.title.isEmpty ? metadata.url : metadata.title)
        let metaParts = buildMetaParts(metadata)
        let metaHTML = metaParts.isEmpty ? "" : "<div class=\"article-meta\">\(metaParts.joined(separator: " · "))</div>"
        let clampedFont = Int(min(28, max(12, fontSize.rounded())))

        return """
        <!DOCTYPE html>
        <html lang="ja">
        <head>
        <meta charset="utf-8">
        <meta name="color-scheme" content="light dark">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <title>\(titleHTML)</title>
        \(libraryStylesheetLinks)
        <style>
        :root {
          --font-size: \(clampedFont)px;
          --text: #1c1c1e;
          --muted: #6e6e73;
          --bg: #ffffff;
          --surface: #f5f5f7;
          --border: #e5e5ea;
          --accent: #0a66c2;
          --note-bg: #eef5fc;
          --note-border: #3b82f6;
          --warn-bg: #fff5eb;
          --warn-border: #f59e0b;
          --code-bg: #f4f4f6;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --text: #f2f2f7;
            --muted: #98989d;
            --bg: #1c1c1e;
            --surface: #2c2c2e;
            --border: #3a3a3c;
            --accent: #64a8ff;
            --note-bg: #1c2a3a;
            --note-border: #60a5fa;
            --warn-bg: #362a18;
            --warn-border: #fbbf24;
            --code-bg: #252528;
          }
        }
        * { box-sizing: border-box; }
        body {
          margin: 0;
          padding: 40px 28px 96px;
          background: var(--bg);
          color: var(--text);
          font-family: -apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", sans-serif;
          font-size: var(--font-size);
          line-height: 1.85;
          -webkit-font-smoothing: antialiased;
        }
        main {
          max-width: 740px;
          margin: 0 auto;
        }
        .article-header {
          margin-bottom: 32px;
          padding-bottom: 20px;
          border-bottom: 1px solid var(--border);
        }
        .article-title {
          margin: 0 0 10px;
          font-size: 1.65em;
          line-height: 1.38;
          font-weight: 700;
          letter-spacing: -0.01em;
        }
        .article-meta {
          font-size: 0.85em;
          color: var(--muted);
        }
        h1, h2, h3, h4, h5, h6 {
          line-height: 1.4;
          font-weight: 700;
          margin: 2em 0 0.7em;
        }
        h1 { font-size: 1.55em; }
        h2 { font-size: 1.32em; padding-bottom: 0.25em; border-bottom: 1px solid var(--border); }
        h3 { font-size: 1.15em; }
        p { margin: 1.15em 0; overflow-wrap: break-word; }
        a { color: var(--accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        img {
          max-width: 100%;
          height: auto;
          display: block;
          margin: 1.4em auto;
          border-radius: 6px;
        }
        pre {
          background: var(--code-bg);
          border: 1px solid var(--border);
          border-radius: 8px;
          padding: 14px 16px;
          overflow-x: auto;
          white-space: pre;
          font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
          font-size: 0.84em;
          line-height: 1.6;
          position: relative;
        }
        pre .code-lang {
          display: block;
          font-size: 0.78em;
          color: var(--muted);
          margin-bottom: 8px;
          user-select: none;
        }
        pre code.hljs {
          background: transparent;
          padding: 0;
        }
        code {
          font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
          font-size: 0.88em;
          background: var(--code-bg);
          padding: 0.15em 0.35em;
          border-radius: 4px;
        }
        pre code {
          background: none;
          padding: 0;
          font-size: 1em;
        }
        blockquote {
          margin: 1.3em 0;
          padding: 0.4em 0 0.4em 16px;
          border-left: 3px solid var(--border);
          color: var(--muted);
        }
        blockquote.callout-note {
          background: var(--note-bg);
          border-left: 4px solid var(--note-border);
          color: var(--text);
          padding: 12px 16px;
          border-radius: 6px;
        }
        blockquote.callout-warning {
          background: var(--warn-bg);
          border-left: 4px solid var(--warn-border);
          color: var(--text);
          padding: 12px 16px;
          border-radius: 6px;
        }
        table {
          width: 100%;
          border-collapse: collapse;
          margin: 1.4em 0;
          font-size: 0.9em;
          line-height: 1.55;
        }
        th, td {
          border: 1px solid var(--border);
          padding: 8px 10px;
          text-align: left;
          vertical-align: top;
          overflow-wrap: anywhere;
        }
        th { background: var(--surface); font-weight: 600; }
        ul, ol { padding-left: 1.5em; margin: 1em 0; }
        li { margin: 0.35em 0; }
        hr { border: none; border-top: 1px solid var(--border); margin: 2em 0; }
        .embed-youtube {
          position: relative;
          width: 100%;
          aspect-ratio: 16 / 9;
          margin: 1.4em 0;
          border-radius: 8px;
          overflow: hidden;
          background: var(--surface);
        }
        .embed-youtube iframe {
          width: 100%;
          height: 100%;
          border: 0;
        }
        .tweet-fallback {
          margin: 1.4em 0;
          padding: 14px 16px;
          background: var(--surface);
          border: 1px solid var(--border);
          border-radius: 10px;
        }
        .tweet-fallback .tweet-link {
          display: inline-block;
          margin-top: 8px;
          font-size: 0.85em;
        }
        a.link-card {
          display: flex;
          flex-direction: row;
          align-items: stretch;
          gap: 14px;
          margin: 1.25em 0;
          background: var(--surface);
          border: 1px solid var(--border);
          border-radius: 10px;
          overflow: hidden;
          color: var(--text);
          text-decoration: none;
          transition: border-color 0.15s ease;
        }
        a.link-card:hover {
          border-color: var(--accent);
          text-decoration: none;
        }
        .link-card-body {
          flex: 1 1 auto;
          min-width: 0;
          display: flex;
          flex-direction: column;
          justify-content: center;
          gap: 4px;
          padding: 12px 16px;
        }
        .link-card-title {
          font-size: 0.95em;
          font-weight: 600;
          line-height: 1.45;
          color: var(--text);
          display: -webkit-box;
          -webkit-line-clamp: 2;
          -webkit-box-orient: vertical;
          overflow: hidden;
        }
        .link-card-desc {
          font-size: 0.8em;
          line-height: 1.45;
          color: var(--muted);
          display: -webkit-box;
          -webkit-line-clamp: 2;
          -webkit-box-orient: vertical;
          overflow: hidden;
        }
        .link-card-host {
          font-size: 0.78em;
          color: var(--muted);
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
        }
        .link-card-thumb {
          flex: 0 0 180px;
          width: 180px;
          min-height: 104px;
          margin: 0;
          border-radius: 0;
          object-fit: cover;
          display: block;
          background: var(--border);
        }
        .engram-math-display {
          display: block;
          overflow-x: auto;
          padding: 8px 0;
          margin: 1.2em 0;
          text-align: center;
        }
        .engram-mermaid {
          display: flex;
          justify-content: center;
          overflow-x: auto;
          padding: 16px;
          margin: 1.4em 0;
          background: var(--surface);
          border: 1px solid var(--border);
          border-radius: 8px;
        }
        .engram-mermaid svg {
          max-width: 100%;
          height: auto;
        }
        </style>
        </head>
        <body>
        <main>
        <header class="article-header">
          <h1 class="article-title">\(titleHTML)</h1>
          \(metaHTML)
        </header>
        <article class="article-body">
        \(bodyHTML)
        </article>
        </main>
        <script>
        (() => {
          let deepest = 0;
          let timer = null;
          const send = () => {
            const h = document.documentElement.scrollHeight;
            if (!h) return;
            const pos = Math.min(1, Math.max(0, (window.scrollY + window.innerHeight) / h));
            if (Math.abs(pos - deepest) >= 0.02 || (pos >= 0.98 && deepest < 0.98)) {
              deepest = Math.max(deepest, pos);
              window.webkit?.messageHandlers?.scroll?.postMessage(deepest);
            }
          };
          window.addEventListener("scroll", () => {
            clearTimeout(timer);
            timer = setTimeout(send, 150);
          }, { passive: true });
          window.__engramSetFontSize = (px) => {
            document.documentElement.style.setProperty("--font-size", px + "px");
          };
          window.__engramRestoreScroll = (pos) => {
            const h = document.documentElement.scrollHeight;
            const y = Math.max(0, h * pos - window.innerHeight);
            window.scrollTo(0, y);
            deepest = pos;
          };
          if (typeof window.katex !== "undefined") {
            for (const el of document.querySelectorAll(".engram-math-display")) {
              const tex = el.getAttribute("data-tex") || "";
              try {
                window.katex.render(tex, el, { displayMode: true, throwOnError: false });
              } catch {
                el.textContent = tex;
              }
            }
            for (const el of document.querySelectorAll(".engram-math-inline")) {
              const tex = el.getAttribute("data-tex") || "";
              try {
                window.katex.render(tex, el, { displayMode: false, throwOnError: false });
              } catch {
                el.textContent = tex;
              }
            }
          }
          if (typeof window.mermaid !== "undefined") {
            const isDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
            window.mermaid.initialize({
              startOnLoad: false,
              securityLevel: "strict",
              theme: isDark ? "dark" : "default"
            });
            const blocks = document.querySelectorAll(".engram-mermaid");
            blocks.forEach((el, idx) => {
              const source = el.getAttribute("data-mermaid") || el.textContent || "";
              window.mermaid.render("engram-mermaid-svg-" + idx, source)
                .then(({ svg }) => { el.innerHTML = svg; })
                .catch(() => { el.textContent = source; });
            });
          }
          if (typeof window.hljs !== "undefined") {
            for (const el of document.querySelectorAll("pre code")) {
              try { window.hljs.highlightElement(el); } catch {}
            }
          }
          if (document.querySelector("blockquote.twitter-tweet")) {
            const s = document.createElement("script");
            s.src = "https://platform.twitter.com/widgets.js";
            s.async = true;
            s.charset = "utf-8";
            document.body.appendChild(s);
          }
        })();
        </script>
        </body>
        </html>
        """
    }

    static func renderBody(
        _ markdown: String,
        articleID: String = "article",
        linkCards: [String: LinkCardInfo] = [:],
        allowRelativeAssets: Bool = false
    ) -> String {
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var html: [String] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block
            if let fence = parseOpeningFence(line) {
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if isClosingFence(lines[i], char: fence.char, minCount: fence.count) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                let langLower = fence.lang.lowercased()
                if langLower == "math" || langLower == "latex" || langLower == "tex" {
                    let tex = codeLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    let attr = escapeHTML(tex)
                    html.append("<div class=\"engram-math-display\" data-tex=\"\(attr)\">$$\(attr)$$</div>")
                    continue
                }
                let rawCode = codeLines.joined(separator: "\n")
                if langLower == "mermaid" || (langLower.isEmpty && isMermaidSource(rawCode)) {
                    let attr = escapeHTML(rawCode)
                    html.append("<div class=\"engram-mermaid\" data-mermaid=\"\(attr)\"><pre><code>\(attr)</code></pre></div>")
                    continue
                }
                let langBadge = fence.lang.isEmpty ? "" : "<span class=\"code-lang\">\(escapeHTML(fence.lang))</span>"
                let langClass = fence.lang.isEmpty ? "" : " class=\"language-\(escapeHTML(fence.lang))\""
                let codeEscaped = escapeHTML(rawCode)
                html.append("<pre>\(langBadge)<code\(langClass)>\(codeEscaped)</code></pre>")
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                html.append("<hr>")
                i += 1
                continue
            }

            // Display math block: $$...$$ (single-line or multi-line)
            if trimmed.hasPrefix("$$") {
                if trimmed.count >= 4, trimmed.hasSuffix("$$") {
                    let inner = String(trimmed.dropFirst(2).dropLast(2))
                    let tex = normalizeTex(inner)
                    html.append("<div class=\"engram-math-display\" data-tex=\"\(escapeHTML(tex))\">$$\(escapeHTML(tex))$$</div>")
                    i += 1
                    continue
                }
                var mathLines: [String] = [String(trimmed.dropFirst(2))]
                i += 1
                while i < lines.count {
                    let mt = lines[i].trimmingCharacters(in: .whitespaces)
                    if let endRange = mt.range(of: "$$") {
                        mathLines.append(String(mt[..<endRange.lowerBound]))
                        i += 1
                        break
                    }
                    mathLines.append(lines[i])
                    i += 1
                }
                let tex = normalizeTex(mathLines.joined(separator: "\n"))
                html.append("<div class=\"engram-math-display\" data-tex=\"\(escapeHTML(tex))\">$$\(escapeHTML(tex))$$</div>")
                continue
            }

            // Display math block: \[...\] (single-line or multi-line)
            if trimmed.hasPrefix("\\[") {
                if trimmed.count >= 4, trimmed.hasSuffix("\\]") {
                    let inner = String(trimmed.dropFirst(2).dropLast(2))
                    let tex = normalizeTex(inner)
                    html.append("<div class=\"engram-math-display\" data-tex=\"\(escapeHTML(tex))\">$$\(escapeHTML(tex))$$</div>")
                    i += 1
                    continue
                }
                var mathLines: [String] = [String(trimmed.dropFirst(2))]
                var foundClose = false
                var j = i + 1
                while j < lines.count {
                    let mt = lines[j].trimmingCharacters(in: .whitespaces)
                    if let endRange = mt.range(of: "\\]") {
                        mathLines.append(String(mt[..<endRange.lowerBound]))
                        j += 1
                        foundClose = true
                        break
                    }
                    mathLines.append(lines[j])
                    j += 1
                }
                if foundClose {
                    i = j
                    let tex = normalizeTex(mathLines.joined(separator: "\n"))
                    html.append("<div class=\"engram-math-display\" data-tex=\"\(escapeHTML(tex))\">$$\(escapeHTML(tex))$$</div>")
                    continue
                }
            }

            // ATX Heading
            if let (level, text) = parseHeading(trimmed) {
                html.append("<h\(level)>\(renderInline(text, articleID: articleID, allowRelativeAssets: allowRelativeAssets))</h\(level)>")
                i += 1
                continue
            }

            // Standalone Markdown link line (`[Title](https://...)`) rendered as a quiet link card.
            if let card = renderStandaloneLinkCard(trimmed, articleID: articleID, linkCards: linkCards) {
                html.append(card)
                i += 1
                continue
            }

            // Standalone YouTube / Tweet URL
            if let embed = renderStandaloneEmbed(trimmed, fallbackLines: [], articleID: articleID) {
                html.append(embed)
                i += 1
                continue
            }

            // Blockquote (including callouts and tweet fallback quotes)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    var inner = String(qt.dropFirst())
                    if inner.hasPrefix(" ") { inner.removeFirst() }
                    quoteLines.append(inner)
                    i += 1
                }
                html.append(renderBlockquote(quoteLines, articleID: articleID))
                continue
            }

            // Markdown table
            if i + 1 < lines.count, line.contains("|"), isTableSeparator(lines[i + 1]) {
                let headerCells = parseTableRow(line)
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    bodyRows.append(parseTableRow(lines[i]))
                    i += 1
                }
                var t = "<table><thead><tr>"
                t += headerCells.map { "<th>\(renderInline($0, articleID: articleID, allowRelativeAssets: allowRelativeAssets))</th>" }.joined()
                t += "</tr></thead><tbody>"
                for row in bodyRows {
                    t += "<tr>" + row.map { "<td>\(renderInline($0, articleID: articleID, allowRelativeAssets: allowRelativeAssets))</td>" }.joined() + "</tr>"
                }
                t += "</tbody></table>"
                html.append(t)
                continue
            }

            // Unordered list
            if isUnorderedListItem(trimmed) {
                var items: [String] = []
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard isUnorderedListItem(lt) else { break }
                    items.append(String(lt.dropFirst(2)))
                    i += 1
                }
                html.append("<ul>" + items.map { "<li>\(renderInline($0, articleID: articleID, allowRelativeAssets: allowRelativeAssets))</li>" }.joined() + "</ul>")
                continue
            }

            // Ordered list
            if let first = parseOrderedListItem(trimmed) {
                var items: [String] = [first]
                i += 1
                while i < lines.count, let next = parseOrderedListItem(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append(next)
                    i += 1
                }
                html.append("<ol>" + items.map { "<li>\(renderInline($0, articleID: articleID, allowRelativeAssets: allowRelativeAssets))</li>" }.joined() + "</ol>")
                continue
            }

            // Paragraph
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let nextTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty || nextTrimmed.hasPrefix("#") || nextTrimmed.hasPrefix(">")
                    || parseOpeningFence(lines[i]) != nil || isUnorderedListItem(nextTrimmed)
                    || parseOrderedListItem(nextTrimmed) != nil
                    || renderStandaloneLinkCard(nextTrimmed, articleID: articleID, linkCards: linkCards) != nil
                    || renderStandaloneEmbed(nextTrimmed, fallbackLines: [], articleID: articleID) != nil {
                    break
                }
                paraLines.append(nextTrimmed)
                i += 1
            }
            html.append("<p>\(paraLines.map { renderInline($0, articleID: articleID, allowRelativeAssets: allowRelativeAssets) }.joined(separator: "<br>"))</p>")
        }

        return html.joined(separator: "\n")
    }

    private static func renderBlockquote(_ quoteLines: [String], articleID: String) -> String {
        guard let first = quoteLines.first?.trimmingCharacters(in: .whitespaces) else {
            return "<blockquote></blockquote>"
        }

        if first.hasPrefix("[!NOTE]") || first.hasPrefix("[!TIP]") || first.hasPrefix("[!IMPORTANT]") {
            let body = quoteLines.dropFirst().map { renderInline($0, articleID: articleID) }.joined(separator: "<br>")
            return "<blockquote class=\"callout-note\">\(body)</blockquote>"
        }
        if first.hasPrefix("[!WARNING]") || first.hasPrefix("[!CAUTION]") {
            let body = quoteLines.dropFirst().map { renderInline($0, articleID: articleID) }.joined(separator: "<br>")
            return "<blockquote class=\"callout-warning\">\(body)</blockquote>"
        }

        // Check if the final non-empty line is a standalone tweet URL or an attribution link to a tweet status.
        var trimmedQuoteLines = quoteLines
        while let last = trimmedQuoteLines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            trimmedQuoteLines.removeLast()
        }
        if let last = trimmedQuoteLines.last?.trimmingCharacters(in: .whitespaces) {
            if let embed = renderStandaloneEmbed(last, fallbackLines: Array(trimmedQuoteLines.dropLast()), articleID: articleID) {
                return embed
            }
            let lastRange = NSRange(last.startIndex..., in: last)
            if let match = tweetAttributionLinkRegex.firstMatch(in: last, range: lastRange),
               let urlRange = Range(match.range(at: 1), in: last),
               sanitizeURL(String(last[urlRange])) != nil {
                let bodyHTML = trimmedQuoteLines
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .map { $0.isEmpty ? "" : renderInline($0, articleID: articleID) }
                    .joined(separator: "<br>")
                return """
                <div class="tweet-fallback">
                  <blockquote class="twitter-tweet" style="border:none;margin:0;padding:0;color:inherit;">
                    <p style="margin:0;">\(bodyHTML)</p>
                  </blockquote>
                </div>
                """
            }
        }

        let body = quoteLines.map { renderInline($0, articleID: articleID) }.joined(separator: "<br>")
        return "<blockquote>\(body)</blockquote>"
    }

    private static let standaloneLinkRegex = try! NSRegularExpression(
        pattern: #"^\[([^\]]+)\]\((https?://[^)\s]+)\)$"#
    )

    private static func renderStandaloneLinkCard(
        _ trimmed: String,
        articleID: String,
        linkCards: [String: LinkCardInfo]
    ) -> String? {
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = standaloneLinkRegex.firstMatch(in: trimmed, range: range),
              match.range.length == range.length,
              let labelRange = Range(match.range(at: 1), in: trimmed),
              let urlRange = Range(match.range(at: 2), in: trimmed)
        else { return nil }

        let rawLabel = String(trimmed[labelRange])
            .replacingOccurrences(of: "\\_", with: "_")
            .replacingOccurrences(of: "\\*", with: "*")
            .replacingOccurrences(of: "\\[", with: "[")
            .replacingOccurrences(of: "\\]", with: "]")
        let rawURL = String(trimmed[urlRange])
        guard let safeURL = sanitizeURL(rawURL),
              let host = URL(string: safeURL)?.host
        else { return nil }

        let info = linkCards[rawURL] ?? linkCards[safeURL]
        let displayTitle = (info?.title.isEmpty == false && (rawLabel == rawURL || rawLabel == "YouTube"))
            ? info!.title
            : rawLabel
        let displayHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let descHTML = (info?.description?.isEmpty == false)
            ? "<span class=\"link-card-desc\">\(escapeHTML(info!.description!))</span>"
            : ""
        let thumbHTML: String
        if let imageFile = info?.imageFile, !imageFile.isEmpty {
            let src = "\(assetScheme)://\(articleID)/\(imageFile)"
            thumbHTML = "<img class=\"link-card-thumb\" src=\"\(escapeHTML(src))\" alt=\"\" loading=\"lazy\">"
        } else {
            thumbHTML = ""
        }
        return """
        <a class="link-card" href="\(escapeHTML(safeURL))">
          <span class="link-card-body">
            <span class="link-card-title">\(escapeHTML(displayTitle))</span>
            \(descHTML)
            <span class="link-card-host">\(escapeHTML(displayHost))</span>
          </span>
          \(thumbHTML)
        </a>
        """
    }

    private static func renderStandaloneEmbed(_ trimmed: String, fallbackLines: [String], articleID: String) -> String? {
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if let yt = youtubeRegex.firstMatch(in: trimmed, range: range), yt.range.length == range.length {
            let idRange = yt.range(at: 1).location != NSNotFound ? yt.range(at: 1) : yt.range(at: 2)
            if let r = Range(idRange, in: trimmed) {
                let videoID = String(trimmed[r])
                return """
                <div class="embed-youtube">
                  <iframe src="https://www.youtube-nocookie.com/embed/\(escapeHTML(videoID))" referrerpolicy="strict-origin-when-cross-origin" allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share" allowfullscreen loading="lazy"></iframe>
                </div>
                """
            }
        }
        if let tw = tweetRegex.firstMatch(in: trimmed, range: range), tw.range.length == range.length {
            let quoteHTML = fallbackLines
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { renderInline($0, articleID: articleID) }
                .joined(separator: "<br>")
            let safeURL = sanitizeURL(trimmed) ?? ""
            let escapedURL = escapeHTML(safeURL)
            return """
            <div class="tweet-fallback">
              <blockquote class="twitter-tweet" style="border:none;margin:0;padding:0;color:inherit;">
                \(quoteHTML.isEmpty ? "" : "<p style=\"margin:0;\">\(quoteHTML)</p>")
                <a class="tweet-link" href="\(escapedURL)">\(escapedURL)</a>
              </blockquote>
            </div>
            """
        }
        return nil
    }

    /// Escapes raw HTML first, then converts safe Markdown inline syntax.
    static func renderInline(_ raw: String, articleID: String = "article", allowRelativeAssets: Bool = false) -> String {
        var result = escapeHTML(raw)

        // Inline code: protect contents so other patterns do not touch code spans.
        var codePlaceholders: [String] = []
        result = replaceRegex(in: result, pattern: #"`([^`]+)`"#) { groups in
            let token = "\u{0000}CODE\(codePlaceholders.count)\u{0000}"
            codePlaceholders.append("<code>\(groups[1])</code>")
            return token
        }

        // Inline math: $...$ (linear scan to avoid regex backtracking, protected before emphasis parsing).
        var mathPlaceholders: [String] = []
        result = extractInlineMath(in: result, into: &mathPlaceholders)

        // Images: ![alt](src)
        result = replaceRegex(in: result, pattern: #"!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)"#) { groups in
            let alt = groups[1]
            let src = unescapeHTMLAttribute(groups[2])
            let resolved = resolveImageURL(src, articleID: articleID, allowRelativeAssets: allowRelativeAssets)
            guard !resolved.isEmpty else { return alt }
            return "<img src=\"\(escapeHTML(resolved))\" alt=\"\(alt)\" loading=\"lazy\">"
        }

        // Links: [label](url)
        result = replaceRegex(in: result, pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#) { groups in
            let label = groups[1]
            let hrefRaw = unescapeHTMLAttribute(groups[2])
            guard let safe = sanitizeURL(hrefRaw) else { return label }
            return "<a href=\"\(escapeHTML(safe))\">\(label)</a>"
        }

        // Bold / Italic / Strikethrough
        result = replaceRegex(in: result, pattern: #"\*\*(.+?)\*\*"#) { "<strong>\($0[1])</strong>" }
        result = replaceRegex(in: result, pattern: #"~~(.+?)~~"#) { "<del>\($0[1])</del>" }
        result = replaceRegex(in: result, pattern: #"(?<!\*)\*([^*]+)\*(?!\*)"#) { "<em>\($0[1])</em>" }

        // Restore harmless `<br>` line breaks (commonly used inside Markdown table cells).
        result = replaceRegex(in: result, pattern: #"(?i)&lt;br\s*/?&gt;"#) { _ in "<br>" }

        // Unescape Markdown backslash escapes in prose/link labels (code and math are already protected).
        result = result.replacingOccurrences(of: "\\_", with: "_")
        result = result.replacingOccurrences(of: "\\*", with: "*")

        for (index, mathHTML) in mathPlaceholders.enumerated() {
            result = result.replacingOccurrences(of: "\u{0000}MATH\(index)\u{0000}", with: mathHTML)
        }
        for (index, codeHTML) in codePlaceholders.enumerated() {
            result = result.replacingOccurrences(of: "\u{0000}CODE\(index)\u{0000}", with: codeHTML)
        }
        return result
    }

    /// Normalizes double-escaped TeX produced by Defuddle/Turndown (e.g. `\\Omega`, `\_`, `\[`, `\]`).
    static func normalizeTex(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Convert Markdown-escaped punctuation inside math back to raw TeX.
        s = s.replacingOccurrences(of: "\\_", with: "_")
        s = s.replacingOccurrences(of: "\\*", with: "*")
        s = s.replacingOccurrences(of: "\\[", with: "[")
        s = s.replacingOccurrences(of: "\\]", with: "]")
        s = s.replacingOccurrences(of: "\\{", with: "{")
        s = s.replacingOccurrences(of: "\\}", with: "}")
        // Convert double-escaped TeX commands (`\\omega` -> `\omega`) while keeping matrix/aligned
        // line breaks (`\\` followed by whitespace, newline, or `&`).
        s = replaceRegex(in: s, pattern: #"\\\\([A-Za-z])"#) { "\\\($0[1])" }
        // Defuddle/Turndown collapses `\\ &=` or `\\ =` into `\=` inside multi-line math.
        if s.contains("\\begin{aligned}") || s.contains("\\begin{align") {
            s = s.replacingOccurrences(of: "\\=", with: "\\\\ &=")
        } else {
            s = s.replacingOccurrences(of: "\\=", with: "=")
        }
        return s
    }

    private static func extractInlineMath(in input: String, into placeholders: inout [String]) -> String {
        var output = ""
        output.reserveCapacity(input.count)
        var i = input.startIndex
        let end = input.endIndex

        while i < end {
            // Inline math: \(...\)
            if input[i] == "\\" {
                let next = input.index(after: i)
                if next < end, input[next] == "(" {
                    let contentStart = input.index(after: next)
                    if let closeRange = input[contentStart...].range(of: "\\)") {
                        let escapedInner = String(input[contentStart..<closeRange.lowerBound])
                        let rawInner = escapedInner
                            .replacingOccurrences(of: "&lt;", with: "<")
                            .replacingOccurrences(of: "&gt;", with: ">")
                            .replacingOccurrences(of: "&amp;", with: "&")
                            .replacingOccurrences(of: "&quot;", with: "\"")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !rawInner.isEmpty {
                            let normalized = normalizeTex(rawInner)
                            let attr = escapeHTML(normalized)
                            let token = "\u{0000}MATH\(placeholders.count)\u{0000}"
                            placeholders.append("<span class=\"engram-math-inline\" data-tex=\"\(attr)\">$\(attr)$</span>")
                            output.append(token)
                            i = closeRange.upperBound
                            continue
                        }
                    }
                }
            }
            if input[i] == "$" {
                let contentStart = input.index(after: i)
                guard contentStart < end, !input[contentStart].isWhitespace, input[contentStart] != "$" else {
                    output.append("$")
                    i = contentStart
                    continue
                }
                var j = contentStart
                var foundClose: String.Index?
                while j < end {
                    let ch = input[j]
                    if ch == "\\" {
                        let next = input.index(after: j)
                        j = next < end ? input.index(after: next) : end
                        continue
                    }
                    if ch == "$" {
                        let prev = input.index(before: j)
                        if !input[prev].isWhitespace {
                            foundClose = j
                        }
                        break
                    }
                    j = input.index(after: j)
                }
                if let close = foundClose {
                    let escapedInner = String(input[contentStart..<close])
                    let rawInner = escapedInner
                        .replacingOccurrences(of: "&lt;", with: "<")
                        .replacingOccurrences(of: "&gt;", with: ">")
                        .replacingOccurrences(of: "&amp;", with: "&")
                        .replacingOccurrences(of: "&quot;", with: "\"")
                    let afterClose = input.index(after: close)
                    let next = afterClose < end ? input[afterClose] : nil
                    if !InlineMathRule.isPlainCurrency(rawInner, followedBy: next) {
                        let normalized = normalizeTex(rawInner)
                        let attr = escapeHTML(normalized)
                        let token = "\u{0000}MATH\(placeholders.count)\u{0000}"
                        placeholders.append("<span class=\"engram-math-inline\" data-tex=\"\(attr)\">$\(attr)$</span>")
                        output.append(token)
                        i = input.index(after: close)
                        continue
                    }
                }
            }
            output.append(input[i])
            i = input.index(after: i)
        }
        return output
    }

    private static func resolveImageURL(_ raw: String, articleID: String, allowRelativeAssets: Bool = false) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if allowRelativeAssets {
            // For local folder Markdown files, `assetsDirectory` is the Markdown file's parent directory,
            // so relative paths (including `assets/...`) must keep their full path intact.
            if !trimmed.isEmpty,
               !trimmed.contains("://"),
               !trimmed.hasPrefix("//"),
               !trimmed.hasPrefix("/"),
               !trimmed.hasPrefix("data:"),
               !trimmed.hasPrefix("#")
            {
                let cleaned = trimmed.hasPrefix("./") ? String(trimmed.dropFirst(2)) : trimmed
                return "\(assetScheme)://\(articleID)/\(cleaned)"
            }
            return sanitizeURL(trimmed) ?? ""
        }
        if trimmed.hasPrefix("./assets/") {
            let fileName = String(trimmed.dropFirst("./assets/".count))
            return "\(assetScheme)://\(articleID)/\(fileName)"
        }
        if trimmed.hasPrefix("assets/") {
            let fileName = String(trimmed.dropFirst("assets/".count))
            return "\(assetScheme)://\(articleID)/\(fileName)"
        }
        return sanitizeURL(trimmed) ?? ""
    }

    static func sanitizeURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        return url.absoluteString
    }

    private static func buildMetaParts(_ metadata: ArticleMetadata) -> [String] {
        var parts: [String] = []
        if !metadata.author.isEmpty {
            parts.append(escapeHTML(metadata.author.joined(separator: ", ")))
        }
        if let site = metadata.site, !site.isEmpty {
            parts.append(escapeHTML(site))
        }
        if let published = metadata.published, !published.isEmpty {
            parts.append(escapeHTML(published))
        }
        return parts
    }

    private static func escapeHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescapeHTMLAttribute(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
    }

    private static func replaceRegex(in input: String, pattern: String, transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let nsString = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsString.length))
        guard !matches.isEmpty else { return input }
        var output = input
        for match in matches.reversed() {
            var groups: [String] = []
            for g in 0..<match.numberOfRanges {
                let r = match.range(at: g)
                groups.append(r.location != NSNotFound ? nsString.substring(with: r) : "")
            }
            if let swiftRange = Range(match.range, in: output) {
                output.replaceSubrange(swiftRange, with: transform(groups))
            }
        }
        return output
    }

    private static func parseOpeningFence(_ line: String) -> (char: Character, count: Int, lang: String)? {
        let trimmed = line.drop(while: { $0 == " " })
        let run = trimmed.prefix(while: { $0 == "`" || $0 == "~" })
        guard run.count >= 3, let ch = run.first, run.allSatisfy({ $0 == ch }) else { return nil }
        let lang = trimmed.dropFirst(run.count).trimmingCharacters(in: .whitespaces)
        return (ch, run.count, lang)
    }

    private static func isClosingFence(_ line: String, char: Character, minCount: Int) -> Bool {
        let trimmed = line.drop(while: { $0 == " " })
        let run = trimmed.prefix(while: { $0 == char })
        guard run.count >= minCount else { return false }
        return trimmed.dropFirst(run.count).allSatisfy(\.isWhitespace)
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        let hashes = trimmed.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = trimmed.dropFirst(hashes.count)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        return (hashes.count, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.contains("|") else { return false }
        let inner = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "| "))
        return !inner.isEmpty && inner.split(separator: "|").allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            return c.count >= 3 && c.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    /// Splits a Markdown table row on unescaped `|` characters, preserving `\|` inside cells (e.g. math norms).
    static func parseTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }

        var cells: [String] = []
        var current = ""
        var i = s.startIndex
        let end = s.endIndex
        while i < end {
            let ch = s[i]
            if ch == "\\" {
                let next = s.index(after: i)
                if next < end && s[next] == "|" {
                    current.append("|")
                    i = s.index(after: next)
                    continue
                }
            }
            if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            i = s.index(after: i)
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func isMermaidSource(_ code: String) -> Bool {
        let firstLine = code.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? ""
        let prefixes = [
            "flowchart ", "flowchart\t", "graph ", "graph\t",
            "sequenceDiagram", "stateDiagram", "classDiagram",
            "erDiagram", "gantt", "pie", "gitGraph",
            "mindmap", "timeline", "xychart-beta",
        ]
        return prefixes.contains { firstLine.hasPrefix($0) }
    }

    private static func isUnorderedListItem(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ")
    }

    private static func parseOrderedListItem(_ trimmed: String) -> String? {
        let digits = trimmed.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard rest.hasPrefix(". ") else { return nil }
        return String(rest.dropFirst(2))
    }
}
