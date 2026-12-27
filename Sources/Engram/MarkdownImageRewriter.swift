import Foundation

/// Finds Markdown images and inline HTML `<img>` tags outside code blocks and inline code spans,
/// then rewrites them using local `./assets/...` paths.
enum MarkdownImageRewriter {
    struct Match: Sendable {
        let range: Range<String.Index>
        let url: String
        let alt: String
    }

    static func findImages(in markdown: String) -> [Match] {
        var matches: [Match] = []
        var i = markdown.startIndex
        let end = markdown.endIndex
        var atLineStart = true
        var activeFence: (char: Character, count: Int)?

        while i < end {
            if atLineStart {
                var j = i
                var spaces = 0
                while j < end && markdown[j] == " " && spaces < 3 {
                    j = markdown.index(after: j)
                    spaces += 1
                }
                if j < end && (markdown[j] == "`" || markdown[j] == "~") {
                    let fenceChar = markdown[j]
                    var count = 0
                    var k = j
                    while k < end && markdown[k] == fenceChar {
                        k = markdown.index(after: k)
                        count += 1
                    }
                    if count >= 3 {
                        if let fence = activeFence {
                            if fence.char == fenceChar && count >= fence.count {
                                var rest = k
                                while rest < end && markdown[rest] != "\n" && markdown[rest].isWhitespace {
                                    rest = markdown.index(after: rest)
                                }
                                if rest == end || markdown[rest] == "\n" {
                                    activeFence = nil
                                    i = rest < end ? markdown.index(after: rest) : end
                                    atLineStart = true
                                    continue
                                }
                            }
                        } else {
                            var lineEnd = k
                            var hasBacktick = false
                            while lineEnd < end && markdown[lineEnd] != "\n" {
                                if fenceChar == "`" && markdown[lineEnd] == "`" { hasBacktick = true }
                                lineEnd = markdown.index(after: lineEnd)
                            }
                            if !hasBacktick {
                                activeFence = (fenceChar, count)
                                i = lineEnd < end ? markdown.index(after: lineEnd) : end
                                atLineStart = true
                                continue
                            }
                        }
                    }
                }
            }

            if activeFence != nil {
                atLineStart = markdown[i] == "\n"
                i = markdown.index(after: i)
                continue
            }

            let ch = markdown[i]
            if ch == "\n" {
                atLineStart = true
                i = markdown.index(after: i)
                continue
            }
            atLineStart = false

            if ch == "\\" {
                let next = markdown.index(after: i)
                if next < end {
                    atLineStart = markdown[next] == "\n"
                    i = markdown.index(after: next)
                } else {
                    i = end
                }
                continue
            }

            if ch == "`" {
                var ticks = 0
                var k = i
                while k < end && markdown[k] == "`" {
                    k = markdown.index(after: k)
                    ticks += 1
                }
                if let closeEnd = findClosingBackticks(in: markdown, from: k, count: ticks) {
                    i = closeEnd
                    continue
                }
                i = k
                continue
            }

            if ch == "!" {
                let next = markdown.index(after: i)
                if next < end && markdown[next] == "[",
                   let parsed = parseMarkdownImage(in: markdown, from: i) {
                    if isHTTPURL(parsed.url) {
                        matches.append(parsed)
                    }
                    i = parsed.range.upperBound
                    continue
                }
            }

            if ch == "<", let parsed = parseHTMLImage(in: markdown, from: i) {
                if isHTTPURL(parsed.url) {
                    matches.append(parsed)
                }
                i = parsed.range.upperBound
                continue
            }

            i = markdown.index(after: i)
        }

        return matches
    }

    static func rewrite(_ markdown: String, replacements: [(Range<String.Index>, String)]) -> String {
        guard !replacements.isEmpty else { return markdown }
        var output = ""
        var cursor = markdown.startIndex
        for (range, replacement) in replacements {
            output.append(contentsOf: markdown[cursor..<range.lowerBound])
            output.append(replacement)
            cursor = range.upperBound
        }
        output.append(contentsOf: markdown[cursor..<markdown.endIndex])
        return output
    }

    private static func findClosingBackticks(in s: String, from start: String.Index, count: Int) -> String.Index? {
        var i = start
        let end = s.endIndex
        while i < end {
            if s[i] == "`" {
                var k = i
                var run = 0
                while k < end && s[k] == "`" {
                    k = s.index(after: k)
                    run += 1
                }
                if run == count { return k }
                i = k
            } else {
                i = s.index(after: i)
            }
        }
        return nil
    }

    private static func parseMarkdownImage(in s: String, from start: String.Index) -> Match? {
        let end = s.endIndex
        let altStart = s.index(start, offsetBy: 2)
        var i = altStart
        var bracketDepth = 1
        while i < end && bracketDepth > 0 {
            let c = s[i]
            if c == "\\" {
                let next = s.index(after: i)
                i = next < end ? s.index(after: next) : end
                continue
            }
            if c == "[" { bracketDepth += 1 }
            else if c == "]" { bracketDepth -= 1 }
            if bracketDepth > 0 { i = s.index(after: i) }
        }
        guard bracketDepth == 0, i < end else { return nil }
        let alt = String(s[altStart..<i])
        let afterBracket = s.index(after: i)
        guard afterBracket < end, s[afterBracket] == "(" else { return nil }

        var j = s.index(after: afterBracket)
        while j < end && s[j].isWhitespace { j = s.index(after: j) }
        guard j < end else { return nil }

        let url: String
        if s[j] == "<" {
            let urlStart = s.index(after: j)
            var k = urlStart
            while k < end && s[k] != ">" && s[k] != "\n" {
                if s[k] == "\\" {
                    let next = s.index(after: k)
                    k = next < end ? s.index(after: next) : end
                    continue
                }
                k = s.index(after: k)
            }
            guard k < end, s[k] == ">" else { return nil }
            url = String(s[urlStart..<k]).trimmingCharacters(in: .whitespacesAndNewlines)
            j = s.index(after: k)
        } else {
            let urlStart = j
            var parenDepth = 0
            while j < end {
                let c = s[j]
                if c == "\\" {
                    let next = s.index(after: j)
                    j = next < end ? s.index(after: next) : end
                    continue
                }
                if c.isWhitespace { break }
                if c == "(" { parenDepth += 1 }
                else if c == ")" {
                    if parenDepth == 0 { break }
                    parenDepth -= 1
                }
                j = s.index(after: j)
            }
            url = String(s[urlStart..<j])
        }

        while j < end && s[j].isWhitespace { j = s.index(after: j) }
        if j < end && (s[j] == "\"" || s[j] == "'" || s[j] == "(") {
            let closeChar: Character = s[j] == "(" ? ")" : s[j]
            j = s.index(after: j)
            while j < end && s[j] != closeChar {
                if s[j] == "\\" {
                    let next = s.index(after: j)
                    j = next < end ? s.index(after: next) : end
                    continue
                }
                j = s.index(after: j)
            }
            guard j < end, s[j] == closeChar else { return nil }
            j = s.index(after: j)
            while j < end && s[j].isWhitespace { j = s.index(after: j) }
        }

        guard j < end, s[j] == ")" else { return nil }
        let rangeEnd = s.index(after: j)
        guard !url.isEmpty else { return nil }
        return Match(range: start..<rangeEnd, url: decodeBasicEntities(url), alt: alt)
    }

    private static func parseHTMLImage(in s: String, from start: String.Index) -> Match? {
        let end = s.endIndex
        guard s[start..<end].prefix(4).lowercased() == "<img",
              let afterName = s.index(start, offsetBy: 4, limitedBy: end),
              afterName < end,
              s[afterName].isWhitespace || s[afterName] == "/" || s[afterName] == ">"
        else { return nil }

        var i = afterName
        var quote: Character?
        while i < end {
            let c = s[i]
            if let q = quote {
                if c == q { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
            } else if c == ">" {
                break
            }
            i = s.index(after: i)
        }
        guard i < end, s[i] == ">" else { return nil }
        let tagEnd = s.index(after: i)
        let tag = String(s[start..<tagEnd])
        guard let src = extractHTMLAttribute("src", from: tag), !src.isEmpty else { return nil }
        let alt = extractHTMLAttribute("alt", from: tag) ?? ""
        return Match(range: start..<tagEnd, url: decodeBasicEntities(src), alt: decodeBasicEntities(alt))
    }

    private static func extractHTMLAttribute(_ name: String, from tag: String) -> String? {
        let pattern = "(?i)(?:^|[\\s/])\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+?)(?=\\s|/?>))"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag))
        else { return nil }
        for group in 1...3 {
            if let range = Range(match.range(at: group), in: tag) {
                return String(tag[range])
            }
        }
        return nil
    }

    private static func decodeBasicEntities(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private static func isHTTPURL(_ value: String) -> Bool {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
