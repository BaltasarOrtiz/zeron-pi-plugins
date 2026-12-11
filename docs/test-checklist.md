# Scratch test checklist

The environment is isolated:

- Zeron engine data: `/tmp/zeron-test/engine`
- App data: `/tmp/zeron-test/xdg-*`
- Port: `27881`
- Logs: `/tmp/zeron-test/logs/`
- Pi: **the real `~/.pi`**, because the test needs your profiles and task history. A test chat can create a real Pi session; it does not touch `~/.zeron`.

## 1. Open the window

The launcher starts `zeron-zgx main` detached. If onboarding appears, use **Skip for now**; no account is needed for the local test.

## 2. Allow the two plugins

**Settings → Plugins**:

- **Pi profiles** — asks for `service`, `commands` (Node), `models.read` and `models.set`. Allow them.
- **Pi subagents** — asks for `service`, `commands` (Node) and `files.read`. Allow them.

They are unsigned in the scratch data dir, so they may show as “Unknown author” until allowed. That is expected.

## 3. Pi profiles

- Open **Pi profiles** in the sidebar.
- Expect your three real profiles (`claude-balanced`, `aperture-deepseek`, `mixed`) and 12 roles each.
- The composer shows a **Profile** selector. Choosing one:
  - changes the chat's model (if a chat is open);
  - sets the default model for new chats;
  - writes a local `gentle-pi` pin for the current repo's new subagents.
- Editing is real: **Save changes writes your real `~/.pi/gentle-ai/profiles.json`** and keeps `profiles.json.bak`. Use a copy if you only want to inspect the UI.
- Applying a profile does not change the routing of the running Pi session; only new chats/pins.

## 4. Pi subagents

- Open **Pi subagents** in the sidebar.
- Expect the real task history from `~/.pi/agent/gentle-agents/tasks` (43 files on this machine, mostly completed).
- Click **Thread** on a task to read its bounded activity thread.
- Start a Pi subagent in a chat to see a running row (status appears at launch, not step by step).

## 5. What to report

If something fails, note:

- the exact screen and text;
- `Settings → Plugins` row problem (it often says why);
- the tail of `/tmp/zeron-test/logs/app.log`;
- the engine log under `/tmp/zeron-test/engine/logs/` if it exists.

## Stop

```sh
kill "$(cat /tmp/zeron-test/app.pid)"
```

If the engine survives, stop the scratch engine only:

```sh
pkill -f '/tmp/zeron-test/engine'
```