# Verification log — 2026-12-11

All checks below were read-only against the installed Zeron and Pi binaries during the initial feasibility investigation. Nothing wrote to `~/.zeron`, `~/.pi/agent`, or `~/.pi/gentle-ai`.

## Environment

| Item | Observed |
|---|---|
| Zeron checkout | `~/GitHub/zeron`, `main`, commit `5d9b03861` |
| Zeron CLI | `~/.local/bin/zeron`; `zeron plugin` provides `new`, `sign`, `verify`, `list`, `export` |
| Pi | `pi 1.9.1` at `~/.pi/agent/bin/pi` |
| `gentle-pi` | npm package `gentle-pi@5.1.0` in `~/.pi/agent/npm/node_modules/gentle-pi` |
| `jq` | `/usr/bin/jq`, `jq-1.8.2` |
| Pi settings | `defaultProvider: claude-bridge`, `defaultModel: claude-sonnet-5-5`, packages include `npm:gentle-pi` |
| Profiles store | `~/.pi/gentle-ai/profiles.json`: `kind`, `version`, `profiles` (3), `active: "mixed"`, `workflow` |
| Zeron Pi sessions | `~/.pi/agent/zeron-sessions/*.json` maps Pi UUID → session file |

## Commands and observations

### 1. Plugin surface

```sh
grep -n 'pub const ELEMENTS\|pub const STABLE' apps/zgx/src/plugins/elements.rs
```

Observed: `ELEMENTS` at line 14, `STABLE` at line 52. The list contains sidebar, session header, messages, composer, files, panel, markdown blocks. **No model-picker selector.**

```sh
grep -n 'matches!(method.as_str' crates/harness/src/pi/ui.rs
```

Observed: line 17 keeps only `select | confirm | input | editor`. `setWidget` frames are dropped.

```sh
grep -n 'PI_CODING_AGENT_DIR\|--mode\|PI_EXECUTABLE\|apply_run_env' crates/harness/src/pi/mod.rs
```

Observed: `PI_EXECUTABLE` at line 90; `PI_CODING_AGENT_DIR` at 156; `apply_run_env` at 158; `--mode rpc --no-themes` at 159. No `GENTLE_SHELL_INTERACTIVE_HOST`.

```sh
grep -n 'zeron.models\|zeron.set_model\|zeron.chat_model' apps/zgx/docs/plugins.md
```

Observed: lines 454–456 document `models`, `chat_model`, `set_model` with `models.read` / `models.set`.

```sh
grep -n 'commands\|files.read' apps/zgx/docs/plugins.md | head
```

Observed: `commands` at 28/63/328–344; `files.read` at 49 (paths only). There is no file-content read or write API.

### 2. `gentle-pi` Desktop RPC

```sh
sed -n '1,60p' ~/.pi/agent/npm/node_modules/gentle-pi/docs/desktop-rpc.md
```

Observed: activation requires `GENTLE_SHELL_INTERACTIVE_HOST=1 pi --mode rpc`; transport is a Pi `prompt` with `/gentle:desktop {json}`; the response arrives as `extension_ui_request` / `setWidget` / `widgetKey: "gentle-desktop-rpc"`.

```sh
grep -n '### `apply_profile`\|### `list_subagents`\|### `cancel_subagent`\|### `get_subagent_thread`' ~/.pi/agent/npm/node_modules/gentle-pi/docs/desktop-rpc.md
```

Observed: `list_subagents` line 860, `cancel_subagent` line 914, `get_subagent_thread` line 946, `apply_profile` line 1046.

```sh
cat ~/.pi/agent/npm/node_modules/gentle-pi/lib/rpc-host.ts
```

Observed: `INTERACTIVE_HOST_ENV = "GENTLE_SHELL_INTERACTIVE_HOST"`; `isInteractiveRpcHost` requires `mode === "rpc"` and the value exactly `"1"`.

### 3. Feed and action inbox

```sh
grep -n 'desktop/sessions\|PI_PROGRAM_STATUS_APP\|apply_profile\|cancel_subagent' ~/.pi/agent/npm/node_modules/gentle-pi/docs/desktop-feed.md | head -20
```

Observed: snapshot path `<agentDir>/desktop/sessions/<sessionId>.json` (line 13); `profiles` field (78); `agents` field (83); action `cancel_subagent` (205); action `apply_profile` (210).

```sh
sed -n '192,200p' ~/.pi/agent/npm/node_modules/gentle-pi/extensions/gentle-desktop-feed.ts
```

Observed: the feed returns early unless `GENTLE_PI_AGENTS_CHILD !== "1"` and `PI_PROGRAM_STATUS_APP === "gentle-shell"`. Zeron sets neither.

```sh
ls -la ~/.pi/agent/desktop
```

Observed: `sessions/`, `inbox/`, `outbox/` exist but are empty. No live feed is being published for Zeron sessions.

### 4. Profiles are active in Zeron sessions

```sh
grep -o 'gentle-pi.session-profile[^}]*' ~/.pi/agent/sessions/<workspace>/<session-id>.jsonl | head -1
```

Observed: `{"kind":"bind","origin":"global","name":"mixed","modelProfiles":{"orchestrator":{"model":"claude-bridge/claude-sonnet-5-5"}, ...}}`. The session is bound to the `mixed` profile at startup.

```sh
node -e "const p=require(process.env.HOME + '/.pi/gentle-ai/profiles.json'); console.log(p.active, Object.keys(p.profiles))"
```

Observed: `mixed [ 'claude-balanced', 'aperture-deepseek', 'mixed' ]`.

### 5. Subagent task history is written for Zeron sessions

```sh
ls -lt ~/.pi/agent/gentle-agents/tasks/*.json | head -4
```

Observed: tasks are persisted with `agent`, `status`, `modelSource: "frozen:global"`, and `parentSessionId` matching the session mapped in `~/.pi/agent/zeron-sessions/<hash>.json`.

```sh
grep -n 'const persist = \|const persistLaunch = ' ~/.pi/agent/npm/node_modules/gentle-pi/extensions/gentle-agents.ts
```

Observed: each task is written at launch (`persistLaunch`) and on finish (`persist`), not on every intermediate step.

### 6. Model IDs match

```sh
head -c 600 ~/.zeron/model-catalogs/pi/<catalog-hash>.json
```

Observed: catalog entries use `"id": "<provider>/<modelId>"` (without a `pi/` prefix), matching the strings stored in `profiles.json`. Zeron adds the `pi/` harness prefix when publishing to the composer.

## Limitations recorded at analysis time

- Desktop RPC was verified from `gentle-pi` documentation and source rather than driving a live RPC process.
- The exact mapping from a Zeron chat ID to its Pi session ID is not exposed to sandboxed plugins; plugins correlate runs by workspace `cwd`, `parentSessionId`, and activity.
- `~/.pi/agent/desktop/sessions` being empty reflects the inspected environment; the `PI_PROGRAM_STATUS_APP === "gentle-shell"` code guard is the authoritative reason.
