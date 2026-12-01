# agents

Cross-tool config for AGENTS.md-aware coding agents (Claude Code, Codex, OpenCode, ...). Stows shared rules and skills under `~/.agents/`, and renders agent definitions into each tool's own directory.

First-party skills under `skills/` are stowed directly from dotfiles. The `AGENTS.md` rules file lives in [Vigilans/agents](https://github.com/Vigilans/agents), pulled in as a submodule at [dotfiles/.local/share/agents/](dotfiles/.local/share/agents/). Vendor skills are not committed: they're declared in `.skill-lock.json` and restored by `npx skills add` at `install` time, so the lock is the source of truth for which third-party skills are pinned.

Per-tool config that can't be shared (Claude Code's `settings.json`, Codex's `config.toml` / `models.json`, OpenCode's `opencode.json`) is rendered at `package` time from [templates/](templates/), interpolating values from the `.env` channel. Shared MCP servers live in `~/.agents/mcp/mcp.json` (rendered from [templates/.agents/mcp/mcp.json.j2](templates/.agents/mcp/mcp.json.j2)) and are merged into Claude Code, Codex, and OpenCode.

`prepare` installs runtime dependencies (`jq`, `node`, `ripgrep`) and installs or updates the standalone Codex CLI on Linux and macOS. `package` exports a Codex model catalog prototype into `build/`. `install` restores vendor skills, ensures Claude Code is available, and syncs configured plugins and Claude MCP servers. `upgrade` updates Codex, Claude Code, vendor skills, Claude plugins, and Claude MCP servers.

The rendered agent files, `settings.json`, `config.toml`, `models.json`, `opencode.json`, and `mcp.json` are `.gitignore`'d so generated output and runtime mutations (Claude Code's `/effort`, Codex's model picker, etc.) don't produce diffs in dotfiles. Codex's runtime-owned `auth.json` is ignored separately.

## Inputs from other profiles

Endpoint and models are declared once, in a tool-agnostic schema this profile owns, and each tool's template adapts them into its own config format. A private `secrets` profile publishes them through the [`.env` channel](../README.md#env-channel):

| Variable | Meaning |
|---|---|
| `AGENTS_BASE_URL` | Gateway endpoint every agent talks to. |
| `AGENTS_API_KEY` | Credential for that endpoint. |
| `AGENTS_MODEL_PROVIDER` | Provider name, for tools that require one. |
| `AGENTS_<ALIAS>_MODEL` | Canonical model ID. Declaring one is what registers `<ALIAS>`. A trailing `[1m]` marks a 1M-context deployment. |
| `AGENTS_<ALIAS>_MODEL_NAME` | Display name shown in model pickers. |
| `AGENTS_<ALIAS>_MODEL_DESCRIPTION` | Description shown under the name in model pickers. |
| `AGENTS_<ALIAS>_REASONING_EFFORT` | Default effort for the model: `minimal`, `low`, `medium`, `high`, `xhigh`, or `max`. |
| `AGENTS_<ALIAS>_MODEL_MODALITIES` | Comma-separated input modalities the model accepts: `text`, `image`, `audio`. Defaults to `text,image`. Without `image`, the model's Codex prompt carries a rule to delegate visual inspection to the `multimodal` subagent. With `audio`, Codex sends recordings and `audio()` tool output and adds local audio input instructions; otherwise, it adds an audio/video delegation pointer to `multimodal`. |
| `AGENTS_MODEL_SUPPORTS_EFFORT_SUFFIX` | Set to `true` for gateways that select effort through the model name rather than a request parameter. |
| `AGENTS_AUTO_COMPACT_LIMIT_1M` | Auto-compaction token budget for long-context models, shared by Codex, Claude Code, and OpenCode. |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL` | Media, omni, or decision model served by [multimodal-mcp](https://github.com/Vigilans/multimodal-mcp), with `<CATEGORY>` one of `IMAGE`, `VIDEO`, `TTS`, `ASR`, `OCR`, `OMNI`, `DECISION`. Declarations are patched incrementally into `.agents/mcp/multimodal/config.toml` (upserting providers by name and models by `(provider, model)` so machine-local entries survive re-renders) and enable the `multimodal` plugin in Claude Code, Codex and OpenCode; without any declared or existing models, the file is removed and the plugin is no longer enabled. These aliases stay out of the chat model lists and out of the rendered config: agents address each model by its model ID, or by `<provider>/<model ID>` when multiple entries in the same category share the model ID. |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_DESCRIPTION` | Description agents use to choose among models in the category. |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_PROVIDER` | `<ID>[/<endpoint>]`: provider serving the model (`<ID>` matched case-insensitively, `-` treated as `_`), with an optional endpoint override such as `gateway/ark` or `gateway/ark/systemone` (defaults to the provider's endpoint). When unset, runs on `AGENTS_BASE_URL` with the `openai` endpoint under `AGENTS_MODEL_PROVIDER` (default `custom`). |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_CAPABILITIES` | Comma-separated [capabilities](https://github.com/Vigilans/multimodal-mcp#capabilities) of the model, such as `generate,edit,reference`. Unset uses the list multimodal-mcp's API notes give for the model; set it for models the API notes lack or for a deployment that supports less. |
| `AGENTS_<CATEGORY>_<ALIAS>_MODEL_DEFAULT` | Set to `true` to mark this declaration as the category's entry under `[defaults]` in `.agents/mcp/multimodal/config.toml`, automatically qualifying it as `<provider>/<model>` when another entry in the same category shares the model ID. Declaring more than one `true` in the same category fails rendering. |
| `AGENTS_<ID>_PROVIDER_ENDPOINT` | Default API type for provider `<ID>`: one of multimodal-mcp's [endpoints](https://github.com/Vigilans/multimodal-mcp#endpoints) (including dialect endpoints such as `vllm/openai`, `vllm/systemone`, `ark/systemone`), defaulting to `openai`. Setting any `AGENTS_<ID>_PROVIDER*` variable declares `<ID>`. |
| `AGENTS_<ID>_PROVIDER_BASE_URL` / `_API_KEY` | API root and credential for provider `<ID>`. Defaults to `AGENTS_BASE_URL` and `AGENTS_API_KEY`, except setting `_API_KEY` alone selects the endpoint's official API. A URL without a path gets the endpoint's default path in multimodal-mcp (`/v1` for `openai`, `/api/v3` for `ark`, etc.); a URL with a path is used as given. |
| `AGENTS_<ID>_PROVIDER_<ENDPOINT>_BASE_URL` | API root of one endpoint of provider `<ID>`, such as `AGENTS_MY_GATEWAY_PROVIDER_ARK_BASE_URL` or `AGENTS_MY_GATEWAY_PROVIDER_ARK_SYSTEMONE_BASE_URL` (underscores in `<ENDPOINT>` map to `/`), for a gateway that mounts each endpoint under its own prefix. These replace `_ENDPOINT` and `_BASE_URL` with multimodal-mcp's per-provider [`endpoints`](https://github.com/Vigilans/multimodal-mcp#endpoints), so each model on the provider names its endpoint (`my-gateway/ark`, `my-gateway/ark/systemone`). |
| `AGENTS_<ID>_PROVIDER` | Display name agents see for provider `<ID>`, when `<ID>` cannot spell it directly. Defaults to `<ID>` lowercased with `_` converted to `-` (`MY_GATEWAY` -> `my-gateway`). |
| `AGENTS_SUBAGENT_<ROLE>_MODEL` | Shared subagent model: a registered alias or a concrete model ID. |
| `AGENTS_SUBAGENT_<ROLE>_REASONING_EFFORT` | Shared subagent effort override. |
| `<CLIENT>_SUBAGENT_<ID>_MODEL` | Client-specific model override; clients are `CODEX`, `CLAUDE_CODE`, and `OPENCODE`. |
| `<CLIENT>_SUBAGENT_<ID>_REASONING_EFFORT` | Client-specific effort override. |
| `AGENTS_CLAUDE_CODE_SUBSCRIPTION_LOGIN` | Set to `true` to retain Claude subscription authentication if the configured provider supports a separate authentication method. |
| `AGENTS_CLAUDE_CODE_ENABLED_MODELS` | Comma-separated model aliases enabled for Claude Code. Matching is case-insensitive; all registered aliases are enabled when unset. |
| `AGENTS_CODEX_CHATGPT_LOGIN` | Set to `true` to require a Codex ChatGPT/API-key login while keeping the gateway credential provider-scoped. |
| `AGENTS_CODEX_ENABLED_MODELS` | Comma-separated model aliases enabled for Codex. Matching is case-insensitive; all registered aliases are enabled when unset. |
| `AGENTS_CODEX_AUTO_REVIEW_MODEL_OVERRIDE` | Approval-review model ID. When unset, preserves the upstream override or uses the sole enabled model with an upstream review policy. |
| `AGENTS_CODEX_MULTI_AGENT_VERSION` | Codex multi-agent backend: `v1` or `v2`, defaulting to `v2`. Sets both the catalog's per-model version and the matching feature flag. |
| `AGENTS_OPENCODE_ENABLED_MODELS` | Comma-separated model aliases enabled for opencode. Matching is case-insensitive; all registered aliases are enabled when unset. |

`{% if VAR %}` guards drop the line when a variable is unset, so omitting the `secrets` profile just yields configs pointing at each tool's official endpoint.

Codex rewrites its own `config.toml` at runtime — selected model and effort, marketplaces, plugin state, MCP paths, trusted projects — so [`templates/.codex/config.toml.j2`](templates/.codex/config.toml.j2) parses the existing file, patches only the keys it owns, and writes the whole document back.

## Custom agents

Claude Code, Codex, and OpenCode share one template per custom agent. Configure its model and reasoning effort once for all three, with per-client overrides.

```sh
AGENTS_SUBAGENT_EXPLORER_MODEL=DEEPSEEK_FLASH
CODEX_SUBAGENT_EXPLORER_MODEL=GPT_LUNA
CODEX_SUBAGENT_EXPLORER_REASONING_EFFORT=max
```

Models accept registered alias or concrete model ID. Client settings override shared settings; an explicit effort overrides the selected alias's effort. An agent's ID is determined by its symlink name in each coding agent. For example, the explorer template is named general-explorer in Claude Code/OpenCode, and the per-client model variable for claude code is CLAUDE_CODE_SUBAGENT_GENERAL_EXPLORER_MODEL.

Edit an agent's [definition](templates/.agents/agents/) to change its instructions.
