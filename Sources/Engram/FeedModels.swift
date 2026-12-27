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
    var read: Bool
    var image: String?
    var excerpt: String?

    var key: String { feed + "\n" + id }
}
