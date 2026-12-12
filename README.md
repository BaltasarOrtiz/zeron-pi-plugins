# zeron-pi-plugins

A collection of **pure Luau plugins for [Zeron](https://zeron.sh)** extending its integration with the **Pi** coding agent and the **`gentle-pi` (`gentle-ai`)** ecosystem — with **zero modifications to Zeron core**.

> **Ecosystem note:** The plugins currently in this repository target the conventions and files created by **`gentle-pi` / `gentle-ai`** on top of Pi (`~/.pi/gentle-ai/profiles.json`, repository profile pins, and `~/.pi/agent/gentle-agents/tasks/*.json`). The repository structure is intentionally modular so future plugins — whether for `gentle-pi` or vanilla Pi — can be added cleanly alongside them.

---

## Included Plugins

| Plugin | Target | Objective | Zeron UI Surfaces | Guide |
|---|---|---|---|---|
| **[`pi-profiles`](plugins/pi-profiles/)** | Pi + `gentle-pi` | Switch, apply, and edit `gentle-pi` multi-role model profiles; sync chat/default Pi models and write repository pins for subagent routing. | Inline composer toolbar chip (`hook:chat.composer.toolbar.end`) · Sidebar page (`Pi profiles`) | [Read guide](docs/plugins/pi-profiles.md) |
| **[`pi-subagents`](plugins/pi-subagents/)** | Pi + `gentle-pi` | Surface running and historical `gentle-pi` subagents with live in-chat awareness, per-project history, parallel batch navigation, Markdown handoffs, and formatted tool timelines. | Live chat header pill (`#page-title`) · Side panel tab & home (`A`) · Master–Detail sidebar page (`Pi subagents`) | [Read guide](docs/plugins/pi-subagents.md) |

### At a glance

- **Pi profiles (`pi-profiles`)**
  - Places a harness-aware borderless `Dropdown` chip inline on Zeron's composer toolbar right next to the native model picker — automatically showing inside Pi chats and staying hidden on Codex, Claude, OpenCode, and New Chat (configurable in Settings).
  - Applying a profile in a Pi chat updates that chat's Pi model (`models.set`) and optionally pins the repository (`local` inside `.git/gentle-ai/profile-pin.json`, `repo` in `.pi/gentle-ai/profile.json`, or `off`) without hijacking your New Chat harness.
  - Provides a dedicated **Pi profiles** sidebar page to edit orchestrator and subagent role models/thinking levels (with validation, atomic writes, `.bak` backups, and an *Apply to new chats* action).

- **Pi subagents (`pi-subagents`)**
  - Displays a live animated status pill in the chat title bar **only while subagents are running**; clicking it opens the subagents inspector directly in the chat's side panel.
  - Adds native side-panel home integration (shortcut `A` + live run badge) and a full Master–Detail workspace with **Running now** cards, per-project history, status/project/search filters, **Same session batch** switching, 4-column telemetry, Markdown result rendering, and formatted tool-call activity threads.
  - Engineered for **zero idle overhead**: event-driven via `inotify` (`zeron.watch`), zero `node` spawns or 1-second timer wake-ups while idle, and fast 32 KB task-header scanning that skips parsing multi-hundred-KB thread arrays during list refreshes.

---

## Requirements

- **Zeron** (`0.3.30` or compatible plugin API).
- **Pi** with **`gentle-pi`** installed (for `pi-profiles` and `pi-subagents`).
- **Node.js** available on the Zeron engine device's `PATH` (used by the embedded data bridge in `service.luau`).

---

## Installation

### Option 1 — Install locally from this repository

1. Clone this repository and copy the plugin folder(s) you want into Zeron's plugins directory:

```sh
git clone https://github.com/BaltasarOrtiz/zeron-pi-plugins.git
cd zeron-pi-plugins
cp -R plugins/pi-profiles plugins/pi-subagents ~/.zeron/plugins/
```

2. Open **Zeron → Settings → Plugins**:
   - On each pending plugin, click **It's mine…** so Zeron signs it with your local key (this also enables automatic re-signing if you customize it later).
   - Click **Allow** to grant the declared permissions.

### Option 2 — Package and share signed `.zeron-plugin` bundles

Once claimed in your local Zeron instance, you can export signed standalone packages:

```sh
zeron plugin export pi-profiles --to dist/
zeron plugin export pi-subagents --to dist/
```

Users can then install them via **Settings → Plugins → Install…** from a `.zeron-plugin` file, a GitHub Release asset, or a signed subfolder URL (`https://github.com/BaltasarOrtiz/zeron-pi-plugins/tree/main/plugins/<id>`).

---

## Permissions Summary

Zeron asks you to approve permissions once per plugin:

| Plugin | Permissions | Commands |
|---|---|---|
| `pi-profiles` | `ui.add`, `pages.add`, `service`, `commands`, `files.read`, `sessions.read`, `models.read`, `models.set` | `node` |
| `pi-subagents` | `ui.add`, `pages.add`, `panel.tabs`, `sessions.read`, `service`, `commands`, `files.read` | `node` |

Details on why each permission is needed are documented in [`docs/plugins/pi-profiles.md`](docs/plugins/pi-profiles.md) and [`docs/plugins/pi-subagents.md`](docs/plugins/pi-subagents.md).

---

## Repository Layout

```text
plugins/
  pi-profiles/        Standalone Zeron plugin (manifest, icon.svg, init.luau, service.luau, zeron.luau)
  pi-subagents/       Standalone Zeron plugin (manifest, icon.svg, init.luau, service.luau, zeron.luau)
shared/
  bridge.js           Shared Node.js bridge embedded into each plugin's service.luau
scripts/
  build.mjs           Embeds shared/bridge.js into plugin service.luau files
  check.mjs           Static checks: manifests, permissions, @ds imports, SDK sync, bridge sync
tests/
  bridge.test.mjs     Unit test suite (node:test) using fixtures & temp directories
  fixtures/           Sample profiles and task JSON fixtures
docs/
  README.md           Documentation index & architectural background
  plugins/            Per-plugin usage guides, settings, permissions, and limits
  analysis/           Feasibility study and read-only verification log
  test-checklist.md   Manual verification checklist for live/scratch Zeron
odd/
  tasks/              Feature ledger tracking specs and decisions
```

---

## Development & Adding New Plugins

All tests and checks run offline against fixtures and temporary directories — nothing touches `~/.zeron` or `~/.pi`.

```sh
npm run build   # embed shared/bridge.js into service.luau files
npm run check   # validate manifests, permissions, SDK copy, bridge sync, and paths
npm test        # run all bridge unit tests (node:test)
```

To add a new plugin to this collection:

1. Create `plugins/<new-id>/` with `zeron-plugin.json`, `init.luau`, `zeron.luau` (and `service.luau` if it runs a headless service).
2. Register `<new-id>` in `scripts/check.mjs` (and `scripts/build.mjs` if it embeds `shared/bridge.js`).
3. Document its objective, target (vanilla Pi vs. `gentle-pi`), UI surfaces, settings, permissions, and limits in `docs/plugins/<new-id>.md`, then link it in this README and [`docs/README.md`](docs/README.md).

---

## Known Limitations

Because these are **pure sandboxed Zeron plugins** (Route A in [`docs/analysis/feasibility-and-plan.md`](docs/analysis/feasibility-and-plan.md)) with no core Zeron patches:

- **Profile routing on running chats:** applying a profile changes the open chat's orchestrator model immediately and pins subagent routing for **new** Pi sessions in that repository; already-running Pi sessions keep the role routing bound at startup.
- **Subagent snapshot granularity:** `gentle-pi` writes task JSON files at launch and finish rather than streaming every intermediate step. Live token streaming and subagent cancellation require `gentle-pi`'s Desktop RPC channel inside Zeron's Pi harness process.

See [`docs/README.md`](docs/README.md) for the complete architectural rationale and feasibility archive.
