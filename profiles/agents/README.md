# agents

Cross-tool configuration for AGENTS.md-aware coding agents. Shared building blocks live under `~/.agents/` (and the [`.env` channel](../README.md#env-channel)), and each enabled product consumes them in its own format.

## Building blocks

### Rules

Global agent instructions live in [Vigilans/agents](https://github.com/Vigilans/agents), tracked as a submodule at [dotfiles/.local/share/agents/](dotfiles/.local/share/agents/) and exposed at `~/.agents/AGENTS.md`.

### Skills

First-party skills under `skills/` are stowed into `~/.agents/skills/`. Third-party vendor skills are not committed: they are pinned in `~/.agents/.skill-lock.json` and restored at `install` time (and updated on `upgrade`) via `bun x --bun skills`.

### MCP

Shared MCP servers live in `~/.agents/mcp/mcp.json` (rendered incrementally from [templates/.agents/mcp/mcp.json.j2](templates/.agents/mcp/mcp.json.j2) so machine-local entries survive re-renders) and are merged into each product's MCP config.

### Subagents

Custom subagents share one template per role under [templates/.agents/agents/](templates/.agents/agents/). Configure a role's model and reasoning effort once, with optional per-client overrides:

| Variable | Meaning |
|---|---|
| `AGENTS_SUBAGENT_<ROLE>_MODEL` | Shared subagent model: a registered alias or concrete model ID. |
| `AGENTS_SUBAGENT_<ROLE>_REASONING_EFFORT` | Shared subagent reasoning effort override. |
| `<CLIENT>_SUBAGENT_<ID>_MODEL` | Client-specific model override (`CLAUDE_CODE`, `CODEX`, `OPENCODE`). |
| `<CLIENT>_SUBAGENT_<ID>_REASONING_EFFORT` | Client-specific reasoning effort override. |

Client settings override shared settings; an explicit effort overrides the selected alias's default effort. An agent's `<ID>` comes from its filename in that product (for example, `explorer.tpl` is linked as `general-explorer` in Claude Code and OpenCode, so its Claude Code override is `CLAUDE_CODE_SUBAGENT_GENERAL_EXPLORER_MODEL`).

```sh
AGENTS_SUBAGENT_EXPLORER_MODEL=DEEPSEEK_FLASH
CODEX_SUBAGENT_EXPLORER_MODEL=GPT_LUNA
CODEX_SUBAGENT_EXPLORER_REASONING_EFFORT=max
```

### Models and endpoints

Chat endpoints and models are declared once through the [`.env` channel](../README.md#env-channel) (typically published by a private `secrets` profile) and adapted into each product's config at `package` time. Omitting the endpoint variables yields configs pointing at each product's official endpoint.

| Variable | Meaning |
|---|---|
| `AGENTS_BASE_URL` | Shared gateway endpoint. |
| `AGENTS_API_KEY` | Credential for that endpoint. |
| `AGENTS_API_KEY_HEADER` | Optional HTTP header carrying `AGENTS_API_KEY` when a product's account login is enabled (for example `x-litellm-api-key`), leaving `Authorization` for the account token to pass through to the gateway. |
| `AGENTS_MODEL_PROVIDER` | Provider name, for products that require one. |
| `AGENTS_<ALIAS>_MODEL` | Canonical model ID; declaring one registers `<ALIAS>`. A trailing `[1m]` marks a 1M-context deployment. |
| `AGENTS_<ALIAS>_MODEL_NAME` | Display name shown in model pickers. |
| `AGENTS_<ALIAS>_MODEL_DESCRIPTION` | Description shown under the name in model pickers. |
| `AGENTS_<ALIAS>_REASONING_EFFORT` | Default reasoning effort: `minimal`, `low`, `medium`, `high`, `xhigh`, or `max`. |
| `AGENTS_<ALIAS>_MODEL_MODALITIES` | Comma-separated input modalities (`text`, `image`, `audio`), defaulting to `text,image`. |
| `AGENTS_MODEL_SUPPORTS_EFFORT_SUFFIX` | Set to `true` for gateways that select effort via a model-name suffix instead of a request parameter. |
| `AGENTS_AUTO_COMPACT_LIMIT_1M` | Auto-compaction token budget for 1M-context models, shared across products. |
| `AGENTS_<ALIAS>_AUTO_COMPACT_LIMIT` | Per-model auto-compaction token budget (`>= 100000` for Claude Code) or `auto` to use the product default instead of `AGENTS_AUTO_COMPACT_LIMIT_1M`. |

### Multimodal

Media, omni, and decision models are served by [multimodal-mcp](https://github.com/Vigilans/multimodal-mcp). Declarations are patched incrementally into `~/.agents/mcp/multimodal/config.toml` (upserting providers by name and models by `(provider, model)` so machine-local entries survive re-renders) and enable the `multimodal` plugin across supported products. Without any declared or existing models, the config file is removed and the plugin is not enabled.

Multimodal aliases stay out of chat model pickers: agents address each model by its model ID, or by `<provider>/<model ID>` when multiple entries in the same category share an ID.

| Variable | Meaning |
|---|---|
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL` | Model ID for `<CATEGORY>` in `IMAGE`, `VIDEO`, `TTS`, `ASR`, `OCR`, `OMNI`, `DECISION` (`EMBEDDING` uses the same `_MODEL`, `_MODEL_PROVIDER`, and `_MODEL_DEFAULT` variables to populate `atif-sql`'s `[embed]` table when `AGENTS_ATIF=true`). |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_DESCRIPTION` | Description agents use to choose among models in the category. |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_PROVIDER` | `<ID>[/<endpoint>]`: provider serving the model (`<ID>` matched case-insensitively, `-` as `_`), with an optional endpoint override such as `gateway/ark` or `gateway/ark/systemone`. Defaults to `AGENTS_BASE_URL` with the `openai` endpoint under `AGENTS_MODEL_PROVIDER` (default `custom`). |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_CAPABILITIES` | Comma-separated [capabilities](https://github.com/Vigilans/multimodal-mcp#capabilities) (e.g. `generate,edit,reference`). Unset falls back to multimodal-mcp's API notes. |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_DEFAULT` | Set to `true` to mark this entry as the category's `[defaults]` target (auto-qualified as `<provider>/<model>` on ID collision). At most one `true` per category. |
| `AGENTS_<ID>_PROVIDER_ENDPOINT` | Default API type for provider `<ID>` ([endpoints](https://github.com/Vigilans/multimodal-mcp#endpoints), including dialects like `vllm/openai`, `vllm/systemone`, `ark/systemone`); defaults to `openai`. Setting any `AGENTS_<ID>_PROVIDER*` variable declares `<ID>`. |
| `AGENTS_<ID>_PROVIDER_BASE_URL` / `_API_KEY` | API root and credential for `<ID>`. Defaults to `AGENTS_BASE_URL` and `AGENTS_API_KEY`, except setting `_API_KEY` alone selects the endpoint's official API. URLs without a path receive the endpoint's default path. |
| `AGENTS_<ID>_PROVIDER_<ENDPOINT>_BASE_URL` | Per-endpoint API root for gateways mounting each endpoint under its own prefix (underscores in `<ENDPOINT>` map to `/`). Replaces `_ENDPOINT` and `_BASE_URL` with per-provider `endpoints`. |
| `AGENTS_<ID>_PROVIDER` | Display name agents see for `<ID>` when `<ID>` cannot spell it directly. Defaults to `<ID>` lowercased with `_` as `-`. |

### Machines

Remote machines shared across products are declared once as a JSON array. The default path is `~/.agents/machines.json`, and `AGENTS_MACHINES_FILE` overrides it. Entries follow `herdr-core`'s [`Machine` schema](https://github.com/herdrdev/herdr-core/blob/master/schema/hc.openrpc.json) and carry a `machine_id` field matching `/etc/machine-id` on Linux, `IOPlatformUUID` on macOS, or `MachineGuid` on Windows so each host identifies and excludes itself. Use OpenSSH `Host` aliases for `target` on shared entries. Entries with `via: true` or `temporary: true` apply only to Herdr.

```json
[{ "name": "box", "target": "box", "id": "<32-hex>", "machine_id": "<os-machine-id>" }]
```

| Variable | Meaning |
|---|---|
| `AGENTS_MACHINES_FILE` | Path to the shared machine list (defaults to `~/.agents/machines.json`). |

## Products

Each product has an `AGENTS_<PRODUCT>` toggle (`true` / `false`). Claude Code and Codex always render their configuration files so the local layout stays complete; their toggles control CLI installation, upgrades, and runtime sync. OpenCode's toggle controls whether its configuration files are rendered, Antigravity's toggle controls `settings.json` and `config.json` rendering, CLI installation, upgrades, and plugin/MCP sync, `AGENTS_ATIF` (`false` by default) controls `~/.config/atif-sql/config.toml` rendering alongside `atif-sql` CLI and skill stub installation, and Herdr's toggle controls `herdr-core` installation, upgrades, skill sync, and machine sync.

| Product | Toggle | Default | Rules | Skills | MCP | Subagents | Multimodal | Machines |
|---|---|---|---|---|---|---|---|---|
| Claude Code | `AGENTS_CLAUDE_CODE` | `true` | `~/.claude/CLAUDE.md` symlink | `~/.claude/skills` symlink | Synced to user scope | `.claude/agents/*.md` | `multimodal` plugin | — |
| Codex | `AGENTS_CODEX` | `true` | `~/.codex/AGENTS.md` symlink | Native `~/.agents/skills` | Merged into `config.toml` | `.codex/agents/*.toml` | `multimodal` plugin + modality hints | — |
| OpenCode | `AGENTS_OPENCODE` | `false` | Falls back to `~/.claude/CLAUDE.md` | Native `~/.agents/skills` | Merged into `opencode.json` | `.config/opencode/agents/*.md` | `multimodal` plugin | — |
| Antigravity | `AGENTS_ANTIGRAVITY` | `false` | `~/.gemini/config/AGENTS.md` symlink | Native `~/.agents/skills` | Merged into `mcp_config.json` | — | `multimodal` MCP server | — |
| atif-sql | `AGENTS_ATIF` | `false` | — | `atif-sql` stub | — | — | — | — |
| Herdr | `AGENTS_HERDR` | `false` | — | `herdr-core` stub | — | — | — | `core.json` + `machines.json` sync |

### Claude Code

- **Config**: Renders `~/.claude/settings.json` (endpoint, model aliases, custom model picker, plugins, permissions) and `.claude/agents/*.md`.
- **Runtime** (gated by `AGENTS_CLAUDE_CODE`): Installs and updates the `claude` CLI, applies VS Code extension settings, syncs marketplaces/plugins from `settings.json`, and merges shared MCP servers into user scope.

| Variable | Meaning |
|---|---|
| `AGENTS_CLAUDE_CODE` | Enable CLI installation/upgrade and runtime plugin/MCP sync (default `true`). |
| `AGENTS_CLAUDE_CODE_ENABLED_MODELS` | Comma-separated model aliases enabled for Claude Code (case-insensitive; all registered aliases when unset). |
| `AGENTS_CLAUDE_CODE_SUBSCRIPTION_LOGIN` | Set to `true` to retain Claude subscription authentication when `AGENTS_API_KEY_HEADER` is set. |
| `AGENTS_CLAUDE_CODE_TOTAL_TOKENS_REMINDER` | Top-level `totalTokensReminder` mode: `true` (`countdown`), `false` (`off`), or a native mode (`off`, `countdown`, `padded-countdown`, `fixed`, `infinite`). |
| `AGENTS_<ALIAS>_TOTAL_TOKENS_REMINDER` | Per-model `modelSettings.<model>.totalTokensReminder` override (same values as `AGENTS_CLAUDE_CODE_TOTAL_TOKENS_REMINDER`; used by `countdown-autocompact-fix`). |

### Codex

- **Config**: Patches `~/.codex/config.toml` incrementally (preserving runtime-managed selections, trusted projects, and unmanaged plugins/MCP servers), generates `~/.codex/models.json` from the bundled model catalog prototype, and renders `.codex/agents/*.toml`. Without `image` in a model's `AGENTS_<ALIAS>_MODEL_MODALITIES`, its prompt delegates visual inspection to `multimodal`; `audio` controls local audio input versus delegation.
- **Runtime** (gated by `AGENTS_CODEX`): Installs and updates the standalone `codex` CLI and syncs enabled Codex plugins and hook trust.

| Variable | Meaning |
|---|---|
| `AGENTS_CODEX` | Enable CLI installation/upgrade and runtime plugin sync (default `true`). |
| `AGENTS_CODEX_ENABLED_MODELS` | Comma-separated model aliases enabled for Codex (case-insensitive; all registered aliases when unset). |
| `AGENTS_CODEX_CHATGPT_LOGIN` | Set to `true` to require a ChatGPT/API-key login; sends `AGENTS_API_KEY` in `AGENTS_API_KEY_HEADER` to pass the ChatGPT token through when set, otherwise keeps the gateway credential provider-scoped. |
| `AGENTS_CODEX_AUTO_REVIEW_MODEL_OVERRIDE` | Approval-review model ID; unset preserves the upstream override or uses the sole enabled model with an upstream review policy. |
| `AGENTS_CODEX_MULTI_AGENT_VERSION` | Multi-agent backend (`v1` or `v2`, default `v2`). Sets both the catalog version and matching feature flag. |

### OpenCode

- **Config** (gated by `AGENTS_OPENCODE`): Renders `~/.config/opencode/opencode.json` (custom provider, effort variants, shared MCP servers, plugins) and `.config/opencode/agents/*.md`. Reads global rules via the `~/.claude/CLAUDE.md` fallback and skills natively from `~/.agents/skills`.

| Variable | Meaning |
|---|---|
| `AGENTS_OPENCODE` | Enable rendering of OpenCode configuration and subagent files (default `false`). |
| `AGENTS_OPENCODE_ENABLED_MODELS` | Comma-separated model aliases enabled for OpenCode (case-insensitive; all registered aliases when unset). |

### Antigravity

- **Config**: Links `~/.gemini/config/AGENTS.md` to the shared rules (Antigravity truncates rule files above 24,000 bytes). When `AGENTS_ANTIGRAVITY` is enabled, patches `~/.gemini/antigravity-cli/settings.json` to run tools without approval prompts (`toolPermission`, `allowNonWorkspaceAccess`) and `~/.gemini/config/config.json` to enable the `cc-safety-net` plugin (requires `node`), preserving every other key. Skills are read natively from `~/.agents/skills` (CLI 1.5.16 or later). Models and endpoints stay on Antigravity's own account login.
- **Runtime** (gated by `AGENTS_ANTIGRAVITY`): Installs and updates the `agy` CLI and the plugins enabled in `config.json`, taking their sources from the GitHub marketplaces in Claude Code's `extraKnownMarketplaces`. Merges shared MCP servers into `~/.gemini/config/mcp_config.json`, preserving machine-local servers and per-server settings such as `disabled`. Registers the [Multimodal](#multimodal) server as `multimodal` when its config exists. Servers using the legacy SSE transport are skipped.

| Variable | Meaning |
|---|---|
| `AGENTS_ANTIGRAVITY` | Enable `settings.json` and `config.json` rendering, `agy` CLI installation/upgrade, and plugin/MCP sync (default `false`). |

### atif-sql

- **Config** (gated by `AGENTS_ATIF`): Renders `~/.config/atif-sql/config.toml` (`all_corpora = true` plus `[embed]` populated from `AGENTS_EMBEDDING_<ALIAS>_MODEL`, preserving unmanaged tables and fields).
- **Runtime** (gated by `AGENTS_ATIF`): Installs and updates `atif-sql` via `uv tool` alongside the `atif-sql` skill stub in `~/.agents/skills/atif-sql`.

| Variable | Meaning |
|---|---|
| `AGENTS_ATIF` | Enable `~/.config/atif-sql/config.toml` rendering, `atif-sql` CLI installation/upgrade, and skill stub sync (default `false`). |

### Herdr

- **Runtime** (gated by `AGENTS_HERDR`): Installs and updates `herdr-core` (`hc`) along with the `herdr-core` skill stub in `~/.agents/skills/herdr-core`. When [Machines](#machines) is present, it seeds `core.json` for a matching local `machine_id` and merges the remaining machines into `herdr-core`'s `machines.json`, preserving runtime-observed versions, linger state, and unmanaged entries.

| Variable | Meaning |
|---|---|
| `AGENTS_HERDR` | Enable `herdr-core` installation, upgrade, skill stub, and machine sync (default `false`). |

## Lifecycle

| Phase | Action |
|---|---|
| `prepare` | Checks out the `agents` submodule, ensures `bun`, `uv`, `jq`, and `ripgrep`, and installs/updates Codex CLI (when `AGENTS_CODEX=true`). |
| `package` | Exports the Codex model catalog prototype into `build/` and renders all [templates/](templates/). |
| `install` | Links `~/.claude/skills` to `~/.agents/skills`, stows the package, restores vendor skills, and runs enabled products' CLI install and runtime sync. |
| `upgrade` | Re-runs `prepare`, `package`, and `stow`, updates vendor skills, and updates enabled products' CLIs and runtime state. |

Rendered configs (`settings.json`, `config.toml`, `models.json`, `opencode.json`, `atif-sql/config.toml`, `mcp.json`, `multimodal/config.toml`, `policy.json`, and generated subagent files) are `.gitignore`'d so generated output and runtime mutations do not dirty the repository. Codex's runtime-owned `auth.json` is ignored separately.
