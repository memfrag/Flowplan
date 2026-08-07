//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import Observation

/// Which central view is shown for the active plan.
public enum PlanViewMode: String, CaseIterable, Sendable {
    case graph
    case list
    case board
    case timeline

    var title: String {
        switch self {
        case .graph: "Graph View"
        case .list: "List View"
        case .board: "Board View"
        case .timeline: "Timeline View"
        }
    }

    var systemImage: String {
        switch self {
        case .graph: "point.3.connected.trianglepath.dotted"
        case .list: "list.bullet"
        case .board: "rectangle.split.3x1"
        case .timeline: "calendar.day.timeline.left"
        }
    }
}

/// A simple, identifiable alert payload (validation errors, blocked-start messages — spec §16).
public struct PlanAlert: Identifiable {
    public let id = UUID()
    public var title: String
    public var message: String
}

/// View state and actions for the active plan (spec §20.2).
///
/// Owns selection, search, filters, and canvas transform, and routes all mutations through
/// ``PlanStore`` so validation and persistence stay centralised.
@Observable @MainActor
public final class PlanViewModel {

    // MARK: - Dependencies

    @ObservationIgnored
    public weak var store: PlanStore?

    /// The plan currently being viewed/edited.
    public var plan: Plan? {
        didSet {
            guard plan?.id != oldValue?.id else { return }
            planDidChange()
            // Each plan remembers its own canvas pan/zoom, so switching projects doesn't inherit the
            // previous project's viewport (which is disorienting). Save the outgoing plan's position
            // and restore the incoming plan's, defaulting to origin/100% for a plan not seen yet.
            if let oldID = oldValue?.id {
                savedViewports[oldID] = (canvasOffset, zoomScale)
            }
            if let newID = plan?.id, let saved = savedViewports[newID] {
                canvasOffset = saved.offset
                zoomScale = saved.zoom
            } else {
                canvasOffset = .zero
                zoomScale = 1.0
            }
        }
    }

    // MARK: - UI state

    /// When true, the detail area shows the Overview dashboard instead of the graph/list.
    /// Any change of ``viewMode`` (via the sidebar, commands, or actions) leaves the overview.
    public var showOverview: Bool = false

    public var viewMode: PlanViewMode = .graph {
        didSet {
            showOverview = false
            if viewMode != .graph { showCriticalPath = false }
        }
    }

    /// Clearing the plan must drop any smart group selected in it — its criteria belong to that
    /// project and its id would otherwise dangle.
    private func planDidChange() {
        clearSmartGroup()
    }
    /// The set of currently selected tasks. Multi-selection is driven by shift-clicking cards or
    /// shift-dragging a marquee on the canvas.
    public var selectedTaskIDs: Set<UUID> = []

    /// The sole selected task, when exactly one is selected — used by single-task UI (the inspector,
    /// the list's selection binding, "Edit Title"). `nil` when zero or multiple tasks are selected.
    public var selectedTaskID: UUID? {
        selectedTaskIDs.count == 1 ? selectedTaskIDs.first : nil
    }

    public var selectedDependencyID: UUID?
    public var editingTaskID: UUID?
    public var searchText: String = ""

    /// Presents (and focuses) the toolbar search field — bound to `.searchable`, set by ⌘F.
    public var isSearchPresented: Bool = false

    /// Presents the command palette overlay (⌘K).
    public var isCommandPalettePresented: Bool = false

    /// Highlights the critical path on the graph (dims off-path tasks) when true.
    public var showCriticalPath: Bool = false

    /// Drives the "delete all closed tasks" confirmation dialog.
    public var confirmingDeleteClosedTasks: Bool = false

    /// Focus filters; when non-empty, non-matching tasks are dimmed (spec §11.2).
    public var activeFilters: Set<TaskDisplayState> = []

    /// The smart group currently applied, if any. Filters alongside ``activeFilters`` and
    /// ``searchText`` — selecting one from the sidebar clears the Focus filter and vice versa, so
    /// only one saved filter is ever in force.
    public var activeSmartGroupID: UUID?

    /// The active smart group's criteria, resolved once so `matches(_:displayState:)` doesn't walk
    /// the plan's groups per task.
    @ObservationIgnored
    private var cachedCriteria: (id: UUID, criteria: SmartGroupCriteria)?

    public var activeSmartGroup: SmartGroup? {
        guard let activeSmartGroupID else { return nil }
        return plan?.smartGroups.first { $0.id == activeSmartGroupID }
    }

    public var zoomScale: CGFloat = 1.0
    public var canvasOffset: CGSize = .zero

    /// Per-plan saved canvas viewport (pan offset + zoom), so switching projects restores each
    /// project's own position instead of carrying over the previous one. In-memory for the session.
    @ObservationIgnored
    private var savedViewports: [UUID: (offset: CGSize, zoom: CGFloat)] = [:]

    /// The content-space point at the centre of the current graph viewport, updated by the canvas.
    /// New tasks created via the menu are placed here.
    @ObservationIgnored
    public var lastViewportCenter: CGPoint = CGPoint(x: 400, y: 300)

    public var activeAlert: PlanAlert?
    public var toastMessage: String?

    public init() {}

    public func configure(store: PlanStore) {
        self.store = store
    }

    // MARK: - Derived lookups

    /// Every task in the plan, in a stable creation order.
    ///
    /// - Important: This **sorts on every access**. Never call it per frame or per row — profiling a
    ///   canvas drag showed `sort(by:)` and `_insertionSort` among the hottest frames in the app,
    ///   because the canvas re-derived this on every drag event. Use ``RenderSnapshot/orderedTasks``
    ///   when an ordered list is needed, or ``unorderedTasks`` when order is irrelevant.
    public var tasks: [PlanTask] {
        (plan?.tasks ?? []).sorted { $0.createdAt < $1.createdAt }
    }

    /// The plan's tasks in whatever order SwiftData hands them back.
    ///
    /// For filters, counts and hit tests, where the sort in ``tasks`` would be wasted work.
    public var unorderedTasks: [PlanTask] {
        plan?.tasks ?? []
    }

    public var selectedTask: PlanTask? {
        guard let selectedTaskID else { return nil }
        return plan?.task(id: selectedTaskID)
    }

    /// Every currently selected task, in the plan's stable order.
    public var selectedTasks: [PlanTask] {
        tasks.filter { selectedTaskIDs.contains($0.id) }
    }

    public func isSelected(_ taskID: UUID) -> Bool {
        selectedTaskIDs.contains(taskID)
    }

    public func task(id: UUID) -> PlanTask? {
        plan?.task(id: id)
    }

    public func displayState(of task: PlanTask) -> TaskDisplayState {
        plan?.graph.displayState(of: task.id) ?? .readyToStart
    }

    public func blockers(of task: PlanTask) -> [PlanTask] {
        guard let plan else { return [] }
        return plan.graph.blockerIDs(of: task.id).compactMap { plan.task(id: $0) }
    }

    public func prerequisites(of task: PlanTask) -> [PlanTask] {
        guard let plan else { return [] }
        return plan.graph.prerequisiteIDs(of: task.id).compactMap { plan.task(id: $0) }
    }

    public func dependents(of task: PlanTask) -> [PlanTask] {
        guard let plan else { return [] }
        return plan.graph.dependentIDs(of: task.id).compactMap { plan.task(id: $0) }
    }

    public func unlockedByCompleting(_ task: PlanTask) -> [PlanTask] {
        guard let plan else { return [] }
        return plan.graph.unlockedByCompleting(task.id).compactMap { plan.task(id: $0) }
    }

    /// Whether a task matches the current search + filter state (used for dimming).
    public func matchesFilters(_ task: PlanTask) -> Bool {
        matches(task, displayState: displayState(of: task))
    }

    /// Filter/search match using an already-computed display state (avoids rebuilding the graph).
    public func matches(_ task: PlanTask, displayState: TaskDisplayState) -> Bool {
        if !activeFilters.isEmpty, !activeFilters.contains(displayState) {
            return false
        }

        if let criteria = activeCriteria, !criteria.isEmpty {
            let candidate = SmartGroupCandidate(
                state: displayState,
                priority: task.priority,
                tags: task.tags,
                category: task.category,
                dueDate: task.dueDate,
                isOverdue: task.isOverdue,
                haystack: Self.haystack(for: task)
            )
            guard criteria.matches(candidate, today: .now) else { return false }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return true }
        return Self.haystack(for: task).contains(query)
    }

    /// The active smart group's criteria, memoised by group id so selecting a group doesn't re-derive
    /// them for every task on every render.
    private var activeCriteria: SmartGroupCriteria? {
        guard let id = activeSmartGroupID else { return nil }
        if let cachedCriteria, cachedCriteria.id == id { return cachedCriteria.criteria }
        guard let group = plan?.smartGroups.first(where: { $0.id == id }) else { return nil }
        let criteria = group.criteria
        cachedCriteria = (id, criteria)
        return criteria
    }

    /// Invalidates the memoised criteria. Call after editing the active group.
    public func smartGroupCriteriaDidChange() {
        cachedCriteria = nil
    }

    private static func haystack(for task: PlanTask) -> String {
        ([task.title, task.details, task.notes, task.category ?? ""] + task.tags)
            .joined(separator: " ")
            .lowercased()
    }

    // MARK: - Render snapshot

    /// A per-render snapshot of everything the graph canvas needs, computed from a single
    /// `TaskGraph` build and one sorted pass — so the canvas doesn't rebuild the graph per card
    /// or do O(N) id lookups per edge on every frame.
    /// Everything a task card draws, as plain values.
    ///
    /// Card views take this rather than the `PlanTask` itself so they can be `Equatable`: comparing
    /// two references to the same `@Model` can never detect a change (both sides are literally the
    /// same object), so a card holding a `PlanTask` cannot be equatable-gated without going stale.
    public struct CardContent: Equatable {
        public var title: String
        public var hasDetails: Bool
        public var hasNotes: Bool
        public var category: String?
        public var estimateText: String?
        public var isHighPriority: Bool

        public init(task: PlanTask) {
            title = task.title
            hasDetails = !task.details.isEmpty
            hasNotes = !task.notes.isEmpty
            category = task.category
            estimateText = task.estimate?.displayText
            isHighPriority = task.priority == .high
        }
    }

    public struct RenderSnapshot {
        public var orderedTasks: [PlanTask]
        public var taskByID: [UUID: PlanTask]
        public var displayStateByID: [UUID: TaskDisplayState]
        public var numberByID: [UUID: Int]
        public var contentByID: [UUID: CardContent] = [:]

        public func displayState(of task: PlanTask) -> TaskDisplayState {
            displayStateByID[task.id] ?? .readyToStart
        }

        public func number(of task: PlanTask) -> Int {
            numberByID[task.id] ?? 0
        }

        public func content(of task: PlanTask) -> CardContent {
            contentByID[task.id] ?? CardContent(task: task)
        }
    }

    public func renderSnapshot() -> RenderSnapshot {
        guard let plan else {
            return RenderSnapshot(orderedTasks: [], taskByID: [:], displayStateByID: [:], numberByID: [:])
        }
        // The graph is built from *all* tasks (so closed prerequisites are known to be resolved),
        // but closed tasks — and the edges touching them — are hidden from the graph canvas.
        let graph = plan.graph
        let visible = tasks.filter { $0.progress != .closed }
        var taskByID: [UUID: PlanTask] = [:]
        var displayStateByID: [UUID: TaskDisplayState] = [:]
        var numberByID: [UUID: Int] = [:]
        var contentByID: [UUID: CardContent] = [:]
        taskByID.reserveCapacity(visible.count)
        contentByID.reserveCapacity(visible.count)
        for task in visible {
            taskByID[task.id] = task
            displayStateByID[task.id] = graph.displayState(of: task.id)
            numberByID[task.id] = task.number
            contentByID[task.id] = CardContent(task: task)
        }
        return RenderSnapshot(
            orderedTasks: visible,
            taskByID: taskByID,
            displayStateByID: displayStateByID,
            numberByID: numberByID,
            contentByID: contentByID
        )
    }

    public func count(of state: TaskDisplayState) -> Int {
        guard let plan else { return 0 }
        let graph = plan.graph
        return plan.tasks.filter { graph.displayState(of: $0.id) == state }.count
    }

    /// Derived display states for every task in the plan, keyed by id, from a **single** graph build.
    ///
    /// Views that show a state per row should use this rather than calling ``displayState(of:)`` in a
    /// loop — each of those calls rebuilds the whole graph.
    public func displayStates() -> [UUID: TaskDisplayState] {
        guard let plan else { return [:] }
        let graph = plan.graph
        var states: [UUID: TaskDisplayState] = [:]
        states.reserveCapacity(plan.tasks.count)
        for task in plan.tasks {
            states[task.id] = graph.displayState(of: task.id)
        }
        return states
    }

    /// Whether the plan has any task the graph canvas would draw (closed tasks are hidden).
    /// Cheaper than building a whole ``RenderSnapshot`` just to ask if it is empty.
    public var hasVisibleTasks: Bool {
        (plan?.tasks ?? []).contains { $0.progress != .closed }
    }

    // MARK: - Task relations

    /// Everything the inspector needs to know about one task's place in the dependency graph,
    /// derived from a **single** ``TaskGraph`` build.
    ///
    /// The inspector's body re-runs on every keystroke (typing touches `updatedAt`, which it
    /// displays), and the individual `blockers`/`prerequisites`/`dependents`/`displayState` accessors
    /// each rebuild the graph from scratch — so asking them one by one made typing quadratic in the
    /// size of the plan.
    public struct TaskRelations {
        public var state: TaskDisplayState = .readyToStart
        public var blockers: [PlanTask] = []
        public var prerequisites: [PlanTask] = []
        public var dependents: [PlanTask] = []
        public var unlocked: [PlanTask] = []
        public var candidatePrerequisites: [PlanTask] = []

        /// Display states for every task mentioned above, so rows don't re-derive them.
        public var stateByID: [UUID: TaskDisplayState] = [:]

        public func state(of task: PlanTask) -> TaskDisplayState {
            stateByID[task.id] ?? .readyToStart
        }
    }

    public func relations(of task: PlanTask) -> TaskRelations {
        guard let plan else { return TaskRelations() }
        let graph = plan.graph
        let taskByID = Dictionary(plan.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func resolve(_ ids: [UUID]) -> [PlanTask] { ids.compactMap { taskByID[$0] } }

        // A candidate would create a cycle exactly when it is reachable from `task` by following
        // dependency edges, so one traversal vets the whole list — rather than one cycle-detecting
        // traversal per candidate.
        let wouldCycle = graph.reachableIDs(from: task.id)
        let existingPrerequisites = Set(graph.prerequisiteIDs(of: task.id))

        var relations = TaskRelations(
            state: graph.displayState(of: task.id),
            blockers: resolve(graph.blockerIDs(of: task.id)),
            prerequisites: resolve(graph.prerequisiteIDs(of: task.id)),
            dependents: resolve(graph.dependentIDs(of: task.id)),
            unlocked: resolve(graph.unlockedByCompleting(task.id)),
            candidatePrerequisites: tasks.filter {
                !wouldCycle.contains($0.id) && !existingPrerequisites.contains($0.id)
            }
        )
        for related in relations.blockers + relations.prerequisites + relations.dependents + relations.unlocked {
            relations.stateByID[related.id] = graph.displayState(of: related.id)
        }
        return relations
    }

    // MARK: - Selection

    /// Replaces the selection with a single task (or clears it when `nil`).
    public func selectTask(_ taskID: UUID?) {
        selectedTaskIDs = taskID.map { [$0] } ?? []
        selectedDependencyID = nil
    }

    /// Replaces the selection with an explicit set of tasks (used by the marquee).
    public func setSelectedTasks(_ ids: Set<UUID>) {
        selectedTaskIDs = ids
        if !ids.isEmpty { selectedDependencyID = nil }
    }

    /// Adds or removes a task from the selection (shift-click).
    public func toggleSelection(_ taskID: UUID) {
        if selectedTaskIDs.contains(taskID) {
            selectedTaskIDs.remove(taskID)
        } else {
            selectedTaskIDs.insert(taskID)
        }
        selectedDependencyID = nil
    }

    public func selectDependency(_ dependencyID: UUID?) {
        selectedDependencyID = dependencyID
        selectedTaskIDs = []
    }

    /// Shows the Overview dashboard and clears any active focus filter.
    public func openOverview() {
        activeFilters = []
        clearSmartGroup()
        showOverview = true
    }

    /// Focuses a single display state — graph (dimming non-matches) or list for Closed.
    public func focus(on state: TaskDisplayState) {
        clearSmartGroup()
        activeFilters = [state]
        viewMode = (state == .closed) ? .list : .graph
    }

    /// Applies a saved filter. Mutually exclusive with the Focus rows, so only one saved filter is
    /// ever in force and the sidebar selection always reflects what's actually applied.
    public func applySmartGroup(_ group: SmartGroup) {
        activeFilters = []
        cachedCriteria = nil
        activeSmartGroupID = group.id
        showOverview = false
    }

    public func clearSmartGroup() {
        activeSmartGroupID = nil
        cachedCriteria = nil
    }

    /// Selects a task and reveals it on the graph (leaving the overview/list).
    public func openTaskInGraph(_ task: PlanTask) {
        viewMode = .graph
        selectTask(task.id)
    }

    public func clearSelection() {
        selectedTaskIDs = []
        selectedDependencyID = nil
        editingTaskID = nil
    }

    // MARK: - Task actions

    @discardableResult
    public func createTask(at position: CGPoint) -> PlanTask? {
        guard let store, let plan else { return nil }
        guard store.isLive(plan) else {
            presentDeletedPlanAlert()
            return nil
        }
        let task = store.createTask(in: plan, at: position)
        selectTask(task.id)
        editingTaskID = task.id
        return task
    }

    /// Recovers from acting on a project that was deleted underneath us (typically a deletion synced
    /// from another device): drop the stale reference so `ensureActivePlan` can pick a live project,
    /// and explain why the action did nothing.
    private func presentDeletedPlanAlert() {
        plan = nil
        clearSelection()
        activeAlert = PlanAlert(
            title: "This project is no longer available",
            message: "It was deleted, possibly on another device."
        )
    }

    /// Creates a task at the centre of the current graph viewport (used by the New Task menu item).
    @discardableResult
    public func createTaskAtViewportCenter() -> PlanTask? {
        viewMode = .graph
        return createTask(at: lastViewportCenter)
    }

    public func deleteSelectedTaskOrDependency() {
        guard let store else { return }
        let tasksToDelete = selectedTasks
        if !tasksToDelete.isEmpty {
            // Clear the selection *before* deleting so the inspector drops its task-bound fields
            // first. Otherwise SwiftUI re-reads a binding (e.g. tagsBinding → task.tags) on the
            // just-deleted SwiftData model and traps.
            clearSelection()
            for task in tasksToDelete {
                store.deleteTask(task)
            }
        } else if let dependencyID = selectedDependencyID,
                  let dependency = plan?.dependencies.first(where: { $0.id == dependencyID }) {
            clearSelection()
            store.deleteDependency(dependency)
        }
    }

    // MARK: - Bulk task actions

    /// Applies a progress value directly to every selected task (used by bulk state changes). Unlike
    /// ``start(_:)`` this does not enforce the "blocked" guard — the user is acting deliberately on a
    /// whole selection, so we set the state and let the graph re-derive display states.
    public func setProgressForSelected(_ progress: TaskProgress) {
        guard let store else { return }
        let targets = selectedTasks
        guard !targets.isEmpty else { return }
        let unlocked: Set<UUID> = progress == .done
            ? Set(targets.flatMap { unlockedByCompleting($0).map(\.id) }).subtracting(selectedTaskIDs)
            : []
        for task in targets {
            store.setProgress(progress, for: task)
        }
        if progress == .done, !unlocked.isEmpty {
            let count = unlocked.count
            showToast("\(count) task\(count == 1 ? " is" : "s are") now ready to start.")
        }
    }

    public func duplicateSelectedTask() {
        guard let store, let task = selectedTask else { return }
        let copy = store.duplicateTask(task)
        selectTask(copy.id)
    }

    /// The number of Closed tasks in the active plan.
    public var closedTaskCount: Int {
        unorderedTasks.filter { $0.progress == .closed }.count
    }

    /// Requests deletion of all Closed tasks — presents the confirmation dialog if there are any.
    public func requestDeleteClosedTasks() {
        guard closedTaskCount > 0 else { return }
        confirmingDeleteClosedTasks = true
    }

    /// Permanently deletes all Closed tasks in the active plan (after confirmation).
    public func deleteClosedTasks() {
        guard let store, let plan else { return }
        guard store.isLive(plan) else { return presentDeletedPlanAlert() }
        store.deleteClosedTasks(in: plan)
        clearSelection()
    }

    /// Attempts to start a task, surfacing the blocked message if it is not Ready (spec §10.3, §16.3).
    public func start(_ task: PlanTask) {
        guard let store else { return }
        guard displayState(of: task) == .readyToStart else {
            presentBlockedAlert(for: task)
            return
        }
        store.setProgress(.inProgress, for: task)
    }

    /// Explains why a blocked (Backlog) task can't be started or made Ready — it still has unfinished
    /// dependencies.
    private func presentBlockedAlert(for task: PlanTask) {
        let names = blockers(of: task).map { "• \($0.title)" }.joined(separator: "\n")
        activeAlert = PlanAlert(
            title: "This task is blocked",
            message: "Finish all dependencies before starting it.\n\n\(names)"
        )
    }

    /// Marks a task Done and shows a toast if doing so unlocked any dependents (spec §10.4).
    public func markDone(_ task: PlanTask) {
        guard let store else { return }
        let unlocked = unlockedByCompleting(task)
        store.setProgress(.done, for: task)
        if !unlocked.isEmpty {
            let count = unlocked.count
            showToast("\(count) task\(count == 1 ? " is" : "s are") now ready to start.")
        }
    }

    public func setProgress(_ progress: TaskProgress, for task: PlanTask) {
        store?.setProgress(progress, for: task)
    }

    public func reopen(_ task: PlanTask) {
        store?.setProgress(.notStarted, for: task)
    }

    /// Closes a task: hidden from the graph and treated as resolved for its dependents.
    public func close(_ task: PlanTask) {
        store?.setProgress(.closed, for: task)
    }

    public func moveTask(_ task: PlanTask, to position: CGPoint) {
        store?.updatePosition(position, for: task)
    }

    // MARK: - Critical path

    /// Runs a Critical Path Method analysis over the active plan, weighting tasks by their estimate
    /// (unestimated tasks use a nominal one-day duration).
    public func criticalPathResult() -> CriticalPathResult {
        guard let plan else { return CriticalPathResult() }
        return plan.graph.criticalPath(durations: CriticalPathDuration.durations(for: plan.tasks))
    }

    /// A short human-readable form of a duration in hours, e.g. "3 days" or "5 hours".
    public static func formatDurationHours(_ hours: Double) -> String {
        func trim(_ value: Double) -> String {
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        }
        if hours >= 24 {
            let days = (hours / 24 * 10).rounded() / 10
            return "\(trim(hours / 24)) day\(days == 1 ? "" : "s")"
        }
        let rounded = (hours * 10).rounded() / 10
        return "\(trim(hours)) hour\(rounded == 1 ? "" : "s")"
    }

    // MARK: - Dependency actions

    /// Tasks that may be added as a prerequisite of `task` (no self/duplicate/cycle).
    public func candidatePrerequisites(for task: PlanTask) -> [PlanTask] {
        relations(of: task).candidatePrerequisites
    }

    /// Adds `prerequisite ───▶ task` (i.e. `task` depends on `prerequisite`).
    public func addPrerequisite(_ prerequisite: PlanTask, to task: PlanTask) {
        createDependency(from: prerequisite, to: task)
    }

    /// Removes the dependency edge `prerequisite ───▶ task`, if present.
    public func removePrerequisite(_ prerequisite: PlanTask, from task: PlanTask) {
        guard let store, let plan else { return }
        if let edge = plan.dependencies.first(where: {
            $0.prerequisiteTaskID == prerequisite.id && $0.dependentTaskID == task.id
        }) {
            store.deleteDependency(edge)
            if selectedDependencyID == edge.id { selectedDependencyID = nil }
        }
    }

    public func createDependency(from prerequisite: PlanTask, to dependent: PlanTask) {
        guard let store, let plan else { return }
        do {
            let dependency = try store.createDependency(in: plan, from: prerequisite, to: dependent)
            let unlocked = unlockedByCompleting(prerequisite)
            selectDependency(dependency.id)
            _ = unlocked
        } catch DependencyValidationError.planUnavailable {
            presentDeletedPlanAlert()
        } catch let error as DependencyValidationError {
            activeAlert = PlanAlert(title: error.title, message: error.message)
        } catch {
            activeAlert = PlanAlert(title: "Cannot create dependency", message: error.localizedDescription)
        }
    }

    // MARK: - Board

    /// Applies the state change implied by dropping `task` into the board column for `target`
    /// (spec §13). Returns `false` if the drop is not allowed (e.g. Backlog is derived, or the task
    /// is still blocked), in which case the board should leave the card where it was.
    @discardableResult
    public func moveTask(_ task: PlanTask, toBoardColumn target: TaskDisplayState) -> Bool {
        switch target {
        case .backlog:
            // Backlog is a derived state — a task lands there on its own when it has unfinished
            // dependencies. It is never a direct drop target.
            return false
        case .readyToStart:
            // "Ready" is derived from having all dependencies resolved — it can't be forced. If the
            // task is still blocked, explain that instead of silently doing nothing.
            if displayState(of: task) == .backlog {
                presentBlockedAlert(for: task)
                return false
            }
            setProgress(.notStarted, for: task)
        case .inProgress:
            // Allowed from Ready (or when otherwise unblocked); blocked when the task still has
            // unfinished dependencies. Reuse `start`'s guard, which surfaces the blocked alert.
            if displayState(of: task) == .backlog {
                start(task)
                return false
            }
            setProgress(.inProgress, for: task)
        case .done:
            markDone(task)
        case .closed:
            close(task)
        }
        return true
    }

    // MARK: - Layout

    public func autoLayout() {
        plan?.applyAutoLayout()
        store?.save()
    }

    // MARK: - Toast

    private func showToast(_ message: String) {
        toastMessage = message
        let token = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.toastMessage == token else { return }
            self.toastMessage = nil
        }
    }
}
