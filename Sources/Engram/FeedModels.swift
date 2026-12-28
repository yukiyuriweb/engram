import Foundation

struct Feed: Codable, Sendable, Identifiable, Equatable {
    var id: String { url }
    var url: String
    var title: String
    var siteURL: String?
    var failures: Int?

    static let deadAfter = 3
    var looksDead: Bool { (failures ?? 0) >= Self.deadAfter }
}

struct FeedArticle: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var feed: String
    var title: String
    var link: String
    var date: Date
    /// Timestamp when the article was marked read; `nil` means unread.
    /// This is the single source of truth so accidental bulk reads can be rolled back by time.
    var readAt: Date?
    var image: String?
    var excerpt: String?

    var read: Bool { readAt != nil }
    var key: String { feed + "\n" + id }

    private enum CodingKeys: String, CodingKey {
        case id, feed, title, link, date, readAt, image, excerpt
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case read
    }

    init(
        id: String,
        feed: String,
        title: String,
        link: String,
        date: Date,
        readAt: Date? = nil,
        image: String? = nil,
        excerpt: String? = nil
    ) {
        self.id = id
        self.feed = feed
        self.title = title
        self.link = link
        self.date = date
        self.readAt = readAt
        self.image = image
        self.excerpt = excerpt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        feed = try c.decode(String.self, forKey: .feed)
        title = try c.decode(String.self, forKey: .title)
        link = try c.decode(String.self, forKey: .link)
        date = try c.decode(Date.self, forKey: .date)
        image = try c.decodeIfPresent(String.self, forKey: .image)
        excerpt = try c.decodeIfPresent(String.self, forKey: .excerpt)
        if let decodedReadAt = try c.decodeIfPresent(Date.self, forKey: .readAt) {
            readAt = decodedReadAt
        } else {
            let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
            let legacyRead = try legacy.decodeIfPresent(Bool.self, forKey: .read) ?? false
            // Migrate legacy boolean-only read state without claiming the article was read just now.
            readAt = legacyRead ? .distantPast : nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(feed, forKey: .feed)
        try c.encode(title, forKey: .title)
        try c.encode(link, forKey: .link)
        try c.encode(date, forKey: .date)
        try c.encodeIfPresent(readAt, forKey: .readAt)
        try c.encodeIfPresent(image, forKey: .image)
        try c.encodeIfPresent(excerpt, forKey: .excerpt)
    }
}
