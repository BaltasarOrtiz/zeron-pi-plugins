# Pi subagents (`pi-subagents`)

Monitor **`gentle-pi`** subagent runs inside Zeron — both **live in context** while chatting and in a **sectioned Master–Detail inspector** for prompts, Markdown results, telemetry, and tool timelines.

> **Scope:** Built specifically for **`gentle-pi` (`gentle-agents`)**, which persists task snapshots under `~/.pi/agent/gentle-agents/tasks/*.json`. Vanilla Pi without `gentle-pi` does not write this directory.

## Objective

Zeron's native delegation view tracks Zeron-owned child chats, not internal subagents spawned inside a Pi session by `gentle-pi`. Without a plugin, Pi subagents run invisibly unless you inspect JSON files on disk.

`pi-subagents` surfaces them natively across Zeron:

- **Ambient visibility inside every chat:** shows a live animated pill next to the chat title *only* while one or more subagents are running, and integrates directly into the chat's side panel.
- **Structured inspection:** separates active runs from per-project history, groups parallel subagents from the same parent session, and inspects each task's prompt, Markdown result, error callouts, token breakdown, and formatted tool calls.

## UI surfaces

1. **In-chat live pill (`#page-title`, `after`):**
   - Hidden when 0 subagents are active (zero chrome noise).
   - Displays Zeron's animated `working` status icon + active count/label whenever ≥ 1 subagent is running. Clicking opens the **Pi subagents** tab in the chat's side panel directly on that task.
2. **Chat side panel (`zeron.tab("pi-subagents")`, `hook:panel.empty`, `slot:zeron.panel.details`):**
   - Adds a native **Pi subagents** shortcut (`A`) to the empty side panel home and a live details row showing `N running` / `N runs`.
   - Renders a compact drill-down view right beside your active conversation.
3. **Full sidebar page (`Pi subagents`, `users-group-rounded` icon):**
   - **Header & filters:** live active badge, project dropdown (projects with running tasks sorted first), pill status tabs (`All`, `Running`, `Completed`, `Failed`) with live counts, and instant search.
   - **Sectioned feed:**
     - **Running now:** highlighted accent/warning cards with live 1-second elapsed timer, task label, `lastStep`, agent, model/thinking, and compact counters (`turns · tools · tokens`), plus `stale?` warning for stuck runs.
     - **History:** grouped cleanly by project using Zeron's native `SectionTitle`, `git.card`, and `ListRow`.
   - **Master–Detail Inspector (side-by-side at ≥ 820 px; drill-down with `←` on narrow screens / side panel):**
     - **Same session batch switcher:** jump in one click between parallel subagents sharing the same `parentSessionId`.
     - **4-column telemetry bar:** Model & thinking (`modelSource`), live Duration, Execution (`turns` / `tool calls`), and Tokens (`in · out · cache · reason`).
     - **Overview tab:** error callout (when failed), Prompt card, and Result rendered with Zeron's native `@ds/markdown`.
     - **Activity tab:** bounded timeline of tool calls (with matched icons, formatted object arguments, running/error badges, and monospace outputs) plus assistant notes.

## Settings

Configured under **Settings → Plugins → Pi subagents**:

| Setting | Default | Purpose |
|---|---|---|
| `agent_home` | `~/.pi/agent` | Folder holding `gentle-agents/tasks`. |
| `limit` | `50` (10–200) | Maximum number of tasks to return (active tasks are always included first). |
| `stale_hours` | `12` (1–168) | Age threshold after which an active task with no updates is badged `stale?` (never hidden). |

## Permissions

| Permission | Why it is requested |
|---|---|
| `ui.add` | Place the live running pill in `#page-title` and rows in the side panel home. |
| `pages.add` | Register the **Pi subagents** sidebar page. |
| `panel.tabs` | Open the **Pi subagents** tab inside a chat's side panel. |
| `sessions.read` | Correlate the open chat's workspace (`cwd`) in side panel summaries. |
| `service` | Run `service.luau` headless to watch the tasks directory and emit `tasks.changed`. |
| `commands` (`node`) | Run the embedded Node.js bridge (`shared/bridge.js`) to scan task headers and read threads on demand. |
| `files.read` | Watch `~/.pi/agent/gentle-agents/tasks` via `zeron.watch` (`inotify`). |

## Performance & privacy design

- **Zero idle CPU / zero idle Node spawns:** file changes arrive via OS `inotify` (`zeron.watch` with 400 ms debounce). The 30-second safety timer skips polling completely while idle and watched, and the 1-second elapsed clock runs *only* while `active > 0`.
- **Fast header-only scanning:** `tasks.list` reads only the first 32 KB of each task JSON to parse the small `task` object without parsing multi-hundred-KB `thread.items` arrays, and skips `JSON.parse` on inactive files beyond `limit` while still surfacing old active runs.
- **Privacy separation:** `tasks.list` never ships `prompt`, `result`, or `error` payloads; those are loaded on demand via `tasks.thread` only when inspecting a specific task.

## Known limitations

- **Launch & finish snapshot granularity:** `gentle-pi` persists task JSON files at launch and finish, not on every intermediate tool call. Live per-token streaming and cancellation require `gentle-pi`'s Desktop RPC inside Pi's process, which sandboxed Zeron plugins cannot access.
- **Read-only:** cannot cancel or steer a Pi-owned subagent.
