import Foundation

struct CalendarEntry: Identifiable, Sendable, Equatable {
    var id: String { "\(series)-\(day)-\(url)" }
    let series: Int
    let day: Int
    let title: String
    let url: String
    var isIncluded: Bool = true
}

struct ParsedCalendar: Sendable, Equatable {
    let sourceURL: String
    let title: String
    let skippedCount: Int
    let entries: [CalendarEntry]
}

enum CalendarParseError: LocalizedError {
    case unsupportedSite
    case invalidURL
    case notFound

    var errorDescription: String? {
        switch self {
        case .unsupportedSite:
            return String(localized: "This site is not supported yet. Supported sites: Adventar and Qiita. You can paste the article URLs directly using Add Multiple URLs…")
        case .invalidURL:
            return String(localized: "Invalid calendar URL.")
        case .notFound:
            return String(localized: "Couldn’t find calendar entries on that page.")
        }
    }
}

/// Parses Qiita and Adventar Advent Calendar pages into ordered article entries.
enum AdventCalendarParser {
    static func isSupported(url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let path = url.path.lowercased()
        if host == "qiita.com", path.hasPrefix("/advent-calendar/") { return true }
        if host == "adventar.org", path.hasPrefix("/calendars/") { return true }
        return false
    }

    static func isSupported(urlString: String) -> Bool {
        guard let normalized = URLNormalizer.normalize(urlString),
              let url = URL(string: normalized)
        else { return false }
        return isSupported(url: url)
    }

    static func fetch(url rawURL: String) async throws -> ParsedCalendar {
        guard let normalized = URLNormalizer.normalize(rawURL),
              let url = URL(string: normalized)
        else { throw CalendarParseError.invalidURL }
        guard isSupported(url: url) else { throw CalendarParseError.unsupportedSite }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8)
        else { throw CalendarParseError.notFound }

        return try parse(html: html, sourceURL: url)
    }

    static func parse(html: String, sourceURL: URL) throws -> ParsedCalendar {
        guard let host = sourceURL.host?.lowercased() else { throw CalendarParseError.unsupportedSite }
        if host == "qiita.com" {
            return try parseQiita(html: html, sourceURL: sourceURL.absoluteString)
        }
        if host == "adventar.org" {
            return try parseAdventar(html: html, sourceURL: sourceURL.absoluteString)
        }
        throw CalendarParseError.unsupportedSite
    }

    // MARK: Qiita

    private static func parseQiita(html: String, sourceURL: String) throws -> ParsedCalendar {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?is)<script[^>]+type=["']application/json["'][^>]*>(.*?)</script>"#
        ) else { throw CalendarParseError.notFound }

        let ns = html as NSString
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let rawJSON = ns.substring(with: match.range(at: 1))
            guard rawJSON.contains("tableAdventCalendars"),
                  let data = rawJSON.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ac = root["adventCalendars"] as? [String: Any],
                  let tables = ac["tableAdventCalendars"] as? [[String: Any]],
                  let cal = tables.first
            else { continue }

            let name = (cal["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Qiita Advent Calendar"
            let year = cal["year"] as? Int
            let title = year.map { "\(name) Advent Calendar \($0)" } ?? name
            let items = cal["items"] as? [[String: Any]] ?? []

            var entries: [CalendarEntry] = []
            var skipped = 0
            for item in items {
                let series = item["series"] as? Int ?? 1
                let day = item["day"] as? Int ?? 0
                let isRevealed = item["isRevealed"] as? Bool ?? true
                let rawURL = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard isRevealed, URLNormalizer.normalize(rawURL) != nil else {
                    skipped += 1
                    continue
                }
                let comment = (item["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let label = comment.isEmpty ? rawURL : comment
                entries.append(CalendarEntry(series: series, day: day, title: label, url: rawURL))
            }
            entries.sort {
                if $0.series != $1.series { return $0.series < $1.series }
                return $0.day < $1.day
            }
            return ParsedCalendar(sourceURL: sourceURL, title: title, skippedCount: skipped, entries: entries)
        }
        throw CalendarParseError.notFound
    }

    // MARK: Adventar

    private static func parseAdventar(html: String, sourceURL: String) throws -> ParsedCalendar {
        guard let arrayJSON = extractJSONArray(named: "entries", in: html),
              let data = arrayJSON.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { throw CalendarParseError.notFound }

        let title = extractAdventarTitle(in: html) ?? "Adventar Calendar"
        var entries: [CalendarEntry] = []
        var skipped = 0
        for item in items {
            let day = item["day"] as? Int ?? 0
            let rawURL = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard URLNormalizer.normalize(rawURL) != nil else {
                skipped += 1
                continue
            }
            let itemTitle = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let comment = (item["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let label = !itemTitle.isEmpty ? itemTitle : (!comment.isEmpty ? comment : rawURL)
            entries.append(CalendarEntry(series: 1, day: day, title: label, url: rawURL))
        }
        entries.sort { $0.day < $1.day }
        return ParsedCalendar(sourceURL: sourceURL, title: title, skippedCount: skipped, entries: entries)
    }

    private static func extractAdventarTitle(in html: String) -> String? {
        if let raw = ArticleExtractor.extractTitle(from: html) {
            return raw.replacingOccurrences(of: #" - Adventar$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// Extracts a balanced JSON array literal following `"<name>":[` inside SSR HTML.
    private static func extractJSONArray(named key: String, in html: String) -> String? {
        let marker = "\"\(key)\":["
        guard let startRange = html.range(of: marker) else { return nil }
        let arrayStart = html.index(before: startRange.upperBound)
        var i = arrayStart
        let end = html.endIndex
        var depth = 0
        var inString = false
        var escaped = false

        while i < end {
            let ch = html[i]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        return String(html[arrayStart...i])
                    }
                }
            }
            i = html.index(after: i)
        }
        return nil
    }
}
