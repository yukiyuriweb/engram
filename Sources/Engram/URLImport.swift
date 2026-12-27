import Foundation

extension URLNormalizer {
    struct ExtractResult: Sendable {
        let urls: [String]
        let invalidCount: Int
    }

    private static let urlRegex = try! NSRegularExpression(pattern: #"https?://[^\s<>"]+"#, options: [.caseInsensitive])

    /// Extracts http/https URLs from multi-line pasted text. Blank lines are ignored; non-blank lines
    /// containing no valid http/https URL are counted as invalid.
    static func extractURLs(from text: String) -> ExtractResult {
        var urls: [String] = []
        var invalidCount = 0

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let nsRange = NSRange(line.startIndex..., in: line)
            let matches = urlRegex.matches(in: line, range: nsRange)
            var foundValid = false

            for match in matches {
                guard let range = Range(match.range, in: line) else { continue }
                let candidate = stripTrailingPunctuation(String(line[range]))
                if normalize(candidate) != nil {
                    urls.append(candidate)
                    foundValid = true
                }
            }

            if !foundValid {
                invalidCount += 1
            }
        }

        return ExtractResult(urls: urls, invalidCount: invalidCount)
    }

    private static func stripTrailingPunctuation(_ raw: String) -> String {
        var result = raw
        let trailing = CharacterSet(charactersIn: ".,;:'\")]}〉》」』】）")
        while let last = result.unicodeScalars.last, trailing.contains(last) {
            if last == ")" {
                let openCount = result.filter { $0 == "(" }.count
                let closeCount = result.filter { $0 == ")" }.count
                if closeCount <= openCount { break }
            }
            result.removeLast()
        }
        return result
    }
}
