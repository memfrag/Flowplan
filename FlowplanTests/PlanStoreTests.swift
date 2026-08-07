//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Testing
import Foundation
import CoreGraphics
import SwiftData
@testable import Flowplan

/// Tests for `PlanStore` mutations and validation, against an in-memory container.
@MainActor
struct PlanStoreTests {

    /// Runs `body` with a freshly built in-memory store, keeping the backing `ModelContainer`
    /// alive for the whole body. `container.mainContext` does *not* retain its container, so a
    /// discarded container would deallocate and invalidate the context mid-test.
    private func withStore(_ body: (PlanStore) throws -> Void) rethrows {
        let container = AppEnvironment.makeModelContainer(inMemory: true)
        let store = PlanStore(modelContext: container.mainContext)
        try withExtendedLifetime(container) {
            try body(store)
        }
    }

    @Test func createTaskAssignsIncrementingNumbers() {
        withStore { store in
            let plan = store.createPlan(title: "P")

            let a = store.createTask(in: plan, title: "A", at: .zero)
            let b = store.createTask(in: plan, title: "B", at: .zero)

            #expect(a.number == 1)
            #expect(b.number == 2)
            #expect(plan.nextTaskNumber == 3)
            #expect(plan.tasks.count == 2)
        }
    }

    @Test func deleteTaskAlsoDeletesReferencingDependencies() throws {
        try withStore { store in
            let plan = store.createPlan(title: "P")
            let a = store.createTask(in: plan, title: "A", at: .zero)
            let b = store.createTask(in: plan, title: "B", at: .zero)
            try store.createDependency(in: plan, from: a, to: b)

            store.deleteTask(a)

            #expect(plan.tasks.count == 1)
            #expect(plan.dependencies.isEmpty)
        }
    }

    @Test func createDependencyRejectsSelfDuplicateAndCycle() throws {
        try withStore { store in
            let plan = store.createPlan(title: "P")
            let a = store.createTask(in: plan, title: "A", at: .zero)
            let b = store.createTask(in: plan, title: "B", at: .zero)

            #expect(throws: DependencyValidationError.selfDependency) {
                try store.createDependency(in: plan, from: a, to: a)
            }

            try store.createDependency(in: plan, from: a, to: b)
            #expect(throws: DependencyValidationError.duplicate) {
                try store.createDependency(in: plan, from: a, to: b)
            }
            // b already depends on a; a -> ... makes a depend on b would cycle.
            #expect(throws: DependencyValidationError.cycle) {
                try store.createDependency(in: plan, from: b, to: a)
            }
        }
    }

    @Test func updateTaskDistinguishesUnchangedFromCleared() {
        withStore { store in
            let plan = store.createPlan(title: "P")
            let task = store.createTask(in: plan, title: "A", at: .zero)
            store.updateTask(task, priority: .some(.high))
            #expect(task.priority == .high)

            // nil = leave unchanged
            store.updateTask(task, title: "Renamed")
            #expect(task.priority == .high)
            #expect(task.title == "Renamed")

            // .some(nil) = clear
            store.updateTask(task, priority: .some(nil))
            #expect(task.priority == nil)
        }
    }

    @Test func commentsAddAndDelete() {
        withStore { store in
            let plan = store.createPlan(title: "P")
            let task = store.createTask(in: plan, title: "A", at: .zero)

            let comment = store.addComment("Found the bug", author: "user", to: task)
            #expect(task.comments.count == 1)

            store.deleteComment(comment)
            #expect(task.comments.isEmpty)
        }
    }

    @Test func deleteClosedTasksRemovesOnlyClosedAndTheirEdges() throws {
        try withStore { store in
            let plan = store.createPlan(title: "P")
            let open = store.createTask(in: plan, title: "Open", at: .zero)
            let closed = store.createTask(in: plan, title: "Closed", at: .zero)
            try store.createDependency(in: plan, from: closed, to: open)
            store.setProgress(.closed, for: closed)

            let removed = store.deleteClosedTasks(in: plan)

            #expect(removed == 1)
            #expect(plan.tasks.map(\.id) == [open.id])
            #expect(plan.dependencies.isEmpty)
        }
    }

    @Test func createPlanAssignsIncreasingSortOrderAndReorderPersists() {
        withStore { store in
            let a = store.createPlan(title: "A")
            let b = store.createPlan(title: "B")
            let c = store.createPlan(title: "C")
            #expect(a.sortOrder == 0 && b.sortOrder == 1 && c.sortOrder == 2)
            #expect(store.allPlans().map(\.title) == ["A", "B", "C"])

            // Move C to the front.
            store.reorderPlans([c, a, b])
            #expect(c.sortOrder == 0 && a.sortOrder == 1 && b.sortOrder == 2)
            #expect(store.allPlans().map(\.title) == ["C", "A", "B"])
        }
    }

    @Test func plansAreOrderedByGroupWithUngroupedFirst() {
        withStore { store in
            let loose = store.createPlan(title: "Loose")
            let work1 = store.createPlan(title: "Work 1")
            let home = store.createPlan(title: "Home")
            let work2 = store.createPlan(title: "Work 2")

            store.setGroup("Work", for: work1)
            store.setGroup("Home", for: home)
            store.setGroup("Work", for: work2)

            // Ungrouped ("") sorts ahead of everything; groups are alphabetical; within a group the
            // manual sort order applies.
            #expect(store.allPlans().map(\.title) == ["Loose", "Home", "Work 1", "Work 2"])
            #expect(loose.group.isEmpty)
        }
    }

    @Test func setGroupMovesPlanToEndOfItsNewGroup() {
        withStore { store in
            let first = store.createPlan(title: "First")
            let second = store.createPlan(title: "Second")
            store.setGroup("G", for: first)
            store.setGroup("G", for: second)

            // "First" was created earlier, but joining a group sends a project to the group's end,
            // so re-adding it puts it after "Second" rather than wedging it back in front.
            store.setGroup("", for: first)
            store.setGroup("G", for: first)
            #expect(store.allPlans().map(\.title) == ["Second", "First"])
        }
    }

    @Test func reorderWithinGroupLeavesOtherGroupsIntact() {
        withStore { store in
            let a = store.createPlan(title: "A")
            let b = store.createPlan(title: "B")
            let x = store.createPlan(title: "X")
            let y = store.createPlan(title: "Y")
            for plan in [a, b] { store.setGroup("Alpha", for: plan) }
            for plan in [x, y] { store.setGroup("Beta", for: plan) }
            #expect(store.allPlans().map(\.title) == ["A", "B", "X", "Y"])

            // Swapping within Beta must not disturb Alpha — this is what the Project Manager's
            // section-relative `.onMove` produces once it rebuilds the full display order.
            store.reorderPlans([a, b, y, x])
            #expect(store.allPlans().map(\.title) == ["A", "B", "Y", "X"])
        }
    }

    @Test func planFilterMatchesTitleAndGroupCaseInsensitively() {
        withStore { store in
            let plan = store.createPlan(title: "Flowplan")
            store.setGroup("Side Projects", for: plan)

            #expect(plan.matches(query: "flow"))       // title, case-insensitive
            #expect(plan.matches(query: "SIDE"))       // group, case-insensitive
            #expect(plan.matches(query: "  plan  "))   // surrounding whitespace ignored
            #expect(plan.matches(query: ""))           // empty query matches everything
            #expect(plan.matches(query: "   "))        // as does whitespace-only
            #expect(!plan.matches(query: "archive"))   // no match in title or group
        }
    }

    @Test func backfillPlanOrderNumbersLegacyPlansByCreation() {
        withStore { store in
            // Simulate legacy plans that predate the ordering feature: all at the default 0.
            let a = store.createPlan(title: "A")
            let b = store.createPlan(title: "B")
            let c = store.createPlan(title: "C")
            for plan in [a, b, c] { plan.sortOrder = 0 }
            store.save()

            store.backfillPlanOrder()
            #expect(store.allPlans().map(\.title) == ["A", "B", "C"]) // creation order preserved
            #expect(Set([a, b, c].map(\.sortOrder)) == Set([0, 1, 2]))

            // Idempotent + non-destructive: a real order is left alone.
            store.reorderPlans([c, b, a])
            store.backfillPlanOrder()
            #expect(store.allPlans().map(\.title) == ["C", "B", "A"])
        }
    }

    @Test func backfillTaskNumbersIsIdempotent() {
        withStore { store in
            let plan = store.createPlan(title: "P")
            _ = store.createTask(in: plan, title: "A", at: .zero)
            _ = store.createTask(in: plan, title: "B", at: .zero)

            let numbersBefore = plan.tasks.map(\.number).sorted()
            store.backfillTaskNumbers()
            store.backfillTaskNumbers()
            #expect(plan.tasks.map(\.number).sorted() == numbersBefore)
        }
    }

    /// A stale CloudKit import can roll `nextTaskNumber` backwards (it is last-writer-wins — CloudKit
    /// forbids unique constraints), which used to hand out a number that was already taken.
    @Test func creatingATaskNeverReusesANumberAfterTheCounterRollsBack() {
        withStore { store in
            let plan = store.createPlan(title: "P")
            let a = store.createTask(in: plan, title: "A", at: .zero)
            let b = store.createTask(in: plan, title: "B", at: .zero)
            #expect([a.number, b.number] == [1, 2] as [Int])

            // Simulate the import clobbering the counter with an older value.
            plan.nextTaskNumber = 1

            let c = store.createTask(in: plan, title: "C", at: .zero)
            #expect(c.number == 3)
            #expect(Set(plan.tasks.map(\.number)).count == plan.tasks.count)
        }
    }

    @Test func backfillRenumbersDuplicatesKeepingTheOldest() {
        withStore { store in
            let plan = store.createPlan(title: "P")
            let a = store.createTask(in: plan, title: "A", at: .zero)
            let b = store.createTask(in: plan, title: "B", at: .zero)
            let c = store.createTask(in: plan, title: "C", at: .zero)
            // Force the collision the rolled-back counter produced: B and C both land on A's number.
            b.number = a.number
            c.number = a.number
            // ...and make creation order unambiguous.
            b.createdAt = a.createdAt.addingTimeInterval(1)
            c.createdAt = a.createdAt.addingTimeInterval(2)

            store.backfillTaskNumbers()

            // The oldest keeps the contested number. The newer two move to the end, in creation
            // order — past the counter's high-water mark (4), never onto 2 and 3, which numbers that
            // have already been handed out once and must not be reused.
            #expect(a.number == 1)
            #expect(b.number == 4)
            #expect(c.number == 5)
            #expect(Set(plan.tasks.map(\.number)).count == 3)
            #expect(plan.nextTaskNumber == 6)

            // Still idempotent once repaired.
            store.backfillTaskNumbers()
            #expect([a.number, b.number, c.number] == [1, 4, 5] as [Int])
        }
    }
}
