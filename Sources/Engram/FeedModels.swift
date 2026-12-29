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
    /// Timestamp when Engram first fetched this article; falls back to `date` for legacy entries.
    var addedAt: Date?
    /// Timestamp when the article was marked read; `nil` means unread.
    /// This is the single source of truth so accidental bulk reads can be rolled back by time.
    var readAt: Date?
    var image: String?
    var excerpt: String?

    var read: Bool { readAt != nil }
    var key: String { feed + "\n" + id }
    var sortDate: Date { addedAt ?? date }

    /// Newest-first comparator based on first-seen time, breaking ties by published date and key.
    static func isNewerOrder(_ lhs: FeedArticle, _ rhs: FeedArticle) -> Bool {
        if lhs.sortDate != rhs.sortDate { return lhs.sortDate > rhs.sortDate }
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        return lhs.key < rhs.key
    }

    private enum CodingKeys: String, CodingKey {
        case id, feed, title, link, date, addedAt, readAt, image, excerpt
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
        addedAt: Date? = nil,
        readAt: Date? = nil,
        image: String? = nil,
        excerpt: String? = nil
    ) {
        self.id = id
        self.feed = feed
        self.title = title
        self.link = link
        self.date = date
        self.addedAt = addedAt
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
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt)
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
        try c.encodeIfPresent(addedAt, forKey: .addedAt)
        try c.encodeIfPresent(readAt, forKey: .readAt)
        try c.encodeIfPresent(image, forKey: .image)
        try c.encodeIfPresent(excerpt, forKey: .excerpt)
    }
}
