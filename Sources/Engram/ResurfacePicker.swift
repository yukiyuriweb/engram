import Foundation

struct ResurfaceState: Codable, Sendable, Equatable {
    var weekStart: Date
    var ids: [String]
    var cycleShownIDs: Set<String>
}

/// Selects up to three unread articles saved at least 30 days ago strictly at random.
/// Never consults reading history or interest signals.
enum ResurfacePicker {
    static let minimumAge: TimeInterval = 30 * 24 * 60 * 60
    static let countPerWeek = 3

    static func weekStart(for date: Date, calendar: Calendar = .current) -> Date {
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: components) ?? calendar.startOfDay(for: date)
    }

    static func eligibleArticles(
        from articles: [SavedArticleBundle],
        progress: [String: ArticleProgress],
        now: Date
    ) -> [SavedArticleBundle] {
        articles.filter { bundle in
            let status = progress[bundle.id]?.status ?? .unread
            return status != .finished && now.timeIntervalSince(bundle.metadata.saved) >= minimumAge
        }
    }

    static func select<R: RandomNumberGenerator>(
        from articles: [SavedArticleBundle],
        progress: [String: ArticleProgress],
        current: ResurfaceState?,
        now: Date = Date(),
        calendar: Calendar = .current,
        using rng: inout R
    ) -> ResurfaceState {
        let thisWeek = weekStart(for: now, calendar: calendar)
        let eligible = eligibleArticles(from: articles, progress: progress, now: now)
        let eligibleIDs = Set(eligible.map(\.id))

        if let current, current.weekStart == thisWeek {
            let kept = current.ids.filter { eligibleIDs.contains($0) }
            let prunedCycle = current.cycleShownIDs.intersection(eligibleIDs)
            return ResurfaceState(weekStart: thisWeek, ids: kept, cycleShownIDs: prunedCycle)
        }

        var shown = (current?.cycleShownIDs ?? []).intersection(eligibleIDs)
        var pool = eligible.map(\.id).filter { !shown.contains($0) }

        if pool.isEmpty && !eligible.isEmpty {
            shown.removeAll()
            pool = eligible.map(\.id)
        }

        if pool.count > 1 {
            for i in stride(from: pool.count - 1, through: 1, by: -1) {
                let j = Int.random(in: 0...i, using: &rng)
                pool.swapAt(i, j)
            }
        }

        let picked = Array(pool.prefix(countPerWeek))
        shown.formUnion(picked)
        return ResurfaceState(weekStart: thisWeek, ids: picked, cycleShownIDs: shown)
    }
}
