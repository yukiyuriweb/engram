import Foundation

enum ConversionStatus: String, Codable, Sendable {
    case ok
    case partial
    case failed

    var rank: Int {
        switch self {
        case .ok: return 2
        case .partial: return 1
        case .failed: return 0
        }
    }
}

/// Structural counts gathered from the DOM before conversion and from the generated Markdown after conversion.
struct StructureCounts: Codable, Sendable, Equatable {
    var headings: Int = 0
    var codeBlocks: Int = 0
    var codeContents: [String] = []
    var images: Int = 0
    var tables: Int = 0
    var math: Int = 0
    var embeds: Int = 0
    /// Embeds left in the Markdown as raw `<iframe>` HTML, which readers show as text.
    var rawIframes: Int = 0

    static func compare(source: StructureCounts, markdown: StructureCounts, failedImageCount: Int = 0) -> [String] {
        var missing: [String] = []

        if markdown.headings < source.headings {
            missing.append("heading: \(source.headings - markdown.headings)")
        }
        if markdown.codeBlocks < source.codeBlocks {
            missing.append("code_block: \(source.codeBlocks - markdown.codeBlocks)")
        }
        // Verify code block contents verbatim (ignoring trailing newline differences).
        if !source.codeContents.isEmpty {
            let normalizedSource = source.codeContents.map(normalizeCode)
            let normalizedMD = markdown.codeContents.map(normalizeCode)
            var unmatched = 0
            var remaining = normalizedMD
            for snippet in normalizedSource {
                if let idx = remaining.firstIndex(of: snippet) {
                    remaining.remove(at: idx)
                } else {
                    unmatched += 1
                }
            }
            if unmatched > 0 {
                missing.append("code_content_mismatch: \(unmatched)")
            }
        }
        if markdown.images < source.images {
            missing.append("image: \(source.images - markdown.images)")
        }
        if failedImageCount > 0 {
            missing.append("image_download: \(failedImageCount)")
        }
        if markdown.tables < source.tables {
            missing.append("table: \(source.tables - markdown.tables)")
        }
        if markdown.math < source.math {
            missing.append("math: \(source.math - markdown.math)")
        }
        if markdown.embeds < source.embeds {
            missing.append("embed: \(source.embeds - markdown.embeds)")
        }
        if markdown.rawIframes > 0 {
            missing.append("raw_iframe: \(markdown.rawIframes)")
        }
        return missing
    }

    private static func normalizeCode(_ raw: String) -> String {
        let unified = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        // Turndown collapses runs of blank lines inside <pre> blocks and may dedent a shared
        // leading margin. Preserve every non-blank line's content and relative indentation.
        let collapsed = unified.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        let lines = collapsed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let commonIndent = lines
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix(while: { $0 == " " || $0 == "\t" }).count }
            .min() ?? 0
        guard commonIndent > 0 else { return collapsed }
        return lines.map { line -> String in
            let removable = min(commonIndent, line.prefix(while: { $0 == " " || $0 == "\t" }).count)
            return String(line.dropFirst(removable))
        }.joined(separator: "\n")
    }
}

/// Shared by the structure inspector and the renderer so both agree on what counts as inline math.
enum InlineMathRule {
    /// Whether the text between two `$` signs is an amount rather than math. `$0.5$` is math, but the
    /// `5,` in `$5,$6` and the `100` in `$100$200` are prices whose "closing" `$` starts the next one.
    static func isPlainCurrency(_ inner: some StringProtocol, followedBy next: Character?) -> Bool {
        guard inner.first?.isNumber == true,
              inner.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," })
        else { return false }
        return next?.isNumber == true || inner.last?.isNumber != true
    }
}

/// Counts structures present in a Markdown document (ignoring frontmatter).
enum MarkdownStructureInspector {
    private static let embedHostRegex = try! NSRegularExpression(
        pattern: #"^https?://(?:(?:www\.|mobile\.)?(?:twitter|x)\.com/[^/\s]+/status/\d+|(?:www\.)?youtube\.com/watch\?[^\s]*v=[A-Za-z0-9_-]+|youtu\.be/[A-Za-z0-9_-]+)(?:[^\s]*)$"#,
        options: [.caseInsensitive]
    )
    private static let rawIframeRegex = try! NSRegularExpression(pattern: #"<iframe\s[^>]*src="#, options: [.caseInsensitive])
    private static let markdownImageRegex = try! NSRegularExpression(pattern: #"!\[[^\]]*\]\([^)]+\)"#)

    static func inspect(_ markdown: String) -> StructureCounts {
        var counts = StructureCounts()
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)

        var i = 0
        var activeFence: (char: Character, count: Int)?
        var currentCodeLines: [String] = []
        var inTable = false
        var inDisplayMath = false

        while i < lines.count {
            let line = lines[i]

            if let fence = activeFence {
                if isClosingFence(line, char: fence.char, minCount: fence.count) {
                    counts.codeContents.append(currentCodeLines.joined(separator: "\n"))
                    currentCodeLines = []
                    activeFence = nil
                } else {
                    currentCodeLines.append(line)
                }
                i += 1
                continue
            }

            let trimmedForMath = line.trimmingCharacters(in: .whitespaces)
            if inDisplayMath {
                if trimmedForMath.contains("$$") {
                    inDisplayMath = false
                }
                i += 1
                continue
            }
            if trimmedForMath == "$$" || (trimmedForMath.hasPrefix("$$") && !trimmedForMath.dropFirst(2).contains("$$")) {
                counts.math += 1
                inDisplayMath = true
                i += 1
                continue
            }

            if let opened = openingFence(line) {
                counts.codeBlocks += 1
                activeFence = opened
                currentCodeLines = []
                inTable = false
                i += 1
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.lowercased().contains("<iframe") {
                let withoutCode = trimmed.replacingOccurrences(of: #"(`+).+?\1"#, with: "", options: .regularExpression)
                counts.rawIframes += rawIframeRegex.numberOfMatches(
                    in: withoutCode, range: NSRange(withoutCode.startIndex..., in: withoutCode)
                )
            }

            // Headings (# ...)
            if isATXHeading(trimmed) {
                counts.headings += 1
                inTable = false
            }

            // Tables (Markdown separator row, including inside blockquotes `> | ... |`, or HTML <table>)
            let tableLine = stripBlockquotePrefix(trimmed)
            let prevTableLine = i > 0 ? stripBlockquotePrefix(lines[i - 1].trimmingCharacters(in: .whitespaces)) : ""
            if tableLine.lowercased().contains("<table") {
                counts.tables += 1
                inTable = false
            } else if isTableSeparator(tableLine), i > 0, prevTableLine.contains("|") {
                if !inTable {
                    counts.tables += 1
                    inTable = true
                }
            } else if !tableLine.contains("|") {
                inTable = false
            }

            // Images (![alt](url) including local ./assets/... paths, and <img ...>)
            let lineRange = NSRange(trimmed.startIndex..., in: trimmed)
            counts.images += markdownImageRegex.numberOfMatches(in: trimmed, range: lineRange)
            if trimmed.lowercased().contains("<img") {
                counts.images += 1
            }

            // Display math ($$...$$) and inline math ($...$)
            counts.math += countMathExpressions(in: trimmed)

            // Standalone embed URLs (tweets / YouTube), including inside blockquotes (`> https://...`)
            let unquoted = trimmed.hasPrefix(">")
                ? trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                : trimmed
            if !unquoted.isEmpty {
                let nsRange = NSRange(unquoted.startIndex..., in: unquoted)
                if let match = embedHostRegex.firstMatch(in: unquoted, range: nsRange),
                   match.range.length == nsRange.length {
                    counts.embeds += 1
                }
            }

            i += 1
        }

        // Unclosed fence edge case
        if activeFence != nil {
            counts.codeContents.append(currentCodeLines.joined(separator: "\n"))
        }

        return counts
    }

    private static func openingFence(_ line: String) -> (Character, Int)? {
        let trimmed = line.drop(while: { $0 == " " }).prefix(while: { $0 == "`" || $0 == "~" })
        guard trimmed.count >= 3, let ch = trimmed.first, trimmed.allSatisfy({ $0 == ch }) else {
            return nil
        }
        return (ch, trimmed.count)
    }

    private static func isClosingFence(_ line: String, char: Character, minCount: Int) -> Bool {
        let afterSpaces = line.drop(while: { $0 == " " })
        let run = afterSpaces.prefix(while: { $0 == char })
        guard run.count >= minCount else { return false }
        let rest = afterSpaces.dropFirst(run.count)
        return rest.allSatisfy(\.isWhitespace)
    }

    private static func isATXHeading(_ trimmed: String) -> Bool {
        let hashes = trimmed.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count) else { return false }
        let after = trimmed.dropFirst(hashes.count)
        return after.first == " " || after.first == "\t"
    }

    private static func stripBlockquotePrefix(_ s: String) -> String {
        var result = s
        while result.hasPrefix(">") {
            result.removeFirst()
            result = result.trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    private static func isTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.contains("-"), trimmed.contains("|") else { return false }
        let cleaned = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "| "))
        guard !cleaned.isEmpty else { return false }
        return cleaned.split(separator: "|").allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            return c.count >= 3 && c.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    /// Linear-time scanner for `$$...$$` and inline `$...$` math expressions.
    /// Avoids regex backtracking on long paragraphs with unmatched `$` characters.
    private static func countMathExpressions(in line: String) -> Int {
        var count = 0
        var s = line
        if s == "$$" {
            return 0
        }
        while let start = s.range(of: "$$") {
            let after = start.upperBound
            if let end = s[after...].range(of: "$$") {
                count += 1
                s.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                break
            }
        }

        // Scan inline `$...$` in O(n) time without regex.
        var i = s.startIndex
        let end = s.endIndex
        while i < end {
            if s[i] == "\\" {
                let next = s.index(after: i)
                i = next < end ? s.index(after: next) : end
                continue
            }
            if s[i] == "$" {
                let contentStart = s.index(after: i)
                guard contentStart < end, !s[contentStart].isWhitespace else {
                    i = contentStart
                    continue
                }
                var j = contentStart
                var foundClose: String.Index?
                while j < end {
                    let ch = s[j]
                    if ch == "\\" {
                        let next = s.index(after: j)
                        j = next < end ? s.index(after: next) : end
                        continue
                    }
                    if ch == "\n" {
                        break
                    }
                    if ch == "$" {
                        let prev = s.index(before: j)
                        if !s[prev].isWhitespace {
                            foundClose = j
                        }
                        break
                    }
                    j = s.index(after: j)
                }
                if let close = foundClose {
                    let afterClose = s.index(after: close)
                    let next = afterClose < end ? s[afterClose] : nil
                    if !InlineMathRule.isPlainCurrency(s[contentStart..<close], followedBy: next) {
                        count += 1
                        i = s.index(after: close)
                        continue
                    }
                }
                i = contentStart
                continue
            }
            i = s.index(after: i)
        }
        return count
    }
}

struct ArticleMetadata: Codable, Sendable, Equatable {
    var id: String
    var title: String
    var url: String
    var author: [String]
    var site: String?
    var published: String?
    var saved: Date
    var conversion: ConversionStatus
    var missing: [String]
    /// ID of the original article when this bundle is a machine translation.
    var translationOf: String?
    var language: String?
}

/// Optional rich preview metadata for standalone link cards stored alongside an article in `assets/cards.json`.
/// Keeping this separate preserves clean standard Markdown (`[Title](URL)`) in `index.md`.
struct LinkCardInfo: Codable, Sendable, Equatable {
    var url: String
    var title: String
    var description: String?
    var imageFile: String?
}

struct SavedArticleBundle: Identifiable, Sendable, Equatable {
    var id: String { metadata.id }
    var metadata: ArticleMetadata
    var body: String
    var folderURL: URL
    var fileURL: URL
    var assetsURL: URL
}
