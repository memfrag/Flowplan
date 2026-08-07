//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI

/// A summary dashboard for the active plan: status tiles plus focused lists of what's ready,
/// in progress, and blocked. Everything is a shortcut into the graph or a focus filter.
struct OverviewPane: View {

    @Bindable var viewModel: PlanViewModel

    private var tasks: [PlanTask] { viewModel.tasks }

    /// Everything the dashboard draws, derived from **one** graph build.
    ///
    /// `groups` used to be a computed property, so every stat tile, section and row rebuilt the
    /// plan's dependency graph from scratch — a dozen-plus builds per render, plus one more per
    /// blocked row for its blocker names.
    private struct Summary {
        var groups: [TaskDisplayState: [PlanTask]] = [:]
        var stateByID: [UUID: TaskDisplayState] = [:]
        /// Pre-joined blocker names for the blocked section, keyed by blocked task id.
        var blockerNamesByID: [UUID: String] = [:]

        func state(of task: PlanTask) -> TaskDisplayState {
            stateByID[task.id] ?? .readyToStart
        }

        func count(_ state: TaskDisplayState) -> Int {
            groups[state]?.count ?? 0
        }
    }

    private func makeSummary() -> Summary {
        guard let plan = viewModel.plan else { return Summary() }
        let graph = plan.graph
        var summary = Summary()
        for task in tasks {
            let state = graph.displayState(of: task.id)
            summary.stateByID[task.id] = state
            summary.groups[state, default: []].append(task)
        }
        let titleByID = Dictionary(plan.tasks.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for task in summary.groups[.backlog] ?? [] {
            let names = graph.blockerIDs(of: task.id).compactMap { titleByID[$0] }
            if !names.isEmpty {
                summary.blockerNamesByID[task.id] = names.joined(separator: ", ")
            }
        }
        return summary
    }

    private let tiles: [(state: TaskDisplayState, label: String)] = [
        (.readyToStart, "Ready"),
        (.inProgress, "In Progress"),
        (.backlog, "Blocked"),
        (.done, "Done"),
        (.closed, "Closed")
    ]

    var body: some View {
        let summary = makeSummary()
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header(summary)

                if tasks.isEmpty {
                    emptyState
                } else {
                    statTiles(summary)
                    taskSection("Ready to start", state: .readyToStart, summary: summary,
                                empty: "Nothing is ready to start — complete blockers to unlock more.")
                    taskSection("In progress", state: .inProgress, summary: summary,
                                empty: "No tasks in progress.")
                    blockedSection(summary)
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    // MARK: - Header

    private func header(_ summary: Summary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(viewModel.plan?.title ?? "Overview")
                .font(.largeTitle.bold())
            Text(summaryLine(summary))
                .foregroundStyle(.secondary)
        }
    }

    private func summaryLine(_ summary: Summary) -> String {
        let total = tasks.count
        let ready = summary.count(.readyToStart)
        let inProgress = summary.count(.inProgress)
        let done = summary.count(.done)
        return "\(total) task\(total == 1 ? "" : "s") · \(ready) ready · \(inProgress) in progress · \(done) done"
    }

    // MARK: - Stat tiles

    private func statTiles(_ summary: Summary) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
            ForEach(tiles, id: \.state) { tile in
                Button {
                    viewModel.focus(on: tile.state)
                } label: {
                    statTile(state: tile.state, label: tile.label, count: summary.count(tile.state))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func statTile(state: TaskDisplayState, label: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(count)")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(count == 0 ? .secondary : .primary)
            Label(label, systemImage: state.systemImage)
                .font(.caption.weight(.medium))
                .foregroundStyle(state.color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.5)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(state.color.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - Sections

    private func taskSection(
        _ title: String,
        state: TaskDisplayState,
        summary: Summary,
        empty: String
    ) -> some View {
        let items = summary.groups[state] ?? []
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader(title, count: items.count)
            if items.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.tertiary)
            } else {
                ForEach(items) { taskRow($0, state: summary.state(of: $0)) }
            }
        }
    }

    @ViewBuilder
    private func blockedSection(_ summary: Summary) -> some View {
        let items = summary.groups[.backlog] ?? []
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader("Blocked", count: items.count)
                ForEach(items) { task in
                    VStack(alignment: .leading, spacing: 2) {
                        taskRow(task, state: summary.state(of: task))
                        if let names = summary.blockerNamesByID[task.id] {
                            Text("Blocked by \(names)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 24)
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            Text("\(count)").font(.subheadline).foregroundStyle(.tertiary)
            Spacer()
        }
    }

    private func taskRow(_ task: PlanTask, state: TaskDisplayState) -> some View {
        Button {
            viewModel.openTaskInGraph(task)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: state.systemImage).foregroundStyle(state.color)
                Text(task.title).lineLimit(1)
                Spacer()
                if let estimate = task.estimate {
                    Text(estimate.displayText).font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No tasks yet")
                .font(.title3.weight(.semibold))
            Text("Add a task to start building your plan.")
                .foregroundStyle(.secondary)
            Button {
                viewModel.createTaskAtViewportCenter()
            } label: {
                Label("New Task", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.top, 8)
    }
}
