import CryptoKit
import Foundation

/// Represents a Markdown file discovered inside a user-added local folder.
/// Local folder browsing is strictly read-only and never tracked in `state.json`.
struct LocalMarkdownFile: Identifiable, Sendable, Equatable {
    var id: String { url.path }
    let url: URL
    let relativePath: String
    let title: String
    let modified: Date
    let folderRoot: URL
}

enum LocalFolderScanner {
    static let supportedExtensions: Set<String> = ["md", "markdown"]
    static let ignoredDirectoryNames: Set<String> = [
        ".git", ".hg", ".svn",
        ".pytest_cache", ".ruff_cache", ".mypy_cache",
        ".venv", "venv", "node_modules", "__pycache__",
        ".build", "dist", "build",
    ]

    static func scan(folderURL: URL) -> [LocalMarkdownFile] {
        let root = folderURL.standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .nameKey]

        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var results: [LocalMarkdownFile] = []
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            let name = values?.name ?? fileURL.lastPathComponent

            if values?.isDirectory == true {
                if name.hasPrefix(".") || ignoredDirectoryNames.contains(name) {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values?.isRegularFile == true else { continue }
            guard supportedExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }

            let standardized = fileURL.standardizedFileURL
            let relPath = standardized.path.hasPrefix(rootPrefix)
                ? String(standardized.path.dropFirst(rootPrefix.count))
                : standardized.lastPathComponent
            let modified = values?.contentModificationDate ?? .distantPast
            let title = extractTitle(from: standardized) ?? standardized.deletingPathExtension().lastPathComponent
            results.append(
                LocalMarkdownFile(
                    url: standardized,
                    relativePath: relPath,
                    title: title,
                    modified: modified,
                    folderRoot: root
                )
            )
        }

        results.sort {
            if $0.modified != $1.modified {
                return $0.modified > $1.modified
            }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
        return results
    }

    static func extractTitle(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096), !data.isEmpty else { return nil }
        // Lossy UTF-8 decoding prevents multibyte characters split at the 4096-byte boundary from failing.
        let prefix = String(decoding: data, as: UTF8.self)

        let (fmTitle, body) = splitFrontmatter(prefix)
        if let fmTitle, !fmTitle.isEmpty {
            return fmTitle
        }

        for rawLine in body.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("# ") {
                let heading = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty {
                    return heading
                }
            }
        }
        return nil
    }

    static func loadArticleBundle(from file: LocalMarkdownFile) -> SavedArticleBundle? {
        guard let raw = try? String(contentsOf: file.url, encoding: .utf8) else { return nil }
        let (fmTitle, body) = splitFrontmatter(raw)
        let digest = SHA256.hash(data: Data(file.url.path.utf8))
        let shortHash = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        let metadata = ArticleMetadata(
            id: "folder-\(shortHash)",
            title: fmTitle?.isEmpty == false ? fmTitle! : file.title,
            url: file.url.absoluteString,
            author: [],
            site: file.folderRoot.lastPathComponent,
            published: nil,
            saved: file.modified,
            conversion: .ok,
            missing: []
        )
        let parentURL = file.url.deletingLastPathComponent()
        return SavedArticleBundle(
            metadata: metadata,
            body: body,
            folderURL: parentURL,
            fileURL: file.url,
            assetsURL: parentURL
        )
    }

    static func splitFrontmatter(_ text: String) -> (title: String?, body: String) {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else {
            return (nil, text)
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 3 else { return (nil, text) }

        var closingIndex: Int?
        var title: String?
        for i in 1..<lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "---" {
                closingIndex = i
                break
            }
            if title == nil, trimmed.hasPrefix("title:") {
                let value = trimmed.dropFirst("title:".count)
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !value.isEmpty {
                    title = value
                }
            }
        }
        guard let end = closingIndex else { return (nil, text) }
        let body = lines[(end + 1)...].joined(separator: "\n")
        return (title, body)
    }
}
