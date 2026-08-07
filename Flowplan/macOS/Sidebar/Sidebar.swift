//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import SwiftData

struct Sidebar: View {

    @Bindable var viewModel: PlanViewModel

    @Environment(PlanStore.self) private var store
    @Environment(MCPServerManager.self) private var mcpServerManager
    @Environment(\.openWindow) private var openWindow
    @Query(sort: Plan.displayOrder) private var plans: [Plan]

    @State private var selection: SidebarSelection? = .mode(.graph)
    @State private var isInspectorPresented: Bool = true

    /// The smart group being edited in a sheet, if any.
    @State private var editingSmartGroup: SmartGroup?

    var body: some View {
        NavigationSplitView {
            sidebarList
                .listStyle(.sidebar)
                .frame(minWidth: 200, idealWidth: 220, maxWidth: 320)
                .safeAreaInset(edge: .top, spacing: 0) { sidebarHeader }
                .safeAreaInset(edge: .bottom, spacing: 0) { mcpServerStatusFooter }
                .toolbar { sidebarToolbarContent }
        } detail: {
            detail
                .inspector(isPresented: $isInspectorPresented) {
                    TaskInspectorPanel(viewModel: viewModel)
                        .inspectorColumnWidth(min: 240, ideal: 300, max: 380)
                }
                .toolbar { toolbarContent }
        }
        .searchable(text: $viewModel.searchText, isPresented: $viewModel.isSearchPresented, prompt: "Search tasks…")
        .onChange(of: selection) { _, newValue in apply(newValue) }
        .sheet(item: $editingSmartGroup) { group in
            SmartGroupEditor(group: group, viewModel: viewModel)
        }
        .alert(
            viewModel.activeAlert?.title ?? "",
            isPresented: alertPresented,
            presenting: viewModel.activeAlert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .confirmationDialog(
            "Delete \(viewModel.closedTaskCount) closed task\(viewModel.closedTaskCount == 1 ? "" : "s")?",
            isPresented: $viewModel.confirmingDeleteClosedTasks,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { viewModel.deleteClosedTasks() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes the closed tasks and their dependency connections. This can't be undone.")
        }
    }

    // MARK: - Sidebar list

    private var sidebarList: some View {
        List(selection: $selection) {
            Section("Views") {
                NavigationLink(value: SidebarSelection.overview) {
                    Label("Overview", systemImage: "square.grid.2x2")
                }
                NavigationLink(value: SidebarSelection.mode(.graph)) {
                    Label("Graph View", systemImage: PlanViewMode.graph.systemImage)
                }
                NavigationLink(value: SidebarSelection.mode(.list)) {
                    Label("List View", systemImage: PlanViewMode.list.systemImage)
                }
                NavigationLink(value: SidebarSelection.mode(.board)) {
                    Label("Board View", systemImage: PlanViewMode.board.systemImage)
                }
                NavigationLink(value: SidebarSelection.mode(.timeline)) {
                    Label("Timeline View", systemImage: PlanViewMode.timeline.systemImage)
                }
            }

            Section("Focus") {
                // One graph build for all five counts. `viewModel.count(of:)` rebuilds the plan's
                // whole dependency graph per call, and this list is rebuilt whenever *any* project
                // is touched — including by typing in the Project Manager window.
                let counts = focusCounts
                focusRow(.backlog, title: "Blocked", count: counts[.backlog] ?? 0)
                focusRow(.readyToStart, title: "Ready", count: counts[.readyToStart] ?? 0)
                focusRow(.inProgress, title: "In Progress", count: counts[.inProgress] ?? 0)
                focusRow(.done, title: "Done", count: counts[.done] ?? 0)
                focusRow(.closed, title: "Closed", count: counts[.closed] ?? 0)
            }

            Section("Smart Groups") {
                let groups = viewModel.plan?.smartGroups ?? []
                if groups.isEmpty {
                    Text("Saved filters appear here.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(groups) { group in
                        smartGroupRow(group)
                    }
                }
                Button {
                    newSmartGroup()
                } label: {
                    Label("New Smart Group…", systemImage: "plus")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func smartGroupRow(_ group: SmartGroup) -> some View {
        NavigationLink(value: SidebarSelection.smartGroup(group.id)) {
            Label {
                Text(group.name.isEmpty ? "Untitled Filter" : group.name)
                    .lineLimit(1)
            } icon: {
                Image(systemName: group.icon)
            }
        }
        .help(group.criteria.summary)
        .contextMenu {
            Button("Edit…") { editingSmartGroup = group }
            Button("Delete", role: .destructive) {
                if viewModel.activeSmartGroupID == group.id { viewModel.clearSmartGroup() }
                store.deleteSmartGroup(group)
            }
        }
    }

    private func newSmartGroup() {
        guard let plan = viewModel.plan else { return }
        let group = store.createSmartGroup(in: plan)
        editingSmartGroup = group
    }

    /// Task counts per display state for the active plan, from a single graph build.
    private var focusCounts: [TaskDisplayState: Int] {
        var counts: [TaskDisplayState: Int] = [:]
        for state in viewModel.displayStates().values {
            counts[state, default: 0] += 1
        }
        return counts
    }

    // MARK: - Plan picker (sidebar header)

    private var sidebarHeader: some View {
        VStack(spacing: 0) {
            planPicker
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
        }
    }

    private var planPicker: some View {
        Picker("Project", selection: planSelectionBinding) {
            // `plans` is sorted by group, so equal-group runs are contiguous; ungrouped projects
            // come first and stay unlabelled.
            ForEach(planGroups, id: \.name) { group in
                if group.name.isEmpty {
                    planPickerRows(group.plans)
                } else {
                    Section(group.name) { planPickerRows(group.plans) }
                }
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity)
    }

    private func planPickerRows(_ plans: [Plan]) -> some View {
        ForEach(plans) { plan in
            Label(plan.title.isEmpty ? "Untitled Plan" : plan.title, systemImage: plan.icon)
                .tag(plan.id as UUID?)
        }
    }

    /// Consecutive runs of projects sharing a group, in the query's display order.
    private var planGroups: [(name: String, plans: [Plan])] {
        plans.reduce(into: [(name: String, plans: [Plan])]()) { groups, plan in
            if let last = groups.last, last.name == plan.group {
                groups[groups.count - 1].plans.append(plan)
            } else {
                groups.append((name: plan.group, plans: [plan]))
            }
        }
    }

    private var planSelectionBinding: Binding<UUID?> {
        Binding(
            get: { viewModel.plan?.id },
            set: { newID in
                guard let plan = plans.first(where: { $0.id == newID }) else { return }
                viewModel.plan = plan
                viewModel.clearSelection()
            }
        )
    }

    // MARK: - MCP server status (sidebar footer)

    private var mcpServerStatusFooter: some View {
        SettingsLink {
            HStack(spacing: 6) {
                Circle()
                    .fill(mcpStatusColor)
                    .frame(width: 7, height: 7)
                Text(mcpStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("MCP server — open Settings to configure")
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var mcpStatusColor: Color {
        switch mcpServerManager.status {
        case .stopped: .secondary
        case .starting: .yellow
        case .running: .green
        case .failed: .red
        }
    }

    private var mcpStatusText: String {
        switch mcpServerManager.status {
        case .stopped: "MCP Server Off"
        case .starting: "MCP Server Starting…"
        case .running(let port): "MCP Server :\(port)"
        case .failed: "MCP Server Error"
        }
    }

    private func focusRow(_ state: TaskDisplayState, title: String, count: Int) -> some View {
        NavigationLink(value: SidebarSelection.focus(state)) {
            Label {
                HStack {
                    Text(title)
                    Spacer()
                    Text("\(count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } icon: {
                Image(systemName: state.systemImage).foregroundStyle(state.color)
            }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        Group {
            if viewModel.plan == nil {
                EmptyPlansState { _ = store.createPlan() }
            } else if viewModel.showOverview {
                OverviewPane(viewModel: viewModel)
            } else {
                switch viewModel.viewMode {
                case .graph: GraphCanvasView(viewModel: viewModel)
                case .list: PlanListView(viewModel: viewModel)
                case .board: PlanBoardView(viewModel: viewModel)
                case .timeline: PlanTimelineView(viewModel: viewModel)
                }
            }
        }
        .navigationTitle(currentViewTitle)
    }

    /// The title of the view currently shown (the plan name lives in the sidebar picker instead).
    private var currentViewTitle: String {
        if viewModel.showOverview { return "Overview" }
        if viewModel.activeFilters.count == 1, let filter = viewModel.activeFilters.first {
            return filter.description
        }
        return viewModel.viewMode.title
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var sidebarToolbarContent: some ToolbarContent {
        ToolbarItem {
            Button {
                openWindow(id: ProjectManagerWindow.windowID)
            } label: {
                Label("Project Manager", systemImage: "folder.badge.gearshape")
            }
            .help("Manage projects and their details")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                viewModel.viewMode = .graph
                _ = viewModel.createTask(at: CGPoint(x: 400, y: 300))
            } label: {
                Label("New Task", systemImage: "plus.rectangle")
            }
            .disabled(viewModel.plan == nil)

            Button {
                viewModel.autoLayout()
            } label: {
                Label("Auto Layout", systemImage: "wand.and.stars")
            }
            .disabled(viewModel.plan == nil || viewModel.viewMode != .graph || viewModel.showOverview)

            Button {
                viewModel.viewMode = .graph
                viewModel.showCriticalPath.toggle()
            } label: {
                Label("Critical Path", systemImage: viewModel.showCriticalPath ? "bolt.horizontal.fill" : "bolt.horizontal")
            }
            .foregroundStyle(viewModel.showCriticalPath ? Color.orange : Color.primary)
            .help("Highlight the critical path")
            .disabled(viewModel.plan == nil)
        }

        ToolbarSpacer(.flexible)

        ToolbarItemGroup(placement: .primaryAction) {
            zoomControls
        }

        ToolbarSpacer(.flexible)

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                isInspectorPresented.toggle()
            } label: {
                Label("Toggle Inspector", systemImage: "sidebar.trailing")
            }
        }
    }

    @ViewBuilder
    private var zoomControls: some View {
        if viewModel.viewMode == .graph && !viewModel.showOverview {
            Button { setZoom(viewModel.zoomScale - 0.1) } label: { Image(systemName: "minus.magnifyingglass") }
            Menu {
                ForEach(Self.zoomPresets, id: \.self) { level in
                    Button {
                        setZoom(level)
                    } label: {
                        if abs(viewModel.zoomScale - level) < 0.001 {
                            Label("\(Int(level * 100))%", systemImage: "checkmark")
                        } else {
                            Text("\(Int(level * 100))%")
                        }
                    }
                }
            } label: {
                Text("\(Int(viewModel.zoomScale * 100))%")
                    .font(.callout.monospacedDigit())
                    .frame(width: 42)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Select a zoom level")
            Button { setZoom(viewModel.zoomScale + 0.1) } label: { Image(systemName: "plus.magnifyingglass") }
        }
    }

    /// Preset zoom levels offered by the zoom-percentage menu.
    private static let zoomPresets: [CGFloat] = [0.5, 0.75, 0.8, 0.9, 1.0]

    private func setZoom(_ value: CGFloat) {
        viewModel.zoomScale = min(max(value, GraphMetrics.minZoom), GraphMetrics.maxZoom)
    }

    // MARK: - Selection handling

    private func apply(_ selection: SidebarSelection?) {
        switch selection {
        case .overview:
            viewModel.openOverview()
        case .mode(let mode):
            viewModel.activeFilters = []
            viewModel.viewMode = mode
        case .focus(let state):
            // Closed tasks aren't drawn on the graph, so show them in the list instead.
            viewModel.focus(on: state)
        case .smartGroup(let id):
            guard let group = viewModel.plan?.smartGroups.first(where: { $0.id == id }) else { break }
            viewModel.applySmartGroup(group)
        case nil:
            break
        }
    }

    private var alertPresented: Binding<Bool> {
        Binding(
            get: { viewModel.activeAlert != nil },
            set: { if !$0 { viewModel.activeAlert = nil } }
        )
    }
}

/// Empty-state shown when there are no plans (spec §15.1).
private struct EmptyPlansState: View {
    var createPlan: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Create your first Flowplan")
                .font(.title3.weight(.semibold))
            Text("Map your tasks, connect dependencies, and see what is ready to start.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button(action: createPlan) {
                Label("New Plan", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
