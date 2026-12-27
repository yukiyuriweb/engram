import CryptoKit
import Foundation

/// Normalizes http/https URLs and computes deterministic article IDs and folder slugs.
/// Only `#` fragments and `utm_*` query parameters are stripped; other query parameters are kept.
enum URLNormalizer {
    static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else {
            return nil
        }

        components.scheme = scheme
        components.host = host.lowercased()
        components.fragment = nil

        if let items = components.queryItems {
            let kept = items.filter { !$0.name.lowercased().hasPrefix("utm_") }
            components.queryItems = kept.isEmpty ? nil : kept
        }

        return components.string
    }

    /// First 8 lowercase hex characters of SHA-256 of the normalized URL.
    static func deterministicID(for normalizedURL: String) -> String {
        let digest = SHA256.hash(data: Data(normalizedURL.utf8))
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Produces a filesystem-safe, human-readable slug from a title or URL fallback.
    static func slug(from title: String, fallbackURL: String) -> String {
        let source = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (URL(string: fallbackURL)?.lastPathComponent ?? "article")
            : title

        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|#^[|].,;!'()[]{}@$&+=~`")
            .union(.controlCharacters)
            .union(.newlines)

        var cleaned = source.unicodeScalars.map { scalar -> String in
            if forbidden.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
                return "-"
            }
            return String(scalar)
        }.joined()

        cleaned = cleaned.replacingOccurrences(of: #"-+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
            .lowercased()

        if cleaned.isEmpty { cleaned = "article" }

        // Cap by UTF-8 bytes so Japanese titles stay well under filesystem limits.
        var result = ""
        var bytes = 0
        for char in cleaned {
            let size = char.utf8.count
            if bytes + size > 64 { break }
            result.append(char)
            bytes += size
        }
        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return trimmed.isEmpty ? "article" : trimmed
    }
}
