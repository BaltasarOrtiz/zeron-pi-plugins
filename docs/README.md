# Documentation

This directory holds both **user-facing documentation for each plugin** and the **architectural feasibility archive** that guided why this repository is built as pure sandboxed Zeron plugins.

## Why this folder exists

When designing Zeron × Pi integrations, there is a strict boundary between what Zeron's public plugin API exposes and what lives inside Zeron's core Rust harness (`crates/harness/src/pi`). Consolidating the analysis, verification evidence, and per-plugin guides here keeps:

- **Clear product documentation** per plugin (`docs/plugins/`), ready to scale as more Pi/Zeron plugins are added.
- **Architectural rationale** (`docs/analysis/`), explaining *why* certain capabilities (such as reading `gentle-pi` files via a Node bridge or respecting launch/finish subagent granularity) work the way they do instead of modifying Zeron core.
- **Reproducible verification steps** (`docs/test-checklist.md`) for testing plugins cleanly without polluting production environments.

## Directory map

| Path | Purpose |
|---|---|
| [`plugins/pi-profiles.md`](./plugins/pi-profiles.md) | Goal, UI surfaces, settings, repository pinning, permissions, and known limits of **Pi profiles**. |
| [`plugins/pi-subagents.md`](./plugins/pi-subagents.md) | Goal, in-chat live indicator, side-panel & Master–Detail workspace, performance profile, and known limits of **Pi subagents**. |
| [`analysis/feasibility-and-plan.md`](./analysis/feasibility-and-plan.md) | Original feasibility study (Spanish) comparing pure Zeron plugins (Route A — chosen here) vs. a Zeron core Desktop RPC bridge (Route B). |
| [`analysis/verification-log.md`](./analysis/verification-log.md) | Sanitized read-only verification commands and findings observed against Zeron `0.3.30`, Pi `1.9.1`, and `gentle-pi@5.1.0`. |
| [`test-checklist.md`](./test-checklist.md) | Manual smoke-test checklist for verifying both plugins in an isolated or live Zeron instance. |

## Adding documentation for a new plugin

When adding a new plugin under `plugins/<plugin-id>/`:

1. Keep `plugins/<plugin-id>/` restricted to runtime plugin files (`zeron-plugin.json`, `init.luau`, optional `service.luau`, `zeron.luau`, assets) so documentation edits never alter plugin signature hashes or `.zeron-plugin` bundles.
2. Add a dedicated guide at `docs/plugins/<plugin-id>.md` covering **Goal**, **Requirements** (vanilla Pi vs. `gentle-pi` or another Pi package), **UI surfaces**, **Settings**, **Permissions**, and **Limitations**.
3. Register the plugin in the catalog table in the root [`README.md`](../README.md) and in this file's directory map.
