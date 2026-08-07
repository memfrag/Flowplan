//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Testing
import Foundation
@testable import Flowplan

/// Tests for the pure smart-group filter engine.
struct SmartGroupTests {

    private let today = Date(timeIntervalSince1970: 1_770_000_000) // fixed, so "due in N days" is stable

    private func candidate(
        state: TaskDisplayState = .readyToStart,
        priority: TaskPriority? = nil,
        tags: [String] = [],
        category: String? = nil,
        dueIn days: Int? = nil,
        isOverdue: Bool = false,
        text: String = ""
    ) -> SmartGroupCandidate {
        SmartGroupCandidate(
            state: state,
            priority: priority,
            tags: tags,
            category: category,
            dueDate: days.map { Calendar.current.date(byAdding: .day, value: $0, to: today)! },
            isOverdue: isOverdue,
            haystack: text.lowercased()
        )
    }

    @Test func emptyCriteriaMatchEverything() {
        let criteria = SmartGroupCriteria()
        #expect(criteria.isEmpty)
        #expect(criteria.matches(candidate(), today: today))
        #expect(criteria.matches(candidate(state: .closed, priority: .low), today: today))
        #expect(criteria.summary == "Matches every task")
    }

    @Test func statesAreOredWithinTheCriterion() {
        let criteria = SmartGroupCriteria(states: [.readyToStart, .inProgress])
        #expect(criteria.matches(candidate(state: .readyToStart), today: today))
        #expect(criteria.matches(candidate(state: .inProgress), today: today))
        #expect(!criteria.matches(candidate(state: .done), today: today))
        #expect(!criteria.isEmpty)
    }

    @Test func criteriaAreAndedAcrossCategories() {
        // Ready AND tagged "backend".
        let criteria = SmartGroupCriteria(states: [.readyToStart], tags: ["backend"])
        #expect(criteria.matches(candidate(state: .readyToStart, tags: ["backend"]), today: today))
        #expect(!criteria.matches(candidate(state: .readyToStart, tags: ["ui"]), today: today))
        #expect(!criteria.matches(candidate(state: .done, tags: ["backend"]), today: today))
    }

    @Test func tagAndCategoryMatchingIsCaseInsensitive() {
        let criteria = SmartGroupCriteria(tags: ["BackEnd"], categories: ["INFRA"])
        #expect(criteria.matches(candidate(tags: ["backend", "x"], category: "infra"), today: today))
        #expect(!criteria.matches(candidate(tags: ["backend"], category: "ui"), today: today))
    }

    @Test func aTaskWithNoPriorityNeverMatchesAPriorityFilter() {
        let criteria = SmartGroupCriteria(priorities: [.high])
        #expect(criteria.matches(candidate(priority: .high), today: today))
        #expect(!criteria.matches(candidate(priority: nil), today: today))
    }

    @Test func dueWithinDaysIncludesEarlierDatesAndExcludesUndated() {
        let criteria = SmartGroupCriteria(dueWithinDays: 7)
        #expect(criteria.matches(candidate(dueIn: 3), today: today))
        #expect(criteria.matches(candidate(dueIn: 7), today: today))
        #expect(criteria.matches(candidate(dueIn: -2), today: today), "already-due tasks are within 7 days")
        #expect(!criteria.matches(candidate(dueIn: 30), today: today))
        #expect(!criteria.matches(candidate(dueIn: nil), today: today), "no due date can't be due soon")
    }

    @Test func overdueWinsOverDueWithinWhenBothSet() {
        let criteria = SmartGroupCriteria(dueWithinDays: 30, overdueOnly: true)
        #expect(criteria.matches(candidate(dueIn: -1, isOverdue: true), today: today))
        // Due in 3 days is within 30, but not overdue — the stricter criterion applies.
        #expect(!criteria.matches(candidate(dueIn: 3, isOverdue: false), today: today))
    }

    @Test func textFilterMatchesThePrecomputedHaystack() {
        let criteria = SmartGroupCriteria(searchText: "  Migration  ")
        #expect(criteria.matches(candidate(text: "Database migration plan"), today: today))
        #expect(!criteria.matches(candidate(text: "Unrelated work"), today: today))
    }

    @Test func summaryDescribesTheActiveCriteriaOnly() {
        let criteria = SmartGroupCriteria(states: [.readyToStart], tags: ["backend"], overdueOnly: true)
        let summary = criteria.summary
        #expect(summary.contains("#backend"))
        #expect(summary.contains("overdue"))
        #expect(!summary.contains("due in"))
    }
}
