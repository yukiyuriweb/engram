import Foundation

struct TomeEntry: Identifiable, Sendable, Equatable {
    var id: String { relativePath }
    var title: String
    var relativePath: String
    var articleID: String?
}

struct Tome: Identifiable, Sendable, Equatable {
    var id: String { fileURL.deletingPathExtension().lastPathComponent }
    var title: String
    var created: String?
    var sourceCalendarURL: String?
    var fileURL: URL
    var entries: [TomeEntry]

    var isReadLater: Bool { id == TomeStore.readLaterID }
}

/// Manages `~/brain/engram/tomes/*.md` using line-level edits so user-written headings and notes
/// inside a Tome file are never overwritten or lost.
enum TomeStore {
    static let readLaterID = "read-later"
    static let readLaterDefaultTitle = "Read Later"

    private static let linkLineRegex = try! NSRegularExpression(
        pattern: #"^(\s*[-*+]\s+)\[((?:\\.|[^\]\\])*)\]\(([^)]+)\)\s*$"#
    )
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func tomesDirectory(root: URL = ArticleBundleStore.defaultRoot) -> URL {
        root.appendingPathComponent("tomes", isDirectory: true)
    }

    static func loadAll(root: URL = ArticleBundleStore.defaultRoot) -> [Tome] {
        let fm = FileManager.default
        let dir = tomesDirectory(root: root)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let readLaterURL = dir.appendingPathComponent("\(readLaterID).md")
        if !fm.fileExists(atPath: readLaterURL.path) {
            _ = try? create(title: readLaterDefaultTitle, fileID: readLaterID, root: root)
        }

        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var tomes: [Tome] = []
        for url in urls where url.pathExtension.lowercased() == "md" {
            if let tome = try? load(fileURL: url) {
                tomes.append(tome)
            }
        }
        return tomes.sorted { a, b in
            if a.isReadLater != b.isReadLater { return a.isReadLater }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    static func load(fileURL: URL) throws -> Tome {
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        let (title, created, sourceCalendarURL) = parseFrontmatter(content, fallbackTitle: fileURL.deletingPathExtension().lastPathComponent)
        let entries = parseEntries(in: content)
        return Tome(title: title, created: created, sourceCalendarURL: sourceCalendarURL, fileURL: fileURL, entries: entries)
    }

    @discardableResult
    static func create(
        title: String,
        fileID: String? = nil,
        sourceCalendarURL: String? = nil,
        root: URL = ArticleBundleStore.defaultRoot,
        now: Date = Date()
    ) throws -> Tome {
        let dir = tomesDirectory(root: root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let baseID = fileID ?? URLNormalizer.slug(from: title, fallbackURL: "tome")
        let fileURL = uniqueFileURL(in: dir, baseName: baseID)
        let created = dateFormatter.string(from: now)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [
            "---",
            "title: \"\(escapeYAML(cleanTitle.isEmpty ? baseID : cleanTitle))\"",
            "created: \(created)",
        ]
        if let cal = sourceCalendarURL?.trimmingCharacters(in: .whitespacesAndNewlines), !cal.isEmpty {
            lines.append("source_calendar: \"\(escapeYAML(cal))\"")
        }
        lines.append("---")
        let content = lines.joined(separator: "\n") + "\n\n"
        try Data(content.utf8).write(to: fileURL, options: .atomic)
        return try load(fileURL: fileURL)
    }

    /// Updates or inserts `source_calendar:` in the Tome's frontmatter without touching its body.
    @discardableResult
    static func setSourceCalendar(_ urlString: String, for tome: Tome) throws -> Tome {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return tome }

        let current = try String(contentsOf: tome.fileURL, encoding: .utf8)
        var lines = current.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let calLine = "source_calendar: \"\(escapeYAML(clean))\""

        if lines.first == "---", let closing = lines.dropFirst().firstIndex(of: "---") {
            if let idx = lines[1..<closing].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("source_calendar:") }) {
                lines[idx] = calLine
            } else {
                lines.insert(calLine, at: closing)
            }
        } else {
            lines.insert(contentsOf: ["---", calLine, "---", ""], at: 0)
        }

        let updated = lines.joined(separator: "\n")
        try Data(updated.utf8).write(to: tome.fileURL, options: .atomic)
        return try load(fileURL: tome.fileURL)
    }

    /// Adds a single Markdown link line without touching any existing lines: right after the line of
    /// `precedingID` when the Tome lists that article, otherwise at the end of the file.
    @discardableResult
    static func append(article: SavedArticleBundle, to tome: Tome, after precedingID: String? = nil) throws -> Tome {
        let current = try String(contentsOf: tome.fileURL, encoding: .utf8)
        let relPath = relativePath(from: tome.fileURL.deletingLastPathComponent(), to: article.fileURL)
        let existingEntries = parseEntries(in: current)
        if existingEntries.contains(where: { $0.relativePath == relPath || ($0.articleID != nil && $0.articleID == article.id) }) {
            return try load(fileURL: tome.fileURL)
        }

        let displayTitle = article.metadata.title.isEmpty ? article.metadata.url : article.metadata.title
        let safeTitle = displayTitle
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "\n", with: " ")
        let linkLine = "- [\(safeTitle)](\(relPath))\n"

        let updated: String
        var lines = current.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if let precedingID, let index = lines.firstIndex(where: { parseLinkLine($0)?.articleID == precedingID }) {
            lines.insert(String(linkLine.dropLast()), at: index + 1)
            updated = lines.joined(separator: "\n")
        } else if current.isEmpty || current.hasSuffix("\n") {
            updated = current + linkLine
        } else {
            updated = current + "\n" + linkLine
        }
        try Data(updated.utf8).write(to: tome.fileURL, options: .atomic)
        return try load(fileURL: tome.fileURL)
    }

    /// Removes only the link line(s) matching `articleID` or `relativePath`, preserving all notes and headings.
    @discardableResult
    static func remove(articleID: String, from tome: Tome) throws -> Tome {
        let current = try String(contentsOf: tome.fileURL, encoding: .utf8)
        let lines = current.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var kept: [String] = []
        for line in lines {
            if let entry = parseLinkLine(line), entry.articleID == articleID {
                continue
            }
            kept.append(line)
        }
        let updated = kept.joined(separator: "\n")
        try Data(updated.utf8).write(to: tome.fileURL, options: .atomic)
        return try load(fileURL: tome.fileURL)
    }

    /// Reorders only the link lines in-place, leaving all headings, memos, and blank lines where they are.
    @discardableResult
    static func reorder(entries newOrder: [TomeEntry], in tome: Tome) throws -> Tome {
        let current = try String(contentsOf: tome.fileURL, encoding: .utf8)
        var lines = current.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var linkLineIndices: [Int] = []
        var originalLinkLines: [String: String] = [:]

        for (i, line) in lines.enumerated() {
            if let entry = parseLinkLine(line) {
                linkLineIndices.append(i)
                originalLinkLines[entry.relativePath] = line
            }
        }

        let orderedLines = newOrder.compactMap { entry -> String? in
            if let existing = originalLinkLines[entry.relativePath] { return existing }
            let safeTitle = entry.title
                .replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]")
            return "- [\(safeTitle)](\(entry.relativePath))"
        }

        for (slot, lineIndex) in linkLineIndices.enumerated() where slot < orderedLines.count {
            lines[lineIndex] = orderedLines[slot]
        }

        let updated = lines.joined(separator: "\n")
        try Data(updated.utf8).write(to: tome.fileURL, options: .atomic)
        return try load(fileURL: tome.fileURL)
    }

    /// Renames only the `title:` line in the Tome's frontmatter, leaving its body untouched.
    @discardableResult
    static func rename(tome: Tome, newTitle: String) throws -> Tome {
        let cleanTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return tome }

        let current = try String(contentsOf: tome.fileURL, encoding: .utf8)
        var lines = current.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let titleLine = "title: \"\(escapeYAML(cleanTitle))\""

        if lines.first == "---", let closing = lines.dropFirst().firstIndex(of: "---") {
            if let idx = lines[1..<closing].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("title:") }) {
                lines[idx] = titleLine
            } else {
                lines.insert(titleLine, at: 1)
            }
        } else {
            lines.insert(contentsOf: ["---", titleLine, "---", ""], at: 0)
        }

        let updated = lines.joined(separator: "\n")
        try Data(updated.utf8).write(to: tome.fileURL, options: .atomic)
        return try load(fileURL: tome.fileURL)
    }

    /// Deletes only the Tome `.md` file; saved article bundles are never removed.
    static func deleteTomeFile(_ tome: Tome) throws {
        guard !tome.isReadLater else { return }
        try FileManager.default.removeItem(at: tome.fileURL)
    }

    // MARK: Parsing

    static func parseFrontmatter(_ content: String, fallbackTitle: String) -> (title: String, created: String?, sourceCalendarURL: String?) {
        var title = fallbackTitle
        var created: String?
        var sourceCalendarURL: String?
        guard content.hasPrefix("---\n"),
              let endRange = content.range(of: "\n---\n", range: content.index(content.startIndex, offsetBy: 4)..<content.endIndex)
        else { return (title, created, sourceCalendarURL) }

        let fm = content[content.index(content.startIndex, offsetBy: 4)..<endRange.lowerBound]
        for rawLine in fm.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            if key == "title", !value.isEmpty { title = value }
            if key == "created", !value.isEmpty { created = value }
            if key == "source_calendar", !value.isEmpty { sourceCalendarURL = value }
        }
        return (title, created, sourceCalendarURL)
    }

    static func parseEntries(in content: String) -> [TomeEntry] {
        var body = content
        if content.hasPrefix("---\n"),
           let endRange = content.range(of: "\n---\n", range: content.index(content.startIndex, offsetBy: 4)..<content.endIndex) {
            body = String(content[endRange.upperBound...])
        }
        var entries: [TomeEntry] = []
        for rawLine in body.split(whereSeparator: \.isNewline) {
            if let entry = parseLinkLine(String(rawLine)) {
                entries.append(entry)
            }
        }
        return entries
    }

    private static func parseLinkLine(_ line: String) -> TomeEntry? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = linkLineRegex.firstMatch(in: line, range: range),
              let titleRange = Range(match.range(at: 2), in: line),
              let pathRange = Range(match.range(at: 3), in: line)
        else { return nil }
        let title = String(line[titleRange])
            .replacingOccurrences(of: "\\[", with: "[")
            .replacingOccurrences(of: "\\]", with: "]")
        let relPath = String(line[pathRange]).trimmingCharacters(in: .whitespaces)
        return TomeEntry(title: title, relativePath: relPath, articleID: extractArticleID(from: relPath))
    }

    /// Extracts the 8-character deterministic ID from `.../YYYY-MM-DD_<id>_<slug>/index.md`.
    static func extractArticleID(from relativePath: String) -> String? {
        let url = URL(fileURLWithPath: relativePath)
        let folderName = url.deletingLastPathComponent().lastPathComponent
        let parts = folderName.split(separator: "_")
        guard parts.count >= 2 else { return nil }
        let candidate = String(parts[1])
        return candidate.count == 8 ? candidate : nil
    }

    static func relativePath(from base: URL, to target: URL) -> String {
        let baseParts = base.standardizedFileURL.pathComponents
        let targetParts = target.standardizedFileURL.pathComponents
        var common = 0
        while common < baseParts.count && common < targetParts.count && baseParts[common] == targetParts[common] {
            common += 1
        }
        let up = Array(repeating: "..", count: baseParts.count - common)
        let down = targetParts[common...]
        return (up + down).joined(separator: "/")
    }

    private static func uniqueFileURL(in directory: URL, baseName: String) -> URL {
        let fm = FileManager.default
        for i in 0..<1000 {
            let name = i == 0 ? "\(baseName).md" : "\(baseName)-\(i).md"
            let candidate = directory.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return directory.appendingPathComponent("\(baseName)-\(UUID().uuidString.prefix(8)).md")
    }

    private static func escapeYAML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}

extension TomeEntry: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(relativePath)
    }
}
