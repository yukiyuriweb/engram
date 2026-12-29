import Foundation
import WebKit

struct ExtractedArticleResult: Sendable {
    let title: String
    let author: [String]
    let site: String?
    let published: String?
    let url: String
    let markdown: String
    let sourceCounts: StructureCounts
}

/// Extracts article content and DOM structure counts from a `WKWebView` using `defuddle.full.js`.
/// Downloads images into `./assets/` and compares pre-/post-conversion structures to detect missing content.
@MainActor
final class ArticleExtractor: NSObject, WKNavigationDelegate {
    private static let timeoutSeconds: TimeInterval = 30
    private static var cachedDefuddleScript: String?

    private var hiddenWebView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var timeoutWorkItem: DispatchWorkItem?

    enum ExtractionError: LocalizedError {
        case invalidURL
        case missingBundle
        case timeout
        case empty

        var errorDescription: String? {
            switch self {
            case .invalidURL: return String(localized: "Invalid URL.")
            case .missingBundle: return String(localized: "Defuddle script was not found in the app bundle.")
            case .timeout: return String(localized: "Timed out while loading the article.")
            case .empty: return String(localized: "Couldn’t extract the article.")
            }
        }
    }

    /// Loads `url` in an offscreen `WKWebView` (30s timeout), extracts Markdown + DOM structure counts,
    /// downloads images, and returns ready-to-save metadata, body, and asset bytes.
    func fetchAndConvert(
        url rawURL: String,
        existingID: String? = nil,
        savedAt: Date = Date(),
        liveWebView: WKWebView? = nil
    ) async throws -> (metadata: ArticleMetadata, body: String, assets: [(fileName: String, data: Data)]) {
        guard let normalized = URLNormalizer.normalize(rawURL),
              let url = URL(string: normalized)
        else { throw ExtractionError.invalidURL }

        let id = existingID ?? URLNormalizer.deterministicID(for: normalized)

        let extracted: ExtractedArticleResult
        if let liveWebView,
           !liveWebView.isLoading,
           let loadedURL = liveWebView.url,
           URLNormalizer.normalize(loadedURL.absoluteString) == normalized {
            extracted = try await Self.extract(from: liveWebView)
        } else {
            extracted = try await loadAndExtract(url: url)
        }
        let normalizedEmbeds = Self.rewriteYouTubeImageSyntax(in: extracted.markdown)
        let downloaded = await Self.downloadAndRewriteImages(in: normalizedEmbeds, referer: url)
        let cardResult = await Self.resolveBareURLLinkCards(in: downloaded.markdown)
        let titledMarkdown = cardResult.markdown
        var allAssets = downloaded.assets
        allAssets.append(contentsOf: cardResult.assets)
        let sourceCounts = extracted.sourceCounts
        let missing = await Task.detached(priority: .utility) {
            let mdCounts = MarkdownStructureInspector.inspect(titledMarkdown)
            return StructureCounts.compare(
                source: sourceCounts,
                markdown: mdCounts,
                failedImageCount: downloaded.failedCount
            )
        }.value
        let status: ConversionStatus = missing.isEmpty ? .ok : .partial

        let host = URL(string: extracted.url)?.host ?? url.host
        let site = (extracted.site?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? host

        let metadata = ArticleMetadata(
            id: id,
            title: extracted.title.trimmingCharacters(in: .whitespacesAndNewlines),
            url: extracted.url.isEmpty ? rawURL : extracted.url,
            author: extracted.author,
            site: site,
            published: extracted.published.flatMap(Self.normalizePublishedDate),
            saved: savedAt,
            conversion: status,
            missing: missing
        )
        return (metadata, titledMarkdown, allAssets)
    }

    /// Builds a minimal failed metadata record when fetching fails on initial save.
    static func makeFailedRecord(url rawURL: String, error: Error, savedAt: Date = Date()) -> (ArticleMetadata, String) {
        let normalized = URLNormalizer.normalize(rawURL) ?? rawURL
        let id = URLNormalizer.deterministicID(for: normalized)
        let host = URL(string: rawURL)?.host
        let metadata = ArticleMetadata(
            id: id,
            title: "",
            url: rawURL,
            author: [],
            site: host,
            published: nil,
            saved: savedAt,
            conversion: .failed,
            missing: [error.localizedDescription]
        )
        return (metadata, "")
    }

    private func loadAndExtract(url: URL) async throws -> ExtractedArticleResult {
        let webView = makeHiddenWebView()
        await ContentBlocker.shared.apply(to: webView.configuration.userContentController)
        hiddenWebView = webView
        defer {
            cancelPendingLoad()
            webView.stopLoading()
            webView.navigationDelegate = nil
            hiddenWebView = nil
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.loadContinuation = continuation
            let timeout = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.finishLoad(with: .failure(ExtractionError.timeout))
                }
            }
            self.timeoutWorkItem = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeoutSeconds, execute: timeout)
            webView.load(URLRequest(url: url, timeoutInterval: Self.timeoutSeconds))
        }

        return try await Self.extract(from: webView)
    }

    /// Extracts Markdown and pre-conversion DOM structure counts from an already-loaded `WKWebView`.
    static func extract(from webView: WKWebView) async throws -> ExtractedArticleResult {
        let defuddleJS = try loadDefuddleScript()
        let loaded = try await webView.evaluateJavaScript(
            "typeof globalThis.Defuddle === 'function'",
            in: nil,
            contentWorld: .defaultClient
        ) as? Bool
        if loaded != true {
            _ = try await webView.evaluateJavaScript(defuddleJS, in: nil, contentWorld: .defaultClient)
        }

        let raw = try await webView.callAsyncJavaScript(
            extractScript,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let jsonString = raw as? String, let data = jsonString.data(using: .utf8) else {
            throw ExtractionError.empty
        }
        let payload = try JSONDecoder().decode(RawExtractionPayload.self, from: data)
        let authors = parseAuthors(payload.author)
        let counts = StructureCounts(
            headings: payload.counts.headings,
            codeBlocks: payload.counts.codeBlocks,
            codeContents: payload.counts.codeContents,
            images: payload.counts.images,
            tables: payload.counts.tables,
            math: payload.counts.math,
            embeds: payload.counts.embeds
        )
        return ExtractedArticleResult(
            title: payload.title,
            author: authors,
            site: payload.site.isEmpty ? nil : payload.site,
            published: payload.published.isEmpty ? nil : payload.published,
            url: payload.url,
            markdown: payload.content,
            sourceCounts: counts
        )
    }

    private struct RawExtractionPayload: Decodable {
        struct RawCounts: Decodable {
            let headings: Int
            let codeBlocks: Int
            let codeContents: [String]
            let images: Int
            let tables: Int
            let math: Int
            let embeds: Int
        }

        let title: String
        let author: String
        let published: String
        let site: String
        let url: String
        let content: String
        let counts: RawCounts
    }

    nonisolated static let extractScript = """
        // Replace Zenn / Qiita embeds that point at a page (link cards, posts on X, GitHub files, ...) with
        // plain Markdown links using their `data-content` URL.
        const restoredIframes = [];
        const tweetLinks = [];
        for (const iframe of document.querySelectorAll("iframe[src*='embed.zenn.studio/']:not([src*='embed.zenn.studio/html']), iframe[src*='qiita.com/embed-contents/']")) {
          const encoded = iframe.getAttribute("data-content") || "";
          let targetURL = "";
          try { targetURL = decodeURIComponent(encoded).trim(); } catch {}
          if (!/^https?:\\/\\/\\S+$/i.test(targetURL)) continue;
          // Drop share-tracking parameters so the URL is recognized as a standalone post.
          const status = targetURL.match(/^https?:\\/\\/(?:www\\.|mobile\\.)?(?:twitter|x)\\.com\\/([^\\/?#]+)\\/status\\/(\\d+)/i);
          if (status) targetURL = `https://x.com/${status[1]}/status/${status[2]}`;
          const link = document.createElement("a");
          link.href = targetURL;
          link.textContent = targetURL;
          const p = document.createElement("p");
          p.appendChild(link);
          iframe.before(p);
          iframe.style.display = "none";
          restoredIframes.push({ placeholder: p, iframe });
          if (status) tweetLinks.push({ el: p, url: targetURL });
        }

        // Keep the text of Zenn's custom HTML embeds (e.g. small charts), one line per block.
        for (const iframe of document.querySelectorAll("iframe[src*='embed.zenn.studio/html']")) {
          let source = "";
          try { source = decodeURIComponent(iframe.getAttribute("data-content") || ""); } catch {}
          const doc = new DOMParser().parseFromString(source, "text/html");
          for (const el of doc.querySelectorAll("style, script, noscript, template")) el.remove();
          // Turn block boundaries into newlines and element boundaries into spaces, so no text is lost.
          const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT);
          while (walker.nextNode()) walker.currentNode.data = walker.currentNode.data.replace(/\\s+/g, " ");
          for (const el of doc.body.querySelectorAll("*")) {
            const isBlock = el.matches("div, p, li, tr, br, h1, h2, h3, h4, h5, h6");
            if (isBlock) el.before("\\n");
            el.after(isBlock ? "\\n" : " ");
          }
          const lines = doc.body.textContent.split("\\n").map((l) => l.replace(/\\s+/g, " ").trim()).filter(Boolean);
          if (lines.length === 0) continue;
          // A paragraph with line breaks, because Defuddle drops short lists as navigation.
          const text = document.createElement("p");
          lines.forEach((line, index) => {
            if (index > 0) text.appendChild(document.createElement("br"));
            text.appendChild(document.createTextNode(line));
          });
          iframe.before(text);
          iframe.style.display = "none";
          restoredIframes.push({ placeholder: text, iframe });
        }

        // Replace note.com quote cards with plain Markdown links. Their iframes load lazily, so Defuddle
        // either drops them (not loaded yet) or leaves raw `<iframe>` HTML that readers show as text.
        for (const figure of document.querySelectorAll("figure[embedded-service='note'][data-src]")) {
          const targetURL = figure.getAttribute("data-src") || "";
          if (!/^https:\\/\\/note\\.com\\//i.test(targetURL)) continue;
          const link = document.createElement("a");
          link.href = targetURL;
          link.textContent = targetURL;
          const p = document.createElement("p");
          p.appendChild(link);
          figure.before(p);
          figure.style.display = "none";
          restoredIframes.push({ placeholder: p, iframe: figure });
        }

        // Replace Zenn Mermaid embed iframes with fenced `mermaid` code blocks from `data-content`.
        for (const iframe of document.querySelectorAll("iframe[src*='embed.zenn.studio/mermaid']")) {
          const encoded = iframe.getAttribute("data-content") || "";
          let source = "";
          try { source = decodeURIComponent(encoded); } catch {}
          if (!source) continue;
          const pre = document.createElement("pre");
          const code = document.createElement("code");
          code.className = "language-mermaid";
          code.textContent = source;
          pre.appendChild(code);
          const parent = iframe.parentNode;
          if (parent) {
            parent.insertBefore(pre, iframe);
            iframe.style.display = "none";
            restoredIframes.push({ placeholder: pre, iframe });
          }
        }

        // Replace Qiita Mermaid embed iframes with fenced `mermaid` code blocks from `data-content`.
        for (const iframe of document.querySelectorAll("iframe[src*='qiita.com/embed-contents/mermaid']")) {
          const raw = iframe.getAttribute("data-content") || "";
          let source = "";
          try { source = JSON.parse(raw).data || ""; } catch {}
          if (!source) continue;
          const pre = document.createElement("pre");
          const code = document.createElement("code");
          code.className = "language-mermaid";
          code.textContent = source;
          pre.appendChild(code);
          const parent = iframe.parentNode;
          if (parent) {
            parent.insertBefore(pre, iframe);
            iframe.style.display = "none";
            restoredIframes.push({ placeholder: pre, iframe });
          }
        }

        const root =
          document.querySelector(".znc") ||
          document.querySelector(".it-MdContent") ||
          document.querySelector(".note-common-styles__textnote-body") ||
          document.querySelector("[itemprop~='articleBody']") ||
          document.querySelector(".article-body-inner") ||
          document.querySelector(".article-body") ||
          document.querySelector(".entry-content") ||
          document.querySelector(".post-content") ||
          document.querySelector("article, main, [role='main']") ||
          document.body;

        const isChrome = (el) => Boolean(el.closest("header, footer, nav, aside, [role='complementary'], [id*='discussion'], [class*='discussion']"));

        // Ensure collapsed <details> remain expanded in the extracted output.
        const reopenedDetails = [];
        for (const details of document.querySelectorAll("details")) {
          if (!details.hasAttribute("open")) {
            details.setAttribute("open", "");
            reopenedDetails.push(details);
          }
        }

        // Convert Zenn / Qiita callout boxes into placeholder blockquotes preserving alert kind.
        const restoredCallouts = [];
        for (const el of document.querySelectorAll("aside.msg, .note[class*='note-']")) {
          const isWarn = el.classList.contains("alert") || el.classList.contains("note-warn") || el.classList.contains("note-alert");
          const kind = isWarn ? "WARNING" : "NOTE";
          const marker = document.createElement("p");
          marker.textContent = `[!${kind}]`;
          el.prepend(marker);
          restoredCallouts.push(marker);
        }

        // Prevent Defuddle's partial selector rule (`article-title` / `entry-title`) from dropping
        // pasted article-card headings inside the body container (unless they duplicate the page title).
        const restoredClasses = [];
        const docTitleSquashed = (document.title || "").replace(/\\s+/g, "").toLowerCase();
        for (const h of root.querySelectorAll("h2, h3, h4, h5, h6")) {
          const cls = h.className || "";
          if (typeof cls !== "string" || !/\\b(article-title|entry-title)\\b/.test(cls)) continue;
          const hText = (h.textContent || "").replace(/\\s+/g, "").toLowerCase();
          if (!hText || (docTitleSquashed && docTitleSquashed.includes(hText))) continue;
          restoredClasses.push({ el: h, className: cls });
          h.className = cls.replace(/\\b(article-title|entry-title)\\b/g, "").trim();
        }

        // Defuddle removes trailing headings that have no text after them, even when an image follows
        // (e.g. a paywalled note.com article cut off right after a figure). Put a temporary text marker
        // after the last such image so the heading survives; it is stripped from the Markdown below.
        const trailingMarkerText = "engram-trailing-marker";
        const trailingMarkers = [];
        const lastHeading = Array.from(root.querySelectorAll("h2, h3, h4, h5, h6"))
          .filter((el) => !isChrome(el) && (el.textContent || "").trim().length > 0).pop();
        if (lastHeading) {
          const range = document.createRange();
          range.setStartAfter(lastHeading);
          range.setEnd(root, root.childNodes.length);
          const rest = range.cloneContents();
          for (const el of rest.querySelectorAll("script, style, noscript, template")) el.remove();
          const lastImage = Array.from(root.querySelectorAll("img")).filter((img) => !isChrome(img)).pop();
          const imageFollows = lastImage
            && (lastHeading.compareDocumentPosition(lastImage) & Node.DOCUMENT_POSITION_FOLLOWING)
            && !lastHeading.contains(lastImage);
          if (imageFollows && !(rest.textContent || "").trim()) {
            let block = lastImage;
            while (!block.parentNode.contains(lastHeading)) block = block.parentNode;
            const marker = document.createElement("p");
            marker.textContent = trailingMarkerText;
            block.after(marker);
            trailingMarkers.push(marker);
          }
        }

        // Collect pre-conversion structure counts from the article body root, excluding site chrome
        // and tiny avatar/UI icons. Exclude h1 elements because Defuddle promotes the article title to frontmatter.
        const headings = Array.from(root.querySelectorAll("h2, h3, h4, h5, h6"))
          .filter((el) => !isChrome(el) && (el.textContent || "").trim().length > 0).length;
        const preElements = Array.from(root.querySelectorAll("pre")).filter((el) => !isChrome(el));
        const codeContents = preElements.map((pre) => {
          const code = pre.querySelector("code") || pre;
          return (code.textContent || "").replace(/\\r\\n/g, "\\n").replace(/\\r/g, "\\n");
        });
        const isUIImage = (img, src) => {
          if (/\\/avatar\\//i.test(src) || /images\\/drawing\\/discussion\\.png/i.test(src)) return true;
          if (/emptyImg/i.test(img.className || "")) return true;
          return false;
        };
        const bodyImageNodes = Array.from(root.querySelectorAll("img")).filter((img) => {
          if (isChrome(img)) return false;
          const src = img.getAttribute("data-src") || img.getAttribute("src") || "";
          if (!src || src.startsWith("data:") || isUIImage(img, src)) return false;
          const w = img.naturalWidth || Number(img.getAttribute("width")) || 0;
          const h = img.naturalHeight || Number(img.getAttribute("height")) || 0;
          if ((w > 0 && w <= 48) || (h > 0 && h <= 48)) return false;
          // Exclude decorative SVGs and images inside hidden elements.
          if (src.toLowerCase().endsWith(".svg") && w <= 120) return false;
          const rect = img.getBoundingClientRect();
          if (rect.width > 0 && rect.height > 0 && (rect.width <= 48 || rect.height <= 48)) return false;
          return true;
        });
        const images = bodyImageNodes.length;
        const resolveURL = (raw) => {
          try { return new URL(raw, location.href).href; } catch { return raw; }
        };
        const bodyImages = bodyImageNodes.map((img) => ({
          el: img,
          src: resolveURL(img.getAttribute("data-src") || img.getAttribute("src") || ""),
          alt: (img.getAttribute("alt") || "").replace(/\\s+/g, " ").trim()
        }));

        const precedingAnchorText = (el) => {
          let node = el;
          while (node && node !== root) {
            let prev = node.previousSibling;
            while (prev) {
              const txt = (prev.textContent || "").trim();
              if (txt.length >= 4) {
                const lines = txt.split(/\\n+/).map((l) => l.trim()).filter((l) => l.length >= 4);
                if (lines.length > 0) return lines[lines.length - 1];
              }
              prev = prev.previousSibling;
            }
            node = node.parentNode;
          }
          return "";
        };
        const tables = Array.from(root.querySelectorAll("table")).filter((el) => !isChrome(el)).length;
        const mathNodes = Array.from(root.querySelectorAll(".katex, .MathJax, math, annotation[encoding='application/x-tex']"));
        const math = mathNodes.filter((el) => {
          if (isChrome(el)) return false;
          // Count only outermost math nodes so KaTeX's nested <math> and <annotation> are not triple-counted.
          if (el.parentElement && el.parentElement.closest(".katex, .MathJax, math")) return false;
          return true;
        }).length;
        // `platform.twitter.com/widgets/...` iframes are share/follow buttons, not embedded posts.
        const tweetEmbeds = Array.from(root.querySelectorAll("blockquote.twitter-tweet, iframe[src*='platform.twitter.com/embed/']"))
          .filter((el) => !isChrome(el)).length;
        const ytEmbeds = Array.from(root.querySelectorAll("iframe[src*='youtube.com/embed'], iframe[src*='youtu.be']"))
          .filter((el) => !isChrome(el)).length;
        const linkedTweets = tweetLinks.filter((t) => root.contains(t.el) && !isChrome(t.el)).length;
        const embeds = tweetEmbeds + ytEmbeds + linkedTweets;

        // Collect structured tweet & YouTube fallbacks so standalone URLs survive conversion.
        const embedNotes = [];
        for (const bq of root.querySelectorAll("blockquote.twitter-tweet")) {
          const links = Array.from(bq.querySelectorAll("a[href]"));
          const statusLink = links.reverse().find((a) => /\\/(twitter|x)\\.com\\/[^/]+\\/status\\/\\d+/i.test(a.href));
          const url = statusLink ? statusLink.href : "";
          const text = (bq.querySelector("p")?.textContent || bq.textContent || "").trim();
          if (url) {
            embedNotes.push({ type: "tweet", url, text });
          }
        }
        for (const iframe of root.querySelectorAll("iframe[src*='youtube.com/embed'], iframe[src*='youtu.be']")) {
          const src = iframe.getAttribute("src") || "";
          const match = src.match(/(?:embed\\/|youtu\\.be\\/)([A-Za-z0-9_-]{6,})/);
          if (match) {
            const watchURL = `https://www.youtube.com/watch?v=${match[1]}`;
            const title = iframe.getAttribute("title") || "YouTube";
            embedNotes.push({ type: "youtube", url: watchURL, text: title });
          }
        }

        try {
          const defuddle = new Defuddle(document, {
            url: location.href,
            markdown: true,
            useAsync: true
          });
          const result = await defuddle.parseAsync();
          let content = (result.content || "").replace(new RegExp(`\\s*${trailingMarkerText}\\s*`, "g"), "\\n\\n").trim();

          // Posts on X are saved as a bare URL on its own line, which readers recognize as an embed.
          if (tweetLinks.length > 0) {
            const tweetURLs = new Set(tweetLinks.map((t) => t.url));
            content = content.replace(/^\\[[^\\]]*\\]\\(([^)\\s]+)\\)[ \\t]*$/gm, (whole, target) => (tweetURLs.has(target) ? target : whole));
          }

          // Restore body images that Defuddle deduplicated away because they matched `og:image` / `result.image`.
          if (result.image && /^https?:\\/\\//i.test(result.image) && !content.includes(result.image)) {
            const matchedImg = bodyImages.find((img) => img.src === result.image);
            if (matchedImg) {
              const alt = matchedImg.alt.replace(/\\]/g, "\\\\]");
              const mdImg = `![${alt}](${matchedImg.src})`;
              const anchor = precedingAnchorText(matchedImg.el);
              const idx = anchor ? content.indexOf(anchor) : -1;
              if (idx >= 0) {
                const lineEnd = content.indexOf("\\n", idx + anchor.length);
                const insertAt = lineEnd >= 0 ? lineEnd : content.length;
                content = content.slice(0, insertAt) + `\\n\\n${mdImg}` + content.slice(insertAt);
              } else {
                content = `${mdImg}\\n\\n${content}`;
              }
            }
          }

          // Ensure every detected embed has a standalone URL line in the resulting Markdown.
          for (const embed of embedNotes) {
            if (!content.includes(embed.url)) {
              if (embed.type === "tweet") {
                const quote = embed.text ? embed.text.split("\\n").map((l) => `> ${l}`).join("\\n") + "\\n" : "";
                content += `\\n\\n${quote}>\\n> ${embed.url}\\n`;
              } else {
                content += `\\n\\n[${embed.text}](${embed.url})\\n\\n${embed.url}\\n`;
              }
            }
          }

          return JSON.stringify({
            title: result.title || document.title || "",
            author: result.author || "",
            published: result.published || "",
            site: result.site || "",
            url: location.href,
            content,
            counts: {
              headings,
              codeBlocks: preElements.length,
              codeContents,
              images,
              tables,
              math,
              embeds
            }
          });
        } finally {
          for (const d of reopenedDetails) d.removeAttribute("open");
          for (const m of restoredCallouts) m.remove();
          for (const m of trailingMarkers) m.remove();
          for (const c of restoredClasses) c.el.className = c.className;
          for (const r of restoredIframes) {
            r.placeholder.remove();
            r.iframe.style.display = "";
          }
        }
        """

    private static func loadDefuddleScript() throws -> String {
        if let cached = cachedDefuddleScript { return cached }
        guard let url = Bundle.main.url(forResource: "defuddle.full", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8)
        else {
            throw ExtractionError.missingBundle
        }
        cachedDefuddleScript = script
        return script
    }

    private func makeHiddenWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        webView.navigationDelegate = self
        return webView
    }

    private func finishLoad(with result: Result<Void, Error>) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        continuation.resume(with: result)
    }

    private func cancelPendingLoad() {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        if let continuation = loadContinuation {
            loadContinuation = nil
            continuation.resume(throwing: CancellationError())
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === hiddenWebView else { return }
        finishLoad(with: .success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === hiddenWebView else { return }
        finishLoad(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === hiddenWebView else { return }
        finishLoad(with: .failure(error))
    }

    // MARK: Embed Normalization

    /// Defuddle sometimes emits YouTube iframes as `![](https://www.youtube.com/watch?v=...)`.
    /// Rewrite them to standalone URL lines so they aren't downloaded as images and render as embeds.
    nonisolated static func rewriteYouTubeImageSyntax(in markdown: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"!\[[^\]]*\]\((https?://(?:(?:www\.)?youtube\.com/watch\?[^\s)]*v=[A-Za-z0-9_-]{6,}|youtu\.be/[A-Za-z0-9_-]{6,})[^\s)]*)\)"#,
            options: [.caseInsensitive]
        ) else { return markdown }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return markdown }
        var output = markdown
        for match in matches.reversed() {
            guard let swiftRange = Range(match.range, in: output) else { continue }
            let url = ns.substring(with: match.range(at: 1))
            output.replaceSubrange(swiftRange, with: "\n\n\(url)\n\n")
        }
        return output
    }

    // MARK: Link Card Metadata Resolution

    private struct LinkCardResolution: Sendable {
        let markdown: String
        let assets: [(fileName: String, data: Data)]
    }

    private struct FetchedCardMeta: Sendable {
        let url: String
        let title: String?
        let description: String?
        let imageURL: String?
    }

    /// Resolves titles, descriptions, and thumbnails for bare URL links and standalone Markdown links.
    /// Rewrites `[https://...](https://...)` to `[Title](https://...)` and stores card previews in `assets/cards.json`.
    private nonisolated static func resolveBareURLLinkCards(in markdown: String) async -> LinkCardResolution {
        guard let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\((https?://[^)\s]+)\)"#) else {
            return LinkCardResolution(markdown: markdown, assets: [])
        }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return LinkCardResolution(markdown: markdown, assets: []) }

        let lineSet = Set(
            markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        )

        var targetURLs: [String] = []
        var bareURLs = Set<String>()
        var seen = Set<String>()
        for match in matches {
            let fullMatch = ns.substring(with: match.range)
            let label = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: "\\_", with: "_")
            let target = ns.substring(with: match.range(at: 2))
            let isBare = label == target
            let isStandalone = lineSet.contains(fullMatch)
            if isBare { bareURLs.insert(target) }
            if (isBare || isStandalone), seen.insert(target).inserted {
                targetURLs.append(target)
            }
        }
        guard !targetURLs.isEmpty else { return LinkCardResolution(markdown: markdown, assets: []) }

        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        var fetchedMetas: [String: FetchedCardMeta] = [:]
        var extraAssets: [(fileName: String, data: Data)] = []
        var cardInfos: [String: LinkCardInfo] = [:]

        await withTaskGroup(of: (FetchedCardMeta, (String, Data)?).self) { group in
            let limitedTargets = Array(targetURLs.prefix(20))
            var nextIndex = 0
            let maxConcurrency = 4
            for _ in 0..<min(maxConcurrency, limitedTargets.count) {
                let urlString = limitedTargets[nextIndex]
                nextIndex += 1
                group.addTask {
                    let meta = await fetchCardMetadata(urlString: urlString, session: session)
                    var imageAsset: (String, Data)?
                    if let imgURL = meta.imageURL,
                       let referer = URL(string: urlString),
                       let (data, ext) = await fetchImage(urlString: imgURL, referer: referer, session: session) {
                        let hash = URLNormalizer.deterministicID(for: urlString)
                        imageAsset = ("card-\(hash).\(ext)", data)
                    }
                    return (meta, imageAsset)
                }
            }
            for await (meta, imageAsset) in group {
                fetchedMetas[meta.url] = meta
                var imageFile: String?
                if let imageAsset {
                    extraAssets.append(imageAsset)
                    imageFile = imageAsset.0
                }
                if (meta.title != nil && !meta.title!.isEmpty) || meta.description != nil || imageFile != nil {
                    cardInfos[meta.url] = LinkCardInfo(
                        url: meta.url,
                        title: meta.title ?? meta.url,
                        description: meta.description,
                        imageFile: imageFile
                    )
                }
                if nextIndex < limitedTargets.count {
                    let urlString = limitedTargets[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        let meta = await fetchCardMetadata(urlString: urlString, session: session)
                        var imageAsset: (String, Data)?
                        if let imgURL = meta.imageURL,
                           let referer = URL(string: urlString),
                           let (data, ext) = await fetchImage(urlString: imgURL, referer: referer, session: session) {
                            let hash = URLNormalizer.deterministicID(for: urlString)
                            imageAsset = ("card-\(hash).\(ext)", data)
                        }
                        return (meta, imageAsset)
                    }
                }
            }
        }

        if !cardInfos.isEmpty, let jsonData = try? JSONEncoder().encode(cardInfos) {
            extraAssets.append(("cards.json", jsonData))
        }

        var output = markdown
        for match in matches.reversed() {
            let label = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: "\\_", with: "_")
            let target = ns.substring(with: match.range(at: 2))
            guard bareURLs.contains(target),
                  label == target,
                  let title = fetchedMetas[target]?.title,
                  !title.isEmpty,
                  let swiftRange = Range(match.range, in: output)
            else { continue }
            let safeTitle = title
                .replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]")
            output.replaceSubrange(swiftRange, with: "[\(safeTitle)](\(target))")
        }
        return LinkCardResolution(markdown: output, assets: extraAssets)
    }

    private nonisolated static func fetchCardMetadata(urlString: String, session: URLSession) async -> FetchedCardMeta {
        // YouTube serves a generic `<title>YouTube</title>` before JS runs; use its public oEmbed endpoint instead.
        if isYouTubeURL(urlString), let yt = await fetchYouTubeOEmbed(urlString: urlString, session: session) {
            return yt
        }
        guard let url = URL(string: urlString) else {
            return FetchedCardMeta(url: urlString, title: nil, description: nil, imageURL: nil)
        }
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        do {
            let maxHeadBytes = 256 * 1024
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  http.mimeType?.lowercased().contains("html") == true
            else {
                return FetchedCardMeta(url: urlString, title: nil, description: nil, imageURL: nil)
            }
            var headData = Data()
            headData.reserveCapacity(min(maxHeadBytes, max(0, Int(http.expectedContentLength))))
            for try await byte in bytes {
                headData.append(byte)
                if headData.count >= maxHeadBytes { break }
            }
            guard let html = String(data: headData, encoding: .utf8) ?? String(data: headData, encoding: .isoLatin1) else {
                return FetchedCardMeta(url: urlString, title: nil, description: nil, imageURL: nil)
            }
            let title = extractTitle(from: html)
            let desc = extractMetaContent(in: html, names: ["og:description", "description", "twitter:description"])
            let rawImg = extractMetaContent(in: html, names: ["og:image", "twitter:image"])
            let resolvedImg = rawImg.flatMap { URL(string: $0, relativeTo: url)?.absoluteString }
            return FetchedCardMeta(url: urlString, title: title, description: desc, imageURL: resolvedImg)
        } catch {
            return FetchedCardMeta(url: urlString, title: nil, description: nil, imageURL: nil)
        }
    }

    private nonisolated static func isYouTubeURL(_ urlString: String) -> Bool {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be"
    }

    private nonisolated static func fetchYouTubeOEmbed(urlString: String, session: URLSession) async -> FetchedCardMeta? {
        guard var components = URLComponents(string: "https://www.youtube.com/oembed") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "url", value: urlString),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let endpoint = components.url else { return nil }
        let request = URLRequest(url: endpoint, timeoutInterval: 6)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            let title = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let author = (json["author_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let thumb = (json["thumbnail_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return FetchedCardMeta(
                url: urlString,
                title: (title?.isEmpty == false) ? title : nil,
                description: (author?.isEmpty == false) ? author : nil,
                imageURL: (thumb?.isEmpty == false) ? thumb : nil
            )
        } catch {
            return nil
        }
    }

    private nonisolated static let metaRegexCache: [String: [NSRegularExpression]] = {
        let names = ["og:description", "description", "twitter:description", "og:image", "twitter:image"]
        var map: [String: [NSRegularExpression]] = [:]
        for name in names {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            let patterns = [
                #"(?is)<meta[^>]+(?:property|name)=["']\#(escaped)["'][^>]+content=["']([^"']+)["']"#,
                #"(?is)<meta[^>]+content=["']([^"']+)["'][^>]+(?:property|name)=["']\#(escaped)["']"#,
            ]
            map[name] = patterns.compactMap { try? NSRegularExpression(pattern: $0) }
        }
        return map
    }()

    private nonisolated static let titleRegexes: [NSRegularExpression] = [
        #"(?is)<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#,
        #"(?is)<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:title["']"#,
        #"(?is)<title[^>]*>([^<]+)</title>"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    nonisolated static func extractMetaContent(in html: String, names: [String]) -> String? {
        let range = NSRange(html.startIndex..., in: html)
        for name in names {
            let regexes: [NSRegularExpression]
            if let cached = metaRegexCache[name] {
                regexes = cached
            } else {
                let escaped = NSRegularExpression.escapedPattern(for: name)
                regexes = [
                    #"(?is)<meta[^>]+(?:property|name)=["']\#(escaped)["'][^>]+content=["']([^"']+)["']"#,
                    #"(?is)<meta[^>]+content=["']([^"']+)["'][^>]+(?:property|name)=["']\#(escaped)["']"#,
                ].compactMap { try? NSRegularExpression(pattern: $0) }
            }
            for regex in regexes {
                guard let match = regex.firstMatch(in: html, range: range),
                      let matchRange = Range(match.range(at: 1), in: html)
                else { continue }
                let cleaned = decodeBasicHTMLEntities(String(html[matchRange]))
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        return nil
    }

    nonisolated static func extractTitle(from html: String) -> String? {
        let range = NSRange(html.startIndex..., in: html)
        for regex in titleRegexes {
            guard let match = regex.firstMatch(in: html, range: range),
                  let matchRange = Range(match.range(at: 1), in: html)
            else { continue }
            let cleaned = decodeBasicHTMLEntities(String(html[matchRange]))
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }

    private nonisolated static func decodeBasicHTMLEntities(_ value: String) -> String {
        // Numeric references first, e.g. `&#39;` and `&#x2013;`; `&amp;` last so nothing is decoded twice.
        let numeric = value.replacing(#/&#(?:[xX]([0-9A-Fa-f]{1,6})|([0-9]{1,7}));/#) { match in
            let code = match.1.flatMap { UInt32($0, radix: 16) } ?? match.2.flatMap { UInt32($0) }
            guard let code, code >= 0x20, let scalar = Unicode.Scalar(code) else { return String(match.0) }
            return code == 0x26 ? "&amp;" : String(Character(scalar))
        }
        return numeric
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: Image Download

    private struct ImageRewriteResult: Sendable {
        let markdown: String
        let assets: [(fileName: String, data: Data)]
        let failedCount: Int
    }

    private nonisolated static func downloadAndRewriteImages(in markdown: String, referer: URL) async -> ImageRewriteResult {
        let matches = MarkdownImageRewriter.findImages(in: markdown)
        guard !matches.isEmpty else { return ImageRewriteResult(markdown: markdown, assets: [], failedCount: 0) }

        var uniqueURLs: [String] = []
        var seen = Set<String>()
        for match in matches where seen.insert(match.url).inserted {
            uniqueURLs.append(match.url)
        }

        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        var results: [String: (Data, String)] = [:]
        var failedCount = 0
        await withTaskGroup(of: (String, (Data, String)?).self) { group in
            var nextIndex = 0
            let maxConcurrency = 4
            for _ in 0..<min(maxConcurrency, uniqueURLs.count) {
                let urlString = uniqueURLs[nextIndex]
                nextIndex += 1
                group.addTask {
                    let fetched = await fetchImage(urlString: urlString, referer: referer, session: session)
                    return (urlString, fetched)
                }
            }
            for await (urlString, value) in group {
                if let value { results[urlString] = value }
                else { failedCount += 1 }
                if nextIndex < uniqueURLs.count {
                    let nextURL = uniqueURLs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        let fetched = await fetchImage(urlString: nextURL, referer: referer, session: session)
                        return (nextURL, fetched)
                    }
                }
            }
        }

        var assets: [(fileName: String, data: Data)] = []
        var urlToFileName: [String: String] = [:]
        for (index, urlString) in uniqueURLs.enumerated() {
            guard let (data, ext) = results[urlString] else { continue }
            let fileName = String(format: "%02d.%@", index + 1, ext)
            assets.append((fileName: fileName, data: data))
            urlToFileName[urlString] = fileName
        }

        var replacements: [(Range<String.Index>, String)] = []
        for match in matches {
            if let fileName = urlToFileName[match.url] {
                replacements.append((match.range, "![\(match.alt)](./assets/\(fileName))"))
            }
        }

        let rewritten = MarkdownImageRewriter.rewrite(markdown, replacements: replacements)
        return ImageRewriteResult(markdown: rewritten, assets: assets, failedCount: failedCount)
    }

    private nonisolated static func fetchImage(urlString: String, referer: URL, session: URLSession) async -> (Data, String)? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !data.isEmpty, data.count <= 25 * 1024 * 1024
            else { return nil }
            let mime = http.mimeType?.lowercased() ?? ""
            guard mime.isEmpty || mime.hasPrefix("image/") || mime == "application/octet-stream" else { return nil }
            guard let ext = detectImageExtension(data: data, mimeType: mime, url: url) else { return nil }
            return (data, ext)
        } catch {
            return nil
        }
    }

    private nonisolated static func detectImageExtension(data: Data, mimeType: String, url: URL) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 { return "png" }
        if bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF { return "jpg" }
        if bytes.count >= 6 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 { return "gif" }
        if bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 { return "webp" }
        if bytes.count >= 12 && bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii)?.lowercased() ?? ""
            if brand == "avif" || brand == "avis" { return "avif" }
        }
        switch mimeType {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/svg+xml": return "svg"
        case "image/avif": return "avif"
        default: break
        }
        let ext = url.pathExtension.lowercased()
        let known: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "avif"]
        if known.contains(ext) { return ext == "jpeg" ? "jpg" : ext }
        return nil
    }

    private nonisolated static func parseAuthors(_ raw: String) -> [String] {
        raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private nonisolated static func normalizePublishedDate(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let match = trimmed.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
            return String(trimmed[match])
        }
        return nil
    }
}
