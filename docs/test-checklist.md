# Manual Test Checklist

Use this checklist to verify the plugins in either an isolated scratch Zeron data directory or your live Zeron installation.

## 1. Automated checks (no Zeron needed)

```sh
npm run build   # embed shared/bridge.js into service.luau files
npm run check   # validate manifests, permissions, SDK copy, bridge sync, no hardcoded home paths
npm test        # run unit tests against fixtures & temp dirs
```

## 2. Install & approve in Zeron

1. Copy `plugins/pi-profiles` and `plugins/pi-subagents` into `<zeron-data-dir>/plugins/` (e.g. `~/.zeron/plugins/`).
2. Open **Settings → Plugins**:
   - Click **It's mine…** on each plugin to sign it with your local key (enables auto re-signing on future edits).
   - Click **Allow** to approve the declared permissions.
   - Verify neither row shows *"Stopped working"* or a placement warning.

## 3. Verify `Pi profiles`

- **Composer chip:** open both a **New chat** and an **existing Pi chat**. Confirm the borderless profile chip sits inline on the composer toolbar right next to the native model picker (no second row).
- **Popover & apply:** click the chip, switch profiles, and confirm:
  - the open chat's model updates (when in a chat);
  - new Pi chats default to that profile's orchestrator;
  - a local repo pin is written inside `.git/gentle-ai/profile-pin.json` (when `pin_mode` is `local`).
- **Editor page:** open **Pi profiles** in the sidebar (`tuning` icon), switch between profile tabs, edit a role or orchestrator field, and click **Save changes**. Confirm `profiles.json.bak` is created (when `backup` is enabled) and changes persist on reload.

## 4. Verify `Pi subagents`

- **Sidebar page:** open **Pi subagents** (`users-group-rounded` icon). Confirm:
  - tasks show their real `label`, model/thinking, duration, turns, tools, and tokens;
  - history is cleanly grouped by project, with filter tabs (`All` / `Running` / `Completed` / `Failed`), project dropdown, and search;
  - clicking a task opens the right-hand inspector with **Overview** (Prompt + Markdown Result) and **Activity** (formatted tool arguments and outputs), plus the **Same session batch** switcher when parallel runs exist.
- **Side panel integration:** open a chat's right-hand panel home and confirm **Pi subagents** appears (shortcut `A`) and opens in compact drill-down mode.
- **Live running behavior:** launch a subagent in a Pi chat and confirm:
  - the live animated pill appears in the chat header (`#page-title`) and opens the side panel tab on click;
  - the run appears under **Running now** with a live 1-second elapsed timer;
  - once finished, the pill disappears and the task moves into **History**.
