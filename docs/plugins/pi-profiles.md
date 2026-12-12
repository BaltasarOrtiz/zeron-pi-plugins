# Pi profiles (`pi-profiles`)

Select, apply, and edit **`gentle-pi`** (`gentle-ai`) agent-model profiles directly inside Zeron — without leaving the chat or editing JSON files by hand.

> **Scope:** Built specifically for **`gentle-pi` / `gentle-ai`**. Vanilla Pi does not ship multi-role profile stores (`~/.pi/gentle-ai/profiles.json`) or repository profile pins.

## Objective

In `gentle-pi`, a profile defines both the **orchestrator** model/thinking level and per-role subagent routing (`gentle-ai-explore`, `gentle-ai-worker`, reviewers, etc.). Zeron's native model picker manages single chat models, not multi-role profiles.

`pi-profiles` bridges that gap as a pure Zeron plugin:

- **Inline composer switcher:** integrates seamlessly into Zeron's composer toolbar (`hook:chat.composer.toolbar.end`) right beside the native model picker using Zeron's borderless `chip` dropdown and popover style.
- **Full profile editor page:** adds a **Pi profiles** page (`tuning` icon) in the sidebar to inspect and edit orchestrator + subagent role models and thinking levels safely, with automatic `.bak` backups and atomic writes.

## How it works when you choose a profile

- **Inside an existing Pi chat** (inline composer chip):
  1. **Current chat:** calls `zeron.set_model` with the profile's orchestrator `provider/modelId` and thinking level (handling `off` via `options = { pi_thinking = "off" }` with automatic fallback), without overwriting your New Chat harness.
  2. **Repository pin (optional, on by default):** writes a `gentle-pi` profile pin (`kind: "gentle-pi.agent_model_profile_pin"`) for the current git repository so **new** Pi sessions in that repo pick up the profile's subagent role routing.
- **For new chats** (**Pi profiles → Apply to new chats**, or the New Chat chip if enabled in settings):
  - Calls `zeron.set_default_model` (`harness = "pi"`) so the next new chat starts with Pi and that profile's orchestrator model and thinking level.

## Harness-aware composer visibility

The inline composer chip automatically inspects the open chat's harness via `zeron.chat_model(chat)` and `zeron.on("model.changed", ...)`:

- **Pi chats (`provider == "pi"`):** the chip appears beside Zeron's native model picker and stays synced with the chat's active model and repository pin.
- **Non-Pi chats (`codex`, `claude-code`, `opencode`, …):** the chip stays completely hidden and spawns **zero** Node bridge processes.
- **New Chat (`#chat-home`):** hidden by default (`composer_picker = "pi_chats"`) because Zeron's plugin sandbox does not expose the unsent New Chat model picker's selected harness — keeping New Chat clean when you pick Codex or Claude. You can switch New Chat to any Pi profile via **Pi profiles → Apply to new chats**, or opt into showing the chip on New Chat in **Settings → Plugins → Pi profiles → Profile chip in composer**.

## UI surfaces

- **Composer toolbar (`hook:chat.composer.toolbar.end`, `before`):**
  - Borderless 24 px chip showing the active/pinned profile name (`tuning` icon + subtle `pin` hint when repo-pinned).
  - Opens a compact popover listing every profile with its orchestrator model, thinking level, role count, `default` / `pinned` tags, and current pin mode.
- **Sidebar page (`Pi profiles`):**
  - Pill-tab switcher across profiles with role counts.
  - Structured **Orchestrator** section (with an *Apply to new chats* action) and **Subagent routing** section with full-width `provider/model` inputs and thinking level selectors.
  - Writes `~/.pi/gentle-ai/profiles.json` atomically after validating model IDs (`provider/model`) and thinking levels (`off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`).

## Settings

Configured under **Settings → Plugins → Pi profiles**:

| Setting | Default | Purpose |
|---|---|---|
| `config_home` | `~/.pi/gentle-ai` | Folder holding `profiles.json`. |
| `agent_home` | `~/.pi/agent` | Folder holding Pi agent data. |
| `composer_picker` | `pi_chats` | Where the inline composer chip appears: `pi_chats` (only inside Pi chats; hidden on Codex/Claude/OpenCode and New Chat) or `always` (Pi chats and New Chat). |
| `pin_mode` | `local` | Where repository pins are written: `local` (`<git-common-dir>/gentle-ai/profile-pin.json`, untracked & shared across worktrees), `repo` (`.pi/gentle-ai/profile.json`, tracked for teams), or `off` (change chat/default model only). |
| `backup` | `true` | Copy existing `profiles.json` to `profiles.json.bak` before writing changes. |

## Permissions

| Permission | Why it is requested |
|---|---|
| `ui.add` | Place the inline profile chip inside the composer toolbar. |
| `pages.add` | Register the **Pi profiles** editor page in the sidebar. |
| `service` | Run `service.luau` headless on the Zeron engine device. |
| `commands` (`node`) | Run the embedded Node.js bridge (`shared/bridge.js`) to read/write `profiles.json` and write repository pins. |
| `files.read` | Read the active chat's repository path (`cwd`) to inspect or write its pin. |
| `sessions.read` | Read current session context (`id`, `cwd`) for chat model updates and pinning. |
| `models.read` | Match the open chat's model against profiles on initial load. |
| `models.set` | Update the current chat's model and Pi's default model for new chats. |

## Performance & side effects

- **0% idle overhead:** no timers, no polling, no filesystem watchers. Non-Pi chats and New Chat (under the default `pi_chats` mode) spawn **zero** Node processes. The bridge (~20 ms) runs only when opening a Pi chat, opening the **Pi profiles** page, saving edits, or writing a repo pin.
- Stores the last manually selected profile name in Zeron's plugin store (`pi-profiles.chosen`).

## Known limitations

- **Running Pi sessions keep their initial subagent routing:** a pure plugin cannot mutate an already-running Pi process's internal role map; applying a profile updates the open chat's orchestrator model and pins role routing for **new** chats in that repo.
- **New Chat & unsent harness picks:** Zeron 0.3.30 keeps both New Chat's selected harness (`chat_new_defaults`) and unsent mid-chat harness switches (`shared.picks`) private to its composer until a message is sent. Therefore, the chip is hidden on New Chat by default (`composer_picker = "pi_chats"`, opt-in via Settings), and switching a Pi chat to another harness hides the chip once the next message commits that switch (`model.changed`).
- **Not a tab inside Zeron's native model picker:** Zeron does not expose a stable extension point inside the model picker popover; the plugin integrates inline immediately beside it instead.
- **Direct validated writes:** editing saves `profiles.json` directly (preserving unknown fields and creating a `.bak` backup) rather than reimplementing `gentle-pi`'s global "Make default" frontmatter sync.
