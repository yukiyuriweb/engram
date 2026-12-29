import Foundation

/// Reads and writes self-contained article bundles under `~/brain/engram/articles/YYYY/MM/<date>_<id>_<slug>/`.
enum ArticleBundleStore {
    static let defaultRoot: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("brain/engram", isDirectory: true)

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        return f
    }()

    static func articlesDirectory(root: URL = defaultRoot) -> URL {
        root.appendingPathComponent("articles", isDirectory: true)
    }

    static func tomesDirectory(root: URL = defaultRoot) -> URL {
        root.appendingPathComponent("tomes", isDirectory: true)
    }

    /// Finds an existing bundle folder for a deterministic article ID, if already saved.
    static func findBundle(id: String, root: URL = defaultRoot) -> URL? {
        let fm = FileManager.default
        let base = articlesDirectory(root: root)
        guard let enumerator = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let escapedID = NSRegularExpression.escapedPattern(for: id)
        let pattern = #"^\d{4}-\d{2}-\d{2}_"# + escapedID + #"_"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for case let url as URL in enumerator {
            guard url.pathComponents.count >= base.pathComponents.count + 3 else { continue }
            let name = url.lastPathComponent
            if regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil {
                let indexURL = url.appendingPathComponent("index.md")
                if fm.fileExists(atPath: indexURL.path) {
                    return url
                }
            }
        }
        return nil
    }

    static func newBundleURL(metadata: ArticleMetadata, root: URL = defaultRoot, calendar: Calendar = .current) -> URL {
        let comps = calendar.dateComponents([.year, .month, .day], from: metadata.saved)
        let year = String(format: "%04d", comps.year ?? 2026)
        let month = String(format: "%02d", comps.month ?? 1)
        let day = String(format: "%02d", comps.day ?? 1)
        let datePrefix = "\(year)-\(month)-\(day)"
        let slug = URLNormalizer.slug(from: metadata.title, fallbackURL: metadata.url)
        let folderName = "\(datePrefix)_\(metadata.id)_\(slug)"
        return articlesDirectory(root: root)
            .appendingPathComponent(year, isDirectory: true)
            .appendingPathComponent(month, isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// Writes a new article bundle atomically. If a bundle for the same ID already exists, reuses its folder.
    @discardableResult
    static func save(
        metadata: ArticleMetadata,
        body: String,
        assets: [(fileName: String, data: Data)] = [],
        root: URL = defaultRoot
    ) throws -> SavedArticleBundle {
        let fm = FileManager.default
        let folder = findBundle(id: metadata.id, root: root) ?? newBundleURL(metadata: metadata, root: root)
        let assetsDir = folder.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        if !assets.isEmpty {
            try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            for asset in assets {
                let target = assetsDir.appendingPathComponent(asset.fileName)
                try asset.data.write(to: target, options: .atomic)
            }
        }

        let fileURL = folder.appendingPathComponent("index.md")
        let markdown = serialize(metadata: metadata, body: body)
        try Data(markdown.utf8).write(to: fileURL, options: .atomic)

        return SavedArticleBundle(
            metadata: metadata,
            body: body,
            folderURL: folder,
            fileURL: fileURL,
            assetsURL: assetsDir
        )
    }

    /// Saves a translation as its own self-contained bundle, with a copy of the original's assets.
    static func saveTranslation(
        metadata: ArticleMetadata,
        body: String,
        of original: SavedArticleBundle,
        root: URL = defaultRoot
    ) throws -> SavedArticleBundle {
        let fm = FileManager.default
        var assets: [(fileName: String, data: Data)] = []
        if fm.fileExists(atPath: original.assetsURL.path) {
            for url in try fm.contentsOfDirectory(at: original.assetsURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                assets.append((url.lastPathComponent, try Data(contentsOf: url)))
            }
        }
        return try save(metadata: metadata, body: body, assets: assets, root: root)
    }

    /// Safely replaces an existing bundle during re-fetch. Returns nil and leaves the existing file untouched
    /// when the new conversion is worse than the existing one (lower status rank or more missing entries).
    static func replaceIfNotWorse(
        existing: SavedArticleBundle,
        newMetadata: ArticleMetadata,
        newBody: String,
        newAssets: [(fileName: String, data: Data)] = []
    ) throws -> SavedArticleBundle? {
        let oldStatus = existing.metadata.conversion
        let newStatus = newMetadata.conversion
        if newStatus.rank < oldStatus.rank {
            return nil
        }
        if newStatus == oldStatus && newMetadata.missing.count > existing.metadata.missing.count {
            return nil
        }

        let fm = FileManager.default
        if !newAssets.isEmpty {
            try fm.createDirectory(at: existing.assetsURL, withIntermediateDirectories: true)
            for asset in newAssets {
                let target = existing.assetsURL.appendingPathComponent(asset.fileName)
                try asset.data.write(to: target, options: .atomic)
            }
        }

        let markdown = serialize(metadata: newMetadata, body: newBody)
        try Data(markdown.utf8).write(to: existing.fileURL, options: .atomic)

        return SavedArticleBundle(
            metadata: newMetadata,
            body: newBody,
            folderURL: existing.folderURL,
            fileURL: existing.fileURL,
            assetsURL: existing.assetsURL
        )
    }

    static func loadAll(root: URL = defaultRoot) -> [SavedArticleBundle] {
        let fm = FileManager.default
        let base = articlesDirectory(root: root)
        guard let enumerator = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var bundles: [SavedArticleBundle] = []
        for case let url as URL in enumerator where url.lastPathComponent == "index.md" {
            if let bundle = try? load(fileURL: url) {
                bundles.append(bundle)
            }
        }
        return bundles.sorted { $0.metadata.saved > $1.metadata.saved }
    }

    static func load(fileURL: URL) throws -> SavedArticleBundle {
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        let (meta, body) = parse(text, fallbackID: fileURL.deletingLastPathComponent().lastPathComponent)
        let folder = fileURL.deletingLastPathComponent()
        return SavedArticleBundle(
            metadata: meta,
            body: body,
            folderURL: folder,
            fileURL: fileURL,
            assetsURL: folder.appendingPathComponent("assets", isDirectory: true)
        )
    }

    static func serialize(metadata: ArticleMetadata, body: String) -> String {
        var lines: [String] = ["---"]
        lines.append("id: \(metadata.id)")
        if !metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("title: \"\(escapeYAML(metadata.title))\"")
        }
        lines.append("url: \(metadata.url)")
        let authors = metadata.author.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !authors.isEmpty {
            lines.append("author:")
            for author in authors {
                lines.append("  - \"\(escapeYAML(author))\"")
            }
        }
        if let site = metadata.site?.trimmingCharacters(in: .whitespacesAndNewlines), !site.isEmpty {
            lines.append("site: \"\(escapeYAML(site))\"")
        }
        if let published = metadata.published?.trimmingCharacters(in: .whitespacesAndNewlines), !published.isEmpty {
            lines.append("published: \(published)")
        }
        lines.append("saved: \(isoFormatter.string(from: metadata.saved))")
        lines.append("conversion: \(metadata.conversion.rawValue)")
        if !metadata.missing.isEmpty {
            lines.append("missing:")
            for item in metadata.missing {
                lines.append("  - \"\(escapeYAML(item))\"")
            }
        }
        if let original = metadata.translationOf {
            lines.append("translation_of: \"\(original)\"")
        }
        if let language = metadata.language {
            lines.append("language: \(language)")
        }
        lines.append("---")

        let trimmedBody = body.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        if trimmedBody.isEmpty {
            return lines.joined(separator: "\n") + "\n"
        }
        return lines.joined(separator: "\n") + "\n\n" + trimmedBody + "\n"
    }

    static func parse(_ markdown: String, fallbackID: String) -> (ArticleMetadata, String) {
        var id = fallbackID
        var title = ""
        var url = ""
        var authors: [String] = []
        var site: String?
        var published: String?
        var saved = Date()
        var conversion: ConversionStatus = .ok
        var missing: [String] = []
        var translationOf: String?
        var language: String?
        var body = markdown

        if markdown.hasPrefix("---\n"),
           let endRange = markdown.range(of: "\n---\n", range: markdown.index(markdown.startIndex, offsetBy: 4)..<markdown.endIndex) {
            let fmText = String(markdown[markdown.index(markdown.startIndex, offsetBy: 4)..<endRange.lowerBound])
            body = String(markdown[endRange.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "\n"))

            var currentList: String?
            for rawLine in fmText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                let line = String(rawLine)
                if line.hasPrefix("  - "), let listKey = currentList {
                    let item = unquoteYAML(String(line.dropFirst(4)))
                    if listKey == "author" { authors.append(item) }
                    else if listKey == "missing" { missing.append(item) }
                    continue
                }
                currentList = nil
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                let rawValue = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                let value = unquoteYAML(rawValue)
                switch key {
                case "id": id = value
                case "title": title = value
                case "url": url = value
                case "author":
                    if rawValue.isEmpty { currentList = "author" }
                    else { authors = [value] }
                case "site": site = value.isEmpty ? nil : value
                case "published": published = value.isEmpty ? nil : value
                case "saved":
                    if let parsedDate = isoFormatter.date(from: value) { saved = parsedDate }
                case "conversion":
                    conversion = ConversionStatus(rawValue: value) ?? .partial
                case "missing":
                    if rawValue.isEmpty { currentList = "missing" }
                case "translation_of": translationOf = value.isEmpty ? nil : value
                case "language": language = value.isEmpty ? nil : value
                default:
                    break
                }
            }
        }

        let metadata = ArticleMetadata(
            id: id,
            title: title,
            url: url,
            author: authors,
            site: site,
            published: published,
            saved: saved,
            conversion: conversion,
            missing: missing,
            translationOf: translationOf,
            language: language
        )
        return (metadata, body)
    }

    private static func escapeYAML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static func unquoteYAML(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") else {
            return trimmed
        }
        return String(trimmed.dropFirst().dropLast())
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }
}
