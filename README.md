# Pi plugins for Zeron

Two **pure Zeron plugins**, no core changes:

- **Pi profiles** — list and edit the `gentle-pi` agent-model profiles, and apply one from the composer: the chat's model changes, new chats inherit it, and the repository gets a `gentle-pi` profile pin for its subagent routing.
- **Pi subagents** — a sidebar page that shows the subagents `gentle-pi` is running, read from its task history: agent, status, model, effort, cwd, turns, tokens, elapsed time and the bounded activity thread. It is honest about the limits: the history is written at launch and finish, not on every step, and the plugin cannot cancel a Pi-owned subagent.

The decision, evidence and accepted limitations are in `odd/tasks/pi-profiles-and-subagents.md`. The original analysis lives in `../zeron-pi-plugins-analysis`.

## What it needs

- Zeron with Pi (`gentle-pi` installed in Pi).
- Node on the Zeron device (the plugins' bridge runs it). The plugins ask for `commands` and `service`; Zeron asks you once, as with any plugin.
- No writes to `~/.zeron` or `~/.pi` during development. Tests use fixtures and temp directories.

## Install

Zeron signs a plugin that lives in its plugins folder. Copy the two folders there first (use a scratch data dir if you are testing), then sign and export:

```sh
# Production Zeron:
cp -R plugins/pi-profiles plugins/pi-subagents ~/.zeron/plugins/
zeron plugin sign pi-profiles
zeron plugin sign pi-subagents
zeron plugin export pi-profiles --to dist/
zeron plugin export pi-subagents --to dist/
```

Then **Settings → Plugins → Install…** and pick the `.zeron-plugin` files from `dist/`. For a shared build, attach the files to a GitHub release or point Install at the repository.

For a scratch Zeron, start a dev build from the `zeron` checkout with its own data dir, copy the folders into that data dir's `plugins/`, and allow them there (unsigned plugins load as “Unknown author” and can be allowed for a test):

```sh
cd ../zeron/apps/zgx
cargo build -p zeron --bin zeron-engine   # at the zeron root, once
ZERON_ZGX_ENGINE_DATA=/tmp/zgx-engine \
ZERON_ZGX_ENGINE_HOME=/tmp/zgx-home \
ZERON_ZGX_ENGINE_PORT=27881 \
  cargo run --release -- main
# then:
cp -R ../../zeron-pi-plugins/plugins/pi-profiles /tmp/zgx-engine/plugins/
cp -R ../../zeron-pi-plugins/plugins/pi-subagents /tmp/zgx-engine/plugins/
```

## Develop

```sh
node --test tests/*.test.mjs   # bridge: profiles, writes, pins, task history
node scripts/build.mjs         # embed shared/bridge.js into both service.luau
node scripts/check.mjs         # manifests, permissions, settings, bridge sync
# optional Luau parse check (downloads stylua through npx):
for f in plugins/*/init.luau plugins/*/service.luau; do
  npx --yes @johnnymorganz/stylua-bin --syntax Luau --stdin-filepath "$f" - < "$f" > /dev/null || exit 1
done
```

Current status: the bridge tests pass (14), the four plugin Luau files parse with stylua, the manifests/permissions pass the static check, and the bridge read the real `profiles.json` (3 profiles, 12 roles each) and task history (43 scanned, 0 invalid) read-only. The UI has not been run inside a real Zeron window from this environment; load it in the scratch profile above.

## Layout

```
plugins/pi-profiles/    manifest, init.luau, service.luau, zeron.luau
plugins/pi-subagents/   manifest, init.luau, service.luau, zeron.luau
shared/bridge.js        one Node bridge, embedded into each service.luau
tests/                  fixtures + node:test
scripts/                build and static checks
```

## Limits (accepted with route A)

- The profile selector is a composer chip, not a tab inside Zeron's native model picker (the plugin API has no stable picker extension point).
- Applying a profile cannot change the routing of the **running** Pi session; it updates the chat's orchestrator model and writes a pin for **new** chats in that repository. Existing Pi subagents keep their frozen routing.
- Subagent data comes from `gentle-pi`'s task history, written at launch and finish. No live step/tool progress, no cancel, no live thread.
- Editing profiles is a direct, validated write to `profiles.json` with a backup. It does not reimplement `gentle-pi`'s global "Make default" (routing files, agent frontmatter, rollback).
- Applying a profile does not change Pi's global default routing or `settings.json`. The orchestrator is applied through Zeron's `set_model` / `set_default_model`; the repo pin covers the profile's role routing for new Pi sessions in that repository.