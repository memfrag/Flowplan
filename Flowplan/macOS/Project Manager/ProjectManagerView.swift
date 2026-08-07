//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import SwiftData
import AppKit

/// Lists all projects and edits their metadata: name, description, and associated repositories.
struct ProjectManagerView: View {

    @Environment(PlanStore.self) private var store
    @Query(sort: Plan.displayOrder) private var plans: [Plan]

    @State private var selectedPlanID: UUID?
    @State private var searchText: String = ""
    @State private var renamingPlan: Plan?
    @State private var renameText: String = ""
    @State private var groupingPlan: Plan?
    @State private var newGroupText: String = ""

    /// The project just created by the "+" button, awaiting focus in the name field.
    ///
    /// Deliberately not "focus whenever the editor appears": selecting a project in the list would
    /// then steal focus and select its whole name, one keystroke away from overwriting it.
    @State private var pendingNameFocusPlanID: UUID?
    @FocusState private var isNameFieldFocused: Bool

    /// The repository URL currently being imported (drives the per-row spinner), if any.
    @State private var importingRepo: String?
    @State private var importAlert: ImportAlert?

    private struct ImportAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// SF Symbols offered as project icons.
    private static let iconChoices = [
        "folder", "tray.full", "shippingbox", "cube", "square.grid.2x2",
        "star", "flag", "bolt", "flame", "sparkles",
        "hammer", "wrench.and.screwdriver", "gearshape", "cpu", "terminal",
        "paintbrush", "pencil.and.ruler", "camera", "photo", "music.note",
        "gamecontroller", "book", "doc.text", "chart.bar", "calendar",
        "cart", "briefcase", "building.2", "house", "globe",
        "network", "server.rack", "leaf", "heart", "lightbulb", "paperplane",
        "app", "app.gift", "tv", "airplane",
        "checklist", "target", "clock", "person.2", "envelope", "megaphone",
        "dollarsign.circle", "chart.line.uptrend.xyaxis", "graduationcap", "cross.case",
        "lock", "desktopcomputer", "map", "car", "puzzlepiece", "ladybug",
        "macwindow", "laptopcomputer", "printer", "scanner", "pc",
        "fork.knife", "carrot", "umbrella", "thermometer", "app.grid",
        "suitcase", "graph.2d", "graph.3d", "basketball", "tennisball",
        "microphone", "bubble", "waveform", "bookmark", "link",
        "dumbbell", "trophy", "die.face.5", "popcorn", "key",
        "flask", "hanger", "tshirt", "movieclapper", "ticket",
        "film", "sunglasses"
    ]

    private var selectedPlan: Plan? {
        plans.first { $0.id == selectedPlanID }
    }

    /// A named run of consecutive projects sharing a group, in display order.
    private struct PlanSection {
        let name: String
        let plans: [Plan]
    }

    /// Whether the list is currently showing a subset of the projects.
    private var isFiltering: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Projects matching the filter, by name or group.
    private var filteredPlans: [Plan] {
        guard isFiltering else { return plans }
        return plans.filter { $0.matches(query: searchText) }
    }

    /// The distinct group names in use, alphabetically, excluding the ungrouped (empty) name.
    ///
    /// Derived from the `@Query` results rather than `store.planGroups()`, which issues a fresh fetch
    /// of every project — it is read from the editor's body, so that was a full table fetch per
    /// keystroke in the name/description fields.
    private var planGroups: [String] {
        Array(Set(plans.map(\.group))).filter { !$0.isEmpty }.sorted()
    }

    /// `plans` is already sorted by group, so equal-group runs are contiguous and can be sliced
    /// without re-sorting — which keeps section order identical to the flat query order. Filtering
    /// preserves that order, so empty groups simply drop out.
    private var groupedPlans: [PlanSection] {
        // Accumulates into a mutable array of plans per section; rebuilding the last section with
        // `last.plans + [plan]` copied the run on every project, making this quadratic.
        var sections: [(name: String, plans: [Plan])] = []
        for plan in filteredPlans {
            if !sections.isEmpty, sections[sections.count - 1].name == plan.group {
                sections[sections.count - 1].plans.append(plan)
            } else {
                sections.append((name: plan.group, plans: [plan]))
            }
        }
        return sections.map { PlanSection(name: $0.name, plans: $0.plans) }
    }

    private func planRows(in section: PlanSection, groups: [String]) -> some View {
        // Each row is its own view so that SwiftUI's observation tracking scopes to that project.
        // Inline, this body read every project's `title`, `icon` and `tasks` — so editing one
        // project's name invalidated the whole window and re-faulted all 50-odd task relationships
        // on every keystroke.
        ForEach(section.plans) { plan in
            PlanRow(
                plan: plan,
                groups: groups,
                onRename: {
                    renameText = plan.title
                    renamingPlan = plan
                },
                onNewGroup: {
                    newGroupText = ""
                    groupingPlan = plan
                },
                onDelete: { deletePlan(plan) }
            )
            .tag(plan.id)
        }
        // Reordering is meaningless while filtering: the offsets index into the visible subset, so a
        // drag would renumber against positions that don't match the real list.
        // `.onMove` must precede `.moveDisabled` — the latter erases `DynamicViewContent`.
        .onMove { source, destination in move(in: section, from: source, to: destination) }
        .moveDisabled(isFiltering)
    }

    /// Reorders within a single group. `.onMove` offsets are relative to the section's own array, so
    /// the move is applied to that slice and the *whole* display order is then handed to the store —
    /// passing the raw offsets against `plans` would scramble the other groups.
    private func move(in section: PlanSection, from source: IndexSet, to destination: Int) {
        // Belt and braces with `.moveDisabled`: `groupedPlans` is filtered, so acting on a move while
        // a filter is active would write sort orders derived from a partial list.
        guard !isFiltering else { return }

        var reorderedSection = section.plans
        reorderedSection.move(fromOffsets: source, toOffset: destination)
        let reordered = groupedPlans.flatMap { $0.name == section.name ? reorderedSection : $0.plans }
        store.reorderPlans(reordered)
    }

    var body: some View {
        // Both computed once per render and threaded down. `planGroups` in particular used to be
        // passed as an argument *inside* the row loop, so it was recomputed — map, Set, filter,
        // sort over every project — once per row.
        let groups = planGroups
        let sections = groupedPlans
        return NavigationSplitView {
            List(selection: $selectedPlanID) {
                ForEach(sections, id: \.name) { section in
                    Section {
                        planRows(in: section, groups: groups)
                    } header: {
                        // The ungrouped section leads and stays unlabelled, so projects look the
                        // same as before until the user actually starts grouping things.
                        if !section.name.isEmpty {
                            Text(section.name)
                        }
                    }
                }
            }
            .frame(minWidth: 200)
            .searchable(text: $searchText, placement: .sidebar, prompt: "Filter projects…")
            .overlay {
                if isFiltering && sections.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            .toolbar {
                ToolbarItem {
                    Button {
                        let plan = store.createPlan()
                        selectedPlanID = plan.id
                        // The editor isn't mounted yet; the name field picks this up in onAppear.
                        pendingNameFocusPlanID = plan.id
                    } label: {
                        Label("New Project", systemImage: "plus")
                    }
                }
            }
        } detail: {
            if let plan = selectedPlan {
                editor(for: plan, groups: groups)
            } else {
                ContentUnavailableView(
                    "No Project Selected",
                    systemImage: "folder",
                    description: Text("Select a project to edit its details.")
                )
            }
        }
        // Open with nothing selected. The window is a single `Window` scene, so SwiftUI can keep this
        // view's state alive after it's closed — clearing on appear (rather than just not
        // auto-selecting) makes reopening land on the empty state too.
        .onAppear { selectedPlanID = nil }
        .alert("Rename Project", isPresented: renamePresented) {
            TextField("Project name", text: $renameText)
            Button("Save") { commitRename() }
            Button("Cancel", role: .cancel) { renamingPlan = nil }
        }
        .alert("New Group", isPresented: newGroupPresented) {
            TextField("Group name", text: $newGroupText)
            Button("Move") { commitNewGroup() }
            Button("Cancel", role: .cancel) { groupingPlan = nil }
        } message: {
            Text("Projects sharing a group name are listed together.")
        }
    }

    private var newGroupPresented: Binding<Bool> {
        Binding(
            get: { groupingPlan != nil },
            set: { if !$0 { groupingPlan = nil } }
        )
    }

    private func commitNewGroup() {
        guard let plan = groupingPlan else { return }
        store.setGroup(newGroupText, for: plan)
        groupingPlan = nil
    }

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renamingPlan != nil },
            set: { if !$0 { renamingPlan = nil } }
        )
    }

    private func commitRename() {
        guard let plan = renamingPlan else { return }
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            plan.title = trimmed
            plan.touch()
            store.save()
        }
        renamingPlan = nil
    }

    // MARK: - Editor

    private func editor(for plan: Plan, groups: [String]) -> some View {
        let planID = plan.id
        return Form {
            Section("Project") {
                DraftText(value: plan.title) { [weak store] newValue in
                    guard let plan = livePlan(planID) else { return }
                    plan.title = newValue
                    plan.touch()
                    store?.saveSoon()
                } content: { draft in
                    TextField("Name", text: draft)
                        .focused($isNameFieldFocused)
                }
                .id(planID)
                .onAppear {
                    guard pendingNameFocusPlanID == planID else { return }
                    pendingNameFocusPlanID = nil
                    isNameFieldFocused = true
                    selectAllInFocusedTextField()
                }
            }

            Section("Icon") {
                IconGrid(planID: plan.id, selected: plan.icon, choices: Self.iconChoices) { symbol in
                    plan.icon = symbol
                    plan.touch()
                    store.save()
                }
                .equatable()
            }

            Section("Group") {
                // `.id` rebuilds the field (reseeding its draft) when a different project is
                // selected, so the editor never shows a stale group name.
                GroupField(plan: plan, existingGroups: groups) {
                    store.setGroup($0, for: plan)
                }
                .id(plan.id)
                Text("Projects sharing a group name are listed together in the sidebar and here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Description") {
                DraftText(value: plan.summary) { [weak store] newValue in
                    guard let plan = livePlan(planID) else { return }
                    plan.summary = newValue
                    plan.touch()
                    store?.saveSoon()
                } content: { draft in
                    TextEditor(text: draft)
                        .frame(minHeight: 100)
                        .font(.body)
                }
                .id(planID)
            }

            Section("Repositories") {
                if plan.repositoryURLs.isEmpty {
                    Text("No repositories associated yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(plan.repositoryURLs.indices, id: \.self) { index in
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .foregroundStyle(.secondary)
                        DraftText(value: plan.repositoryURLs[index]) { [weak store] newValue in
                            guard let plan = livePlan(planID),
                                  index < plan.repositoryURLs.count else { return }
                            plan.repositoryURLs[index] = newValue
                            plan.touch()
                            store?.saveSoon()
                        } content: { draft in
                            TextField(
                                "Repository URL",
                                text: draft,
                                prompt: Text("https://github.com/owner/repo")
                            )
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                        }
                        .id("\(planID)-repo-\(index)")
                        if let url = validURL(plan.repositoryURLs[index]) {
                            Link(destination: url) {
                                Image(systemName: "arrow.up.right.square")
                            }
                            .help("Open in browser")
                        }
                        importButton(plan: plan, repoURL: plan.repositoryURLs[index])
                        Button(role: .destructive) {
                            removeRepo(plan, at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                }
                Button {
                    plan.repositoryURLs.append("")
                    plan.touch()
                    store.save()
                } label: {
                    Label("Add Repository", systemImage: "plus")
                }
            }

            Section("Details") {
                LabeledContent("Tasks", value: "\(plan.tasks.count)")
                LabeledContent("Created", value: plan.createdAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Updated", value: plan.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(plan.title.isEmpty ? "Untitled Plan" : plan.title)
        .alert(
            importAlert?.title ?? "",
            isPresented: Binding(get: { importAlert != nil }, set: { if !$0 { importAlert = nil } }),
            presenting: importAlert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }

    // MARK: - GitHub import

    /// An "Import Issues" control, shown only for rows that parse as a GitHub repository.
    @ViewBuilder
    private func importButton(plan: Plan, repoURL: String) -> some View {
        if GitHubClient.parseRepo(from: repoURL) != nil {
            if importingRepo == repoURL {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button {
                    runImport(plan: plan, repoURL: repoURL)
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .buttonStyle(.borderless)
                .help("Import issues from this repository")
                .disabled(importingRepo != nil)
            }
        }
    }

    private func runImport(plan: Plan, repoURL: String) {
        importingRepo = repoURL
        let service = GitHubImportService(planStore: store)
        Task {
            defer { importingRepo = nil }
            do {
                let summary = try await service.importIssues(from: repoURL, into: plan)
                importAlert = ImportAlert(title: "Import Complete", message: summary.message)
            } catch {
                importAlert = ImportAlert(title: "Import Failed", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Helpers

    private func validURL(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), url.scheme == "http" || url.scheme == "https" else { return nil }
        return url
    }

    private func deletePlan(_ plan: Plan) {
        let wasSelected = selectedPlanID == plan.id
        store.deletePlan(plan)
        if wasSelected {
            selectedPlanID = plans.first { $0.id != plan.id }?.id
        }
    }

    private func removeRepo(_ plan: Plan, at index: Int) {
        guard index < plan.repositoryURLs.count else { return }
        plan.repositoryURLs.remove(at: index)
        plan.touch()
        store.save()
    }

    /// Selects the whole contents of whichever text field currently has focus, so a freshly created
    /// project's placeholder name can be typed straight over.
    ///
    /// `@FocusState` moves first responder but does not reliably select the existing text, and a
    /// focused SwiftUI `TextField` on macOS is backed by the window's shared field editor — an
    /// `NSTextView` — so selection has to go through that. Hopped to the next runloop turn because
    /// focus has not been installed yet while `onAppear` is running.
    private func selectAllInFocusedTextField() {
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            editor.selectAll(nil)
        }
    }

    /// Looks a project up by id rather than capturing it.
    ///
    /// ``DraftText`` commits asynchronously — on a debounce, or as the field goes away — so the
    /// project may have been deleted (or synced away from another device) between the keystroke and
    /// the write. Writing through a dangling `@Model` reference traps.
    private func livePlan(_ id: UUID) -> Plan? {
        plans.first { $0.id == id }
    }
}

/// Edits a string in a local draft and writes it back only once typing settles.
///
/// The point is that keystrokes must not touch the model. Every observer of a `Plan` is invalidated
/// by a write — including the *main window's* sidebar, which lists all project titles in a picker
/// and recomputes per-state task counts. Profiling the release build while typing a project name
/// showed `Sidebar.body`, `FlowplanWindow.body` and `PlanViewModel.count(of:)` (which rebuilds the
/// whole task graph) all hot, in a different window from the one being typed in. Deferring the write
/// means neither window re-renders until the user pauses.
///
/// This is the same approach ``GroupField`` already takes, and for the same reason.
private struct DraftText<Content: View>: View {

    /// The current value on the model. Re-seeds the draft when it changes underneath us.
    let value: String
    let commit: (String) -> Void
    @ViewBuilder let content: (Binding<String>) -> Content

    @State private var draft: String
    /// Set while the draft holds edits that haven't been written back yet.
    @State private var isDirty = false

    init(
        value: String,
        commit: @escaping (String) -> Void,
        @ViewBuilder content: @escaping (Binding<String>) -> Content
    ) {
        self.value = value
        self.commit = commit
        self.content = content
        _draft = State(initialValue: value)
    }

    private var binding: Binding<String> {
        Binding(get: { draft }, set: { draft = $0; isDirty = true })
    }

    var body: some View {
        content(binding)
            // `.task(id:)` restarts on each keystroke, so the sleep only elapses once typing pauses.
            .task(id: draft) {
                guard isDirty, draft != value else { return }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                commit(draft)
                isDirty = false
            }
            .onChange(of: value) { _, newValue in
                // An external change (iCloud sync, the rename sheet) re-seeds the field — but never
                // while there are unwritten edits, or it would eat what is being typed.
                guard !isDirty, newValue != draft else { return }
                draft = newValue
            }
            .onDisappear {
                // Selecting another project or closing the window must not discard a pending edit.
                if isDirty { commit(draft) }
            }
    }
}

/// One project in the Project Manager's sidebar, with its context menu.
///
/// Deliberately a separate view: reading `title`, `icon` and `tasks` here scopes the observation
/// dependency to a single project, so editing one project doesn't invalidate every other row.
private struct PlanRow: View {

    @Environment(PlanStore.self) private var store

    let plan: Plan
    let groups: [String]
    let onRename: () -> Void
    let onNewGroup: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title.isEmpty ? "Untitled Plan" : plan.title)
                Text("\(plan.tasks.count) task\(plan.tasks.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: plan.icon)
        }
        .contextMenu {
            Button {
                onRename()
            } label: {
                Label("Rename…", systemImage: "pencil")
            }
            groupMenu
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete Project", systemImage: "trash")
            }
        }
    }

    /// "Move to Group" submenu: every existing group, plus ungrouped and a new-group escape hatch.
    private var groupMenu: some View {
        Menu {
            Button {
                store.setGroup("", for: plan)
            } label: {
                if plan.group.isEmpty { Label("Ungrouped", systemImage: "checkmark") } else { Text("Ungrouped") }
            }
            if !groups.isEmpty {
                Divider()
                ForEach(groups, id: \.self) { group in
                    Button {
                        store.setGroup(group, for: plan)
                    } label: {
                        if plan.group == group { Label(group, systemImage: "checkmark") } else { Text(group) }
                    }
                }
            }
            Divider()
            Button("New Group…") { onNewGroup() }
        } label: {
            Label("Move to Group", systemImage: "folder")
        }
    }
}

/// The project editor's icon picker.
///
/// Kept as a separate `Equatable` view because it builds ~90 buttons: as part of the editor's own
/// body it was rebuilt on every keystroke in the name/description/repository fields, none of which
/// can change which icon is selected. `planID` is part of the comparison so that switching to a
/// different project always refreshes `onSelect` — two projects can share an icon, and a stale
/// closure would write to the previously selected project.
private struct IconGrid: View, Equatable {

    let planID: UUID
    let selected: String
    let choices: [String]
    let onSelect: (String) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.planID == rhs.planID && lhs.selected == rhs.selected && lhs.choices == rhs.choices
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 8)], spacing: 8) {
            ForEach(choices, id: \.self) { symbol in
                Button {
                    onSelect(symbol)
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 16))
                        .frame(width: 36, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(selected == symbol ? Color.accentColor.opacity(0.22) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(selected == symbol ? Color.accentColor : Color.secondary.opacity(0.25))
                        )
                }
                .buttonStyle(.plain)
                .help(symbol)
            }
        }
        .padding(.vertical, 4)
    }
}

/// The group-name field in the project editor: a combo box that completes against the groups already
/// in use, while still accepting a brand new name.
///
/// Edits are held in a local draft and only committed once the value settles (picked from the list,
/// or editing finished). Committing on every keystroke would re-sort the project list — and reassign
/// the project's sort order — after each character typed.
private struct GroupField: View {

    let plan: Plan
    let existingGroups: [String]
    let commit: (String) -> Void

    @State private var draft: String

    init(plan: Plan, existingGroups: [String], commit: @escaping (String) -> Void) {
        self.plan = plan
        self.existingGroups = existingGroups
        self.commit = commit
        _draft = State(initialValue: plan.group)
    }

    var body: some View {
        ComboBoxField(
            text: $draft,
            placeholder: "Ungrouped",
            completions: existingGroups,
            onCommit: commit
        )
        .frame(height: 22)
    }
}
