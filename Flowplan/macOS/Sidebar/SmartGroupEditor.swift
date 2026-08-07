//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI

/// Configures a ``SmartGroup``'s name, icon and filter criteria.
///
/// Edits write straight to the model — the sheet is modal, so there is no cross-window re-render
/// storm to avoid here (unlike the Project Manager, see `DraftText`) — but they persist via
/// `saveSoon()` so a burst of typing is still coalesced into one write.
struct SmartGroupEditor: View {

    @Bindable var group: SmartGroup
    let viewModel: PlanViewModel

    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Tags and categories are edited as comma-separated text, matching the task inspector's Tags field.
    @State private var tagsText: String = ""
    @State private var categoriesText: String = ""
    @State private var dueWithinEnabled: Bool = false
    @State private var dueWithinDays: Int = 7

    private static let iconChoices = [
        "line.3.horizontal.decrease.circle", "star", "flag", "bolt", "flame",
        "clock", "calendar", "exclamationmark.triangle", "tag", "tray.full"
    ]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Filter") {
                    TextField("Name", text: $group.name)
                    Picker("Icon", selection: $group.icon) {
                        ForEach(Self.iconChoices, id: \.self) { symbol in
                            Label(symbol, systemImage: symbol).tag(symbol)
                        }
                    }
                }

                Section("Status") {
                    ForEach(TaskDisplayState.allCases) { state in
                        Toggle(isOn: stateBinding(state)) {
                            Label(state.description, systemImage: state.systemImage)
                                .foregroundStyle(state.color)
                        }
                    }
                    Text("Leave all off to match any status.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Priority") {
                    ForEach(TaskPriority.allCases) { priority in
                        Toggle(priority.description, isOn: priorityBinding(priority))
                    }
                }

                Section("Tags & Category") {
                    TextField("Tags", text: $tagsText, prompt: Text("backend, urgent"))
                    TextField("Categories", text: $categoriesText, prompt: Text("infra, design"))
                    Text("Comma-separated. A task matches if it has any one of them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Deadline") {
                    Toggle("Only overdue tasks", isOn: $group.overdueOnly)
                    Toggle("Only tasks due soon", isOn: $dueWithinEnabled)
                        .disabled(group.overdueOnly)
                    if dueWithinEnabled, !group.overdueOnly {
                        Stepper("Within \(dueWithinDays) day\(dueWithinDays == 1 ? "" : "s")",
                                value: $dueWithinDays, in: 0...365)
                    }
                }

                Section("Text") {
                    TextField("Contains", text: $group.searchText,
                              prompt: Text("Matches title, description, notes, tags"))
                }

                Section {
                    Text(group.criteria.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Summary")
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("Delete", role: .destructive) {
                    if viewModel.activeSmartGroupID == group.id { viewModel.clearSmartGroup() }
                    store.deleteSmartGroup(group)
                    dismiss()
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 420, height: 560)
        .onAppear {
            tagsText = group.tags.joined(separator: ", ")
            categoriesText = group.categories.joined(separator: ", ")
            dueWithinEnabled = group.dueWithinDays != nil
            dueWithinDays = group.dueWithinDays ?? 7
        }
        .onChange(of: tagsText) { _, new in group.tags = Self.parseList(new); commit() }
        .onChange(of: categoriesText) { _, new in group.categories = Self.parseList(new); commit() }
        .onChange(of: dueWithinEnabled) { _, on in group.dueWithinDays = on ? dueWithinDays : nil; commit() }
        .onChange(of: dueWithinDays) { _, days in
            if dueWithinEnabled { group.dueWithinDays = days }
            commit()
        }
        .onChange(of: group.name) { commit() }
        .onChange(of: group.icon) { commit() }
        .onChange(of: group.searchText) { commit() }
        .onChange(of: group.overdueOnly) { commit() }
        .onChange(of: group.stateValues) { commit() }
        .onChange(of: group.priorityValues) { commit() }
    }

    /// Persists the edit and drops the view model's memoised criteria, so a change to the group
    /// currently applied takes effect immediately rather than at the next selection.
    private func commit() {
        store.smartGroupDidChange(group)
        viewModel.smartGroupCriteriaDidChange()
    }

    private func stateBinding(_ state: TaskDisplayState) -> Binding<Bool> {
        Binding(
            get: { group.states.contains(state) },
            set: { isOn in
                var states = group.states
                if isOn { states.insert(state) } else { states.remove(state) }
                group.states = states
            }
        )
    }

    private func priorityBinding(_ priority: TaskPriority) -> Binding<Bool> {
        Binding(
            get: { group.priorities.contains(priority) },
            set: { isOn in
                var priorities = group.priorities
                if isOn { priorities.insert(priority) } else { priorities.remove(priority) }
                group.priorities = priorities
            }
        )
    }

    /// Parses comma-separated input into trimmed, de-duplicated, non-empty entries — the same rule
    /// the task inspector's Tags field uses.
    private static func parseList(_ value: String) -> [String] {
        var seen = Set<String>()
        return value
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
