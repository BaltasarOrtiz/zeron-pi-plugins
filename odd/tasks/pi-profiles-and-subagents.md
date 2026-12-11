# Pi profiles and subagents as pure Zeron plugins

Objective: deliver two signed, sandboxed Zeron plugins for Pi (`gentle-pi`) — a profile editor/selector and a subagent viewer — without modifying Zeron's core or the installed Zeron/Pi.
Branch: `main` (development repository; separate from `zeronsh/zeron` and from the analysis repository).
Delivery: local commits on `main`; no push, PR, release or plugin publish without explicit approval.
Test runner: `node --test tests/*.test.mjs` for the shared bridge; `node scripts/check.mjs` for manifests, permissions and the embedded bridge; `npx @johnnymorganz/stylua-bin --syntax Luau` for parsing the Luau files; the UI is exercised in a throwaway Zeron profile (`ZERON_ZGX_ENGINE_DATA` / `ZERON_ZGX_ENGINE_HOME`).

## Specs

### S1 — Read and edit the configured Pi profiles
**Requirement (verbatim):** "poder modificar los distintos perfiles que yo tenga configurados en el MP, o sea en el harness de P.dev."
**Scope:** read `profiles.json` from `gentle-pi`, show every profile, its orchestrator and roles, and edit each model/thinking. Creating, renaming and deleting profiles is out of scope for v1.
**Acceptance:** a saved edit is visible to `gentle-pi`, preserves every unrelated key and profile, and leaves a backup. Invalid model ids and thinking levels are refused before writing.
**Check:** bridge tests for read/patch/atomic write/backup/validation; manual re-read in the Zeron page.

### S2 — Several profiles, generalized
**Requirement (verbatim):** "yo tengo varios perfiles de agentes."
**Scope:** no profile name, role name, path or user is hardcoded. The plugin lists whatever the store holds, in store order/name order, with the `active` marker and the session/repo pin if visible.
**Acceptance:** the current three profiles (`claude-balanced`, `aperture-deepseek`, `mixed`) render; a fixture with different names/roles renders too.
**Check:** fixtures with two different stores; assert names/rows.

### S3 — Profile selector and model update
**Requirement (verbatim):** "en la interfaz de Hex, cuando selecciono el modelo, también hay una pestaña para seleccionar el. El perfil y en función del perfil que se actualicen los modelos."
**Scope (route A, accepted):** a **composer profile selector** (a native `@ds/select` chip in `#composer-toolbar`), not a tab inside Zeron's native model picker. Selecting a profile updates the current chat's orchestrator model/effort, updates the default for new chats, and writes a `gentle-pi` profile pin for the current repository when a session/cwd is available.
**Acceptance:** the chip shows the profiles; selecting one calls `set_model` for the current chat (if any) and `set_default_model`; a failure is shown, not hidden; the native picker still works. The live Pi session's subagent routing is **not** changed; the UI says so.
**Check:** manual UI test in the scratch profile; `zeron.chat_model` before/after; bridge test for the pin.

### S4 — See the Pi subagents
**Requirement (verbatim):** "otro plugin para ver los subagentes en ejecución de PI, ya que en la interfaz que está hecha no se visualiza."
**Scope (route A, accepted):** a panel tab and a sidebar page read `~/.pi/agent/gentle-agents/tasks/*.json` (configurable). They show queued/running/waiting/finished tasks with agent, status, model, effort, cwd, turns, tool calls, usage, elapsed time and a bounded thread. No live step progress, no cancel.
**Acceptance:** a running task appears with its status; a finished task keeps its terminal state; an empty/missing directory shows an honest empty state; stale running entries are marked, never silently hidden.
**Check:** bridge tests with fixtures; manual UI test with a real task file copied to a temp dir.

### S5 — Pi first
**Requirement (verbatim):** "Cuando pi dispara un sub agente o lo hace clauder no se ven esas herramientas, aunque principalmente lo quiero para pi a esa característica."
**Scope:** Pi only. No Claude Code, Codex or OpenCode subagent code.
**Acceptance:** no non-Pi harness dependency; docs say Pi first.
**Check:** code and manifest review.

### S6 — Do not modify the installed Zeron or Pi
**Requirement (verbatim):** "Yo ya tengo xeron instalado y funcionando. Por lo tanto, no quiero que me modifiques mi instalación. O sea, trabajalo todo en pruebas."
**Scope:** development and tests use `ZERON_ZGX_ENGINE_DATA` / `ZERON_ZGX_ENGINE_HOME` and `PI_CODING_AGENT_DIR=$(mktemp -d)`; no writes to the installed `~/.zeron`, `~/.pi/agent` or `~/.pi/gentle-ai` except the plugin's explicit, user-triggered profile edit at runtime.
**Acceptance:** the repository contains no command that writes the production dirs; tests use temp dirs; a runtime edit is explicit and backed up.
**Check:** review of scripts/tests; `git status` in the zeron checkout stays clean.

### S7 — Install as normal plugins
**Requirement (verbatim):** "analizar bien cómo se integran los plugins ... cuando tenga que ir a la pestaña de plugins a instalarlo."
**Scope:** signed `.zeron-plugin` artifacts; install via Settings → Plugins → Install…; document permissions, consent and update rules.
**Acceptance:** `zeron plugin sign/export` works; a scratch install loads both; the consent sheet lists `commands`/`service` and `models.set` where applicable.
**Check:** `zeron plugin --help`; scratch install; README.

### S8 — Generalized, comprehensive approach
**Requirement (verbatim):** "son plugins personalizados. Pero que deben respetar ese enfoque abarcativo generalizado."
**Scope:** configurable Pi agent/config/tasks paths; any profile/role/task shape the documented store supports; no hardcoded user name, repo, profile, model or role; cross-platform Node bridge; graceful empty/error states; bounded data.
**Acceptance:** fixture-driven tests pass with different names/roles/paths; missing files produce typed errors; no path contains a hardcoded user home (`/home/<user>/` or `/Users/<user>/`) in the code.
**Check:** `node scripts/check.mjs` (scans `plugins/` and `shared/`); tests.

### S9 — Separate repository
**Requirement (verbatim):** "esto va a ser un repositorio que te va a servir como análisis ... vamos a hacer después seguramente otra carpeta donde vas a estar trabajando realmente."
**Scope:** this repository is the implementation repository; the analysis is in `../zeron-pi-plugins-analysis`; no changes to `zeronsh/zeron`.
**Acceptance:** commits stay here; the zeron checkout is clean.
**Check:** `git remote -v`; `git status` in both repositories.

## Out of scope

- Modifying Zeron's harness, engine, proto or UI.
- A profile tab inside the native model picker.
- Applying a profile to a running Pi session's subagent routing.
- Live subagent progress, cancel or live thread.
- Reimplementing `gentle-pi`'s global "Make default" (routing files, frontmatter, rollback).
- Claude Code/Codex/OpenCode subagents.
- Publishing to a marketplace/community index.

## Assumptions

- A1: "Hex" is Zeron's desktop UI; "MP/P.dev" is Pi + `gentle-pi`.
- A2: "perfiles" means `gentle-pi` agent-model profiles in `profiles.json`.
- A3: Node is available on the Zeron device; the plugins ask for `commands` and run it once per operation.
- A4: The user accepts the route A limitations recorded in S3/S4.
- A5: "enfoque abarcativo generalizado" means no hardcoded profile/role/user/path, with configurable Pi homes and honest empty/error states.

## Deviation register

| # | Reference | Divergence | Reason |
|---|---|---|---|
| D1 | Native picker tab (S3 original) | Composer chip + page | Plugin API has no stable picker extension point. |
| D2 | Live subagents (S4 original) | Task-history view | `gentle-pi` history is written at launch/finish; live data needs the Desktop RPC/core bridge, which route A excludes. |
| D3 | Apply to the running session | Chat model + repo pin | A plugin cannot write the running Pi process's stdin. |

## Tasks

| ID | Specs | Route | Status | Evidence / commit |
|---|---|---|---|---|
| A1 | S9 | inline | done | Repository created; this ledger |
| A2 | S1, S2, S8 | inline | done | Shared bridge, fixtures, 14 node:test cases — `f5be27d` |
| A3 | S1, S2, S8 | inline | done | `pi-profiles` service — `816e424` |
| A4 | S3 | inline | done (runtime pending) | Composer chip + page + settings; chip follows `chat_model`; page opens on the last choice; selection stable — `816e424`, `01661e8`, `a0b0473`, `01749ec`, `7c48e81` |
| A5 | S4, S8 | inline | done | `pi-subagents` service + watcher — `13a38ff` |
| A6 | S4 | inline | done (runtime pending) | Sidebar page + thread view — `13a38ff` |
| A7 | S7 | inline | partial | Manifests/settings/README done; sign/export/install not run (no running Zeron) |
| A8 | S6, S8 | inline | partial | Static checks and real read-only bridge reads pass; isolated UI install not run |
| A9 | all | verifier | blocked | Close needs a running Zeron window for the UI, sign/export and install |

## Log

### L1 — Original request (verbatim)
Eh, lo que quiero hacer para este proyecto es desarrollar un plugin así que quiero que analices bien la documentación y lo que dice el proyecto. Yo ya tengo xeron instalado y funcionando. Por lo tanto, no quiero que me modifiques mi instalación. O sea, trabajalo todo en pruebas. Y en función de eso, quiero que me digas que si podés desarrollar un plugin. cuyo objetivo sea primero poder modificar los distintos perfiles que yo tenga configurados en el MP, o sea en el harness de P.dev. Que está instalado pi y funciona porque yo tengo varios perfiles de agentes. Me gustaría que yo en la interfaz de Hex, cuando selecciono el modelo, también hay una pestaña para seleccionar el. El perfil y en función del perfil que se actualicen los modelos. Y también me gustaría que haya otro plugin para ver los subagentes en ejecución de PI, ya que en la interfaz que está hecha no se visualiza. Cuando pi dispara un sub agente o lo hace clauder no se ven esas herramientas, aunque principalmente lo quiero para pi a esa característica. eh, que es el harness que más estoy usando, eh, principalmente con este eh con cero y sí que quiero que analices me digas si es posible qué necesitarías y en función de eso puedes hacer un plan o planificarlo y decirme qué tal

También vas a hacer uso del skill de Feature Ledger a través del MCP de aperture para iniciar el proceso. Y obviamente trabajar en un work tree separado si querés, o en una rama aparte en la main porque el plugin va a ser propio más o menos si querés decirme si hay que crearlo en otra carpeta y también analizar bien cómo se integran los plugins al o sea, la instalación que yo ya tengo de xeron en lo cuando tenga que ir a la pestaña de plugins a instalarlo. O si se hace un repositorio aparte, también buscan lo de la comunidad. O sea, simplemente esto va a ser un repositorio que te va a servir como análisis de cómo desarrollarlo. Y y nada, vamos a hacer después seguramente otra carpeta donde vas a estar trabajando realmente para llevar a cabo el desarrollo del proyecto.

### L2 — Route A decision (verbatim)
vamos por la via de plugin puro, no quiero modificar el core del proyecto, son plugins personalizados. Pero que deben respetar ese enfoque abarcativo generalizado

### L3 — Evidence carried from the analysis
`../zeron-pi-plugins-analysis` holds the full evidence map: plugin API, Pi harness spawn, `gentle-pi` Desktop RPC/feed, task history shape, and the user's current session bound to `mixed`. The route A implementation relies on:
- `profiles.json` schema and model ids (`provider/modelId`).
- `gentle-agents/tasks/*.json` written at launch and finish.
- Zeron's `models.read` / `models.set` and `models.set_default_model`.
- Zeron's `commands` + `service` + `files.read` for the Node bridge and watcher.

### L4 — Design choices
- One shared Node bridge (`shared/bridge.js`) embedded into each `service.luau` by `scripts/build.mjs`; no helper path is needed inside the plugin.
- Profile writes are validated, backed up and atomic; unrelated keys are preserved.
- The pin is the local `<git-common-dir>/gentle-ai/profile-pin.json` (or the repo declaration), never a rewrite of global routing.
- Subagent data is read-only and bounded; no prompt/result/error fields cross into the UI.
- The UI uses Zeron's design-system modules and theme tokens; empty/error states are explicit.

### L5 — Implementation (2026-12-11)
Commits: `f5be27d` (bridge + tests), `816e424` (`pi-profiles`), `13a38ff` (`pi-subagents`).

- `pi-profiles`: page to select and edit orchestrator/role model and thinking; composer `@ds/select` chip; apply calls `set_model` for the current chat, `set_default_model` for new chats, and writes the local `gentle-pi` pin for the session's cwd; `profiles.json` writes are validated, backed up and atomic.
- `pi-subagents`: sidebar page, service list/thread/watch, active-first rows, stale marker, bounded thread; read-only and privacy-bounded (no prompt/result/error).
- The shared bridge is a CommonJS script run by `node -e`; `~` expansion, configurable Pi homes, typed errors, no hardcoded user/profile/role.
- The composer button for a subagent panel tab was dropped: `open_tab` needs a panel context, and the composer toolbar does not provide one. The sidebar page is the reliable entry point.

### L6 — Verification (2026-12-11)
- `node --test tests/*.test.mjs`: 14 pass, 0 fail (profiles read/patch/backup/validation, pin, task list/thread/privacy/stale/limit, `~` expansion).
- `node scripts/check.mjs`: manifests, entries, SDK, permissions, settings, service methods, bridge sync, no hardcoded home — ok.
- Stylua 2.6.0 (`--syntax Luau`) parses `init.luau` and `service.luau` in both plugins.
- Real read-only bridge run: `profiles.read` returned the 3 real profiles with 12 roles each; `tasks.list` scanned 43 task files, 0 invalid, 0 active, 5 shown.
- Not run: the UI inside a real Zeron window, sign/export, and install. Those need a running Zeron; the dev repo leaves the installed app untouched.
- Risk: item 1 (writes the user's `profiles.json`), item 2 (`commands`/Node runs as the user), item 5 (new Node subprocess). The write is explicit, validated, backed up and atomic; the pin is the only repository write.

### L7 — Chip follows the chat (2026-12-11)
Commit `01661e8`. The composer chip now reads `zeron.chat_model(session.id)` (permission `models.read`) and shows the profile whose orchestrator model matches the chat, falling back to the last chosen profile or the store's active one. The bridge accepts any non-space `provider/model` id (including scoped or nested models), and the static check verifies that each plugin's `zeron.luau` is the current SDK copy.

### L8 — Page starts on the last choice (2026-12-11)
Commit `a0b0473`. The profile page opens on the last chosen profile when it still exists, else the store's active profile. The page now says that Pi reads the store at session start, so a running chat keeps its binding; only new chats take the edit.

### L9 — Chip stability (2026-12-11)
Commits `01749ec`, `7c48e81`. Each profile chip captures its own profile name. The chip keeps the user's chosen profile and only falls back to `chat_model` when no profile has been chosen, so applying a profile is not immediately overwritten by the old chat model.

### L10 — Error detail and scope note (2026-12-11)
Commit `fe12943`. A failed profile read/write now shows the bridge's detailed reason (`invalid_change`, the offending model, etc.) instead of only the reason code. The README states the scope: the plugin does not change Pi's global default routing or `settings.json`; the orchestrator goes through Zeron's model API and the repo pin covers role routing for new Pi sessions.