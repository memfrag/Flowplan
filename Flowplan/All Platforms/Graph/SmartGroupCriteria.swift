//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Foundation

/// A pure, `Sendable` description of what a ``SmartGroup`` matches.
///
/// Deliberately knows nothing about SwiftData or SwiftUI — it matches a ``SmartGroupCandidate``,
/// a plain value snapshot of a task — so the filter logic is trivially unit-testable and can be
/// evaluated per render without touching the model layer.
///
/// Criteria combine with **AND** across categories and **OR** within one: a group with two tags and
/// two states matches a task that has either tag *and* is in either state. An empty criterion means
/// "don't filter on this", so a group with nothing set matches everything.
nonisolated public struct SmartGroupCriteria: Sendable, Equatable {

    public var states: Set<TaskDisplayState>
    public var tags: [String]
    public var categories: [String]
    public var priorities: Set<TaskPriority>
    public var searchText: String
    public var dueWithinDays: Int?
    public var overdueOnly: Bool

    public init(
        states: Set<TaskDisplayState> = [],
        tags: [String] = [],
        categories: [String] = [],
        priorities: Set<TaskPriority> = [],
        searchText: String = "",
        dueWithinDays: Int? = nil,
        overdueOnly: Bool = false
    ) {
        self.states = states
        self.tags = tags
        self.categories = categories
        self.priorities = priorities
        self.searchText = searchText
        self.dueWithinDays = dueWithinDays
        self.overdueOnly = overdueOnly
    }

    /// Whether these criteria would filter anything out.
    public var isEmpty: Bool {
        states.isEmpty
            && tags.isEmpty
            && categories.isEmpty
            && priorities.isEmpty
            && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && dueWithinDays == nil
            && !overdueOnly
    }

    /// A short human-readable summary, e.g. "Ready · 2 tags · due in 7 days".
    public var summary: String {
        var parts: [String] = []
        if !states.isEmpty {
            parts.append(states.map(\.description).sorted().joined(separator: ", "))
        }
        if !priorities.isEmpty {
            parts.append(priorities.map(\.description).sorted().joined(separator: ", "))
        }
        if !tags.isEmpty {
            parts.append(tags.count == 1 ? "#\(tags[0])" : "\(tags.count) tags")
        }
        if !categories.isEmpty {
            parts.append(categories.count == 1 ? categories[0] : "\(categories.count) categories")
        }
        if overdueOnly {
            parts.append("overdue")
        } else if let dueWithinDays {
            parts.append(dueWithinDays == 0 ? "due today" : "due in \(dueWithinDays) days")
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            parts.append("“\(query)”")
        }
        return parts.isEmpty ? "Matches every task" : parts.joined(separator: " · ")
    }

    /// Whether `candidate` satisfies every non-empty criterion.
    public func matches(_ candidate: SmartGroupCandidate, today: Date) -> Bool {
        if !states.isEmpty, !states.contains(candidate.state) {
            return false
        }

        if !priorities.isEmpty {
            guard let priority = candidate.priority, priorities.contains(priority) else { return false }
        }

        if !tags.isEmpty {
            let wanted = Set(tags.map { $0.lowercased() })
            let has = Set(candidate.tags.map { $0.lowercased() })
            guard !wanted.isDisjoint(with: has) else { return false }
        }

        if !categories.isEmpty {
            let wanted = Set(categories.map { $0.lowercased() })
            guard let category = candidate.category?.lowercased(), wanted.contains(category) else {
                return false
            }
        }

        // `overdueOnly` and `dueWithinDays` are both about the deadline; overdue is the stricter of
        // the two, so it wins when both are set.
        if overdueOnly {
            guard candidate.isOverdue else { return false }
        } else if let dueWithinDays {
            guard let dueDate = candidate.dueDate else { return false }
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: today)
            guard let limit = calendar.date(byAdding: .day, value: dueWithinDays, to: start) else {
                return false
            }
            guard calendar.startOfDay(for: dueDate) <= limit else { return false }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty, !candidate.haystack.contains(query) {
            return false
        }

        return true
    }
}

/// The plain-value view of a task that ``SmartGroupCriteria`` matches against.
nonisolated public struct SmartGroupCandidate: Sendable {

    public var state: TaskDisplayState
    public var priority: TaskPriority?
    public var tags: [String]
    public var category: String?
    public var dueDate: Date?
    public var isOverdue: Bool
    /// Lowercased title/details/notes/category/tags, joined — precomputed so a text filter doesn't
    /// rebuild it per criterion.
    public var haystack: String

    public init(
        state: TaskDisplayState,
        priority: TaskPriority? = nil,
        tags: [String] = [],
        category: String? = nil,
        dueDate: Date? = nil,
        isOverdue: Bool = false,
        haystack: String = ""
    ) {
        self.state = state
        self.priority = priority
        self.tags = tags
        self.category = category
        self.dueDate = dueDate
        self.isOverdue = isOverdue
        self.haystack = haystack
    }
}
