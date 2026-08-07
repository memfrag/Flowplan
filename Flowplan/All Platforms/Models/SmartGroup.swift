//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Foundation
import SwiftData

/// A named, saved filter over a project's tasks, shown in the sidebar below the Focus rows.
///
/// Selecting one applies its criteria the same way a Focus row does: non-matching tasks are dimmed
/// on the graph and excluded from the list, board and timeline.
///
/// Criteria are stored as flat, defaulted properties rather than an encoded blob so they stay
/// queryable and survive schema evolution. An empty criterion means "don't filter on this", so a
/// group with nothing set matches every task.
@Model
public final class SmartGroup {

    // CloudKit-compatible: no unique constraint, every property optional or defaulted (see ``Plan``).
    public var id: UUID = UUID()

    public var name: String = ""

    /// An SF Symbol shown next to the group in the sidebar.
    public var icon: String = "line.3.horizontal.decrease.circle"

    /// Manual display order within the project's sidebar list; lower comes first.
    public var sortOrder: Int = 0

    // MARK: - Criteria

    /// Raw ``TaskDisplayState`` values to include. Empty means any state.
    public var stateValues: [String] = []

    /// Tags to match. A task matches if it carries **any** of these (case-insensitive).
    public var tags: [String] = []

    /// Categories to match, case-insensitive. Empty means any category.
    public var categories: [String] = []

    /// Raw ``TaskPriority`` values to include. Empty means any priority.
    public var priorityValues: [String] = []

    /// Free text matched against title, details, notes, category and tags. Empty means no text filter.
    public var searchText: String = ""

    /// When set, only tasks due within this many days from today (0 = due today or earlier).
    public var dueWithinDays: Int?

    /// When true, only tasks that are past their due date and not yet resolved.
    public var overdueOnly: Bool = false

    public var createdAt: Date = Date.now
    public var updatedAt: Date = Date.now

    /// The project this group belongs to. Inverse of ``Plan/smartGroups``.
    public var plan: Plan?

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "line.3.horizontal.decrease.circle",
        sortOrder: Int = 0,
        stateValues: [String] = [],
        tags: [String] = [],
        categories: [String] = [],
        priorityValues: [String] = [],
        searchText: String = "",
        dueWithinDays: Int? = nil,
        overdueOnly: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.sortOrder = sortOrder
        self.stateValues = stateValues
        self.tags = tags
        self.categories = categories
        self.priorityValues = priorityValues
        self.searchText = searchText
        self.dueWithinDays = dueWithinDays
        self.overdueOnly = overdueOnly
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Typed accessors over raw storage

extension SmartGroup {

    public var states: Set<TaskDisplayState> {
        get { Set(stateValues.compactMap(TaskDisplayState.init(rawValue:))) }
        set { stateValues = newValue.map(\.rawValue).sorted() }
    }

    public var priorities: Set<TaskPriority> {
        get { Set(priorityValues.compactMap(TaskPriority.init(rawValue:))) }
        set { priorityValues = newValue.map(\.rawValue).sorted() }
    }

    /// Whether this group would filter anything out at all.
    public var isEmpty: Bool {
        criteria.isEmpty
    }

    /// A pure, `Sendable` snapshot of the criteria, for matching without touching SwiftData.
    public var criteria: SmartGroupCriteria {
        SmartGroupCriteria(
            states: states,
            tags: tags,
            categories: categories,
            priorities: priorities,
            searchText: searchText,
            dueWithinDays: dueWithinDays,
            overdueOnly: overdueOnly
        )
    }

    public func touch() {
        updatedAt = .now
    }
}
