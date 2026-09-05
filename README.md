# Flowplan

**See what's blocked, ready, and next.**

![Flowplan's graph view, showing task cards connected by dependency arrows and colour-coded by derived state](Docs/Screenshot.png)

Flowplan is a native macOS app for planning work as a **dependency graph** instead of a flat to-do list. Each task can depend on other tasks, and a task only becomes actionable once everything it depends on is done. Flowplan makes that visible: tasks are connected cards on a canvas, and each task's state is derived automatically from its dependencies.

It answers questions a normal to-do app can't:

- What can I start right now?
- What is blocked, and by what?
- What gets unlocked when I finish this task?
- How does one task fit into the larger plan?

And because Flowplan hosts an [MCP server](#mcp-server), your coding agent can read and update the plan directly — no copy-pasting the state of the project into a chat.

## Download

Grab the latest signed and notarized build from the [releases page](https://github.com/memfrag/Flowplan/releases/latest), open the `.dmg`, and drag `Flowplan.app` to `/Applications`. The app updates itself from there (Sparkle) — check manually with **Flowplan ▸ Check for Updates…**.

Requires **macOS 26 or later**.

## Derived task states

You set a simple manual progress on each task — **Not Started**, **In Progress**, **Done**, or **Closed** — and Flowplan derives the state you actually see:

| State | Meaning |
|---|---|
| 🔒 **Blocked** | Not finished, and at least one prerequisite isn't finished — can't be started yet |
| 🔵 **Ready to Start** | Not started, and every prerequisite is finished |
| 🟠 **In Progress** | Started, with all prerequisites finished |
| 🟢 **Done** | Completed |
| ⚪️ **Closed** | Dropped or won't do — resolves its dependents just like Done |

Because Blocked and Ready to Start are computed, finishing one task can instantly unlock others downstream.

## Views

The same plan, four ways — switch from the sidebar or the command palette:

- **Graph** — draggable, colour-coded task cards over a dotted grid, with dependency arrows drawn between them. Pan, zoom, and select.
- **List** — a sortable table for quickly scanning and editing task metadata.
- **Board** — a Kanban board with one column per derived state. Drag cards between columns to change status.
- **Timeline** — tasks in due-date order, from an Overdue column through one column per day.

An **Overview** dashboard summarises the active plan: status tiles plus focused lists of what's ready, in progress, and blocked, each a shortcut into the graph.

## Features

- **Create dependencies** by dragging from a card's handle to another card, or via the inspector — with automatic validation that prevents self-dependencies, duplicates, and cycles (the graph stays a DAG).
- **Remove dependencies** by clicking the delete marker on a connector or from the inspector.
- **Auto layout** — a layered, left-to-right topological arrangement, re-runnable from the sidebar or the command palette.
- **Critical path** — highlights the zero-slack chain that determines the project's duration, with a total-duration estimate (CPM over your task estimates).
- **Inspector** — edit a task's title, description, notes, progress, priority, estimate, tags, category, and due date; see its blockers, dependencies, next tasks, and what completing it would unlock. Blocked tasks explain exactly why. Descriptions and notes are Markdown, with an edit/preview toggle. Open any task in its own resizable window for a wider two-column layout.
- **Comments** on tasks — a running Markdown log of findings, decisions, and how something was resolved. This is where an agent working over MCP records what it learned.
- **Focus filters & search** — filter by state and search titles, notes, tags, and categories; non-matching tasks dim so context is preserved.
- **Smart groups** — saved, named filters in the sidebar combining status, priority, tags, categories, deadline (overdue, or due within N days), and text. Criteria AND across categories and OR within, so "either tag, and either status" works as you'd expect.
- **Command palette (⌘K)** — type-to-filter across actions, view switching, project switching, and jump-to-task.
- **Multiple projects** in one window, with a separate **Project Manager** window for project-level metadata and associated repositories.
- **GitHub import** — pull a repository's issues in as tasks, with labels and best-effort dependency inference. Re-running updates tasks in place instead of duplicating them, and each task keeps a link back to its issue.
- **Calendar integration** — mirror task due dates into the system Calendar via EventKit.
- **Export** to `.flowplan` (JSON), a Markdown summary, or the graph as PNG, PDF, Mermaid, or Graphviz.
- **iCloud sync** — plans, tasks, comments, and smart groups sync across your Macs through your private CloudKit database. If iCloud is unavailable, Flowplan falls back to a purely local store and keeps working.

## MCP server

Flowplan hosts a [Model Context Protocol](https://modelcontextprotocol.io) server on localhost, so an AI agent — Claude Code, or anything else that speaks MCP — can work against the same plan you're looking at. Ask your agent what's ready, have it record what it found while investigating a bug, or let it close a task and unblock whatever was waiting on it. The app is live: changes show up in the graph immediately.

Enable it in **Settings ▸ MCP Server**, then copy the connection command shown there:

```sh
claude mcp add --transport http flowplan http://127.0.0.1:8123/mcp
```

The server binds to `127.0.0.1` only, and the port is configurable.

Tools exposed: `list_projects`, `list_tasks`, `get_task`, `next_ready_tasks`, `critical_path`, `create_task`, `update_task`, `set_task_state`, `add_dependency`, `remove_dependency`, `delete_task`, `delete_closed_tasks`, and `add_comment`.

Tasks are addressed by their stable per-project number (`#7`, shown in the app) or by UUID — numbers are never reused. `set_task_state` refuses to start or finish a blocked task, listing the blockers, unless forced.

## Building

```sh
git clone git@github.com:memfrag/Flowplan.git
cd Flowplan
open Flowplan.xcodeproj
```

Build and run the **Flowplan** scheme; Swift Package Manager resolves dependencies automatically. On first launch the app seeds a sample "Product Launch Plan" so you can explore the graph immediately. Building requires **Xcode 26 (Swift 6.2)**.

## Tests

The core graph engine (state derivation, readiness, cycle prevention, layout, critical path), persistence, export, GitHub import, and the MCP service are unit-tested with Swift Testing. Run the `FlowplanTests` target from Xcode, or:

```sh
xcodebuild test -project Flowplan.xcodeproj -scheme "Flowplan (Debug)" -destination 'platform=macOS'
```

## Architecture

- **Models** — SwiftData `@Model` types (`Plan`, `PlanTask`, `TaskDependency`, `TaskComment`, `SmartGroup`) plus value enums for progress, state, priority, and estimate. Kept CloudKit-compatible: no unique constraints, every property optional or defaulted.
- **Graph** — a pure, `Sendable` `TaskGraph` over task IDs and edges: display-state derivation, neighbour/blocker queries, cycle detection, layered layout, and critical-path analysis. No SwiftData or SwiftUI dependencies, so it's trivially testable.
- **Persistence** — `PlanStore` centralises all mutations, validation, and seeding; Codable DTOs handle `.flowplan`/JSON and Markdown export.
- **UI** — a `NavigationSplitView` shell (sidebar · graph/list/board/timeline · inspector) driven by an `@Observable` `PlanViewModel`.
- **MCP** — a SwiftNIO HTTP server wrapping `MCPTaskService`, which routes every mutation through the same `PlanStore` the UI uses.

## License

Licensed under the BSD Zero Clause License. See the [LICENSE](LICENSE) file for details.
