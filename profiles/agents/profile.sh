#!/usr/bin/env bash

export PROFILE_ROOT="$( cd "$( dirname -- "${BASH_SOURCE:-$0}" )" >/dev/null 2>&1 && pwd )"; cd "$PROFILE_ROOT"
if [ -z "$DOTFILES_ROOT" ]; then
    export DOTFILES_ROOT=$(realpath "$PROFILE_ROOT/../..")
fi
export DOTFILES_HOME="${DOTFILES_HOME:-$HOME}"
source "$DOTFILES_ROOT/scripts/dotfiles-rc.sh"

# Profile metadata
name=agents
description="Coding agent configs (rules, skills) for Claude Code, Codex, opencode, and other AGENTS.md-aware tools"
supported_os=(linux macos windows)
package=dotfiles
depends=(shell)             # required profiles, auto-pulled into profiles to install if missing
after=()                    # order current profile after these during install
before=()                   # order current profile before these during install

# ---------------------------------------------------------------------------
# Lifecycle
# ---------------------------------------------------------------------------

# Install upstream packages/binaries (brew, apt, github-release, etc.)
prepare() {
    dotfiles_submodule_checkout "$PROFILE_ROOT/dotfiles/.local/share/agents"
    dotfiles_ensure_bun || return 1
    dotfiles_ensure_uv || return 1

    if ! command -v jq &>/dev/null \
        || ! command -v rg &>/dev/null; then
        if command -v brew &>/dev/null; then
            brew install jq ripgrep
        elif command -v apt &>/dev/null; then
            sudo apt install -y jq ripgrep
        elif command -v dnf &>/dev/null; then
            sudo dnf install -y jq ripgrep
        elif command -v yum &>/dev/null; then
            sudo yum install -y jq ripgrep
        elif command -v pacman &>/dev/null; then
            sudo pacman -S --noconfirm jq ripgrep
        elif command -v apk &>/dev/null; then
            sudo apk add -q jq ripgrep
        elif command -v winget &>/dev/null; then
            _dotfiles_winget_install jqlang.jq
            _dotfiles_winget_install BurntSushi.ripgrep.MSVC
        else
            echo "[agents] No supported package manager found" >&2
            return 1
        fi
    fi

    if _agent_enabled AGENTS_CODEX true; then
        _codex_install
    fi
}

# Assemble files in the dotfiles stow package before stowing (clone plugins, build artifacts, etc.)
package() {
    _codex_export_models || return 1
    render_templates_nunjucks "$PROFILE_ROOT/templates" "$package"
}

# Stow dotfiles into $DOTFILES_HOME and run post-install setup
install() {
    # Skills link runs first so $HOME/.agents/skills and each target's parent
    # exist as real dirs before stow — otherwise stow would fold those paths
    # into symlinks pointing at the repo, redirecting skills CLI real-dir
    # writes and Claude Code's runtime state into the dotfiles tree.
    _install_skills_link "$HOME/.agents/skills" "$HOME/.claude/skills"
    mkdir -p "$DOTFILES_HOME/.codex" "$DOTFILES_HOME/.gemini/config" "$DOTFILES_HOME/.gemini/antigravity-cli"
    if _agent_enabled AGENTS_ATIF false; then
        mkdir -p "$DOTFILES_HOME/.config/atif-sql"
    fi
    stow -v -d "$package" -t "$DOTFILES_HOME" .
    _install_vendor_skills
    if _agent_enabled AGENTS_CLAUDE_CODE true; then
        _claude_install install &&
            _claude_sync_plugins install &&
            _claude_sync_mcp
    fi
    if _agent_enabled AGENTS_CODEX true; then
        command -v codex &>/dev/null &&
            _codex_sync_plugins
    fi
    if _agent_enabled AGENTS_ANTIGRAVITY false; then
        _antigravity_install install &&
            _antigravity_sync_plugins install &&
            _antigravity_sync_mcp
    fi
    if _agent_enabled AGENTS_ATIF false; then
        _atif_install install
    fi
    if _agent_enabled AGENTS_HERDR false; then
        _herdr_install install &&
            _herdr_sync_machines
    fi
}

# Re-prepare and update runtime components
upgrade() {
    prepare
    package
    mkdir -p "$DOTFILES_HOME/.gemini/config" "$DOTFILES_HOME/.gemini/antigravity-cli"
    if _agent_enabled AGENTS_ATIF false; then
        mkdir -p "$DOTFILES_HOME/.config/atif-sql"
    fi
    stow -v -d "$package" -t "$DOTFILES_HOME" . || return 1
    _install_vendor_skills
    bun x --bun skills update -g -y
    if _agent_enabled AGENTS_CLAUDE_CODE true; then
        _claude_install upgrade &&
            _claude_sync_plugins upgrade &&
            _claude_sync_mcp
    fi
    if _agent_enabled AGENTS_CODEX true; then
        command -v codex &>/dev/null &&
            _codex_sync_plugins
    fi
    if _agent_enabled AGENTS_ANTIGRAVITY false; then
        _antigravity_install upgrade &&
            _antigravity_sync_plugins upgrade &&
            _antigravity_sync_mcp
    fi
    if _agent_enabled AGENTS_ATIF false; then
        _atif_install upgrade
    fi
    if _agent_enabled AGENTS_HERDR false; then
        _herdr_install upgrade &&
            _herdr_sync_machines
    fi
}

# Unstow dotfiles from $DOTFILES_HOME and clean up
uninstall() {
    stow -v -D -d "$package" -t "$DOTFILES_HOME" .
}

# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------

# Product feature toggles. A value of "true" enables the product's runtime
# installation/sync; anything else disables it. Unset falls back to default.
_agent_enabled() {
    local var="$1" default="${2:-true}"
    local val="${!var:-$default}"
    [ "$val" = "true" ]
}

# OS-level stable machine identifier, matching herdr-core's platform probes.
_machine_id() {
    case "$(dotfiles_current_os)" in
        linux)   tr -d '[:space:]' < /etc/machine-id 2>/dev/null | grep -vx uninitialized || true ;;
        macos)   ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | awk -F'"' '/IOPlatformUUID/ {print $4; exit}' ;;
        windows) MSYS_NO_PATHCONV=1 reg query 'HKLM\SOFTWARE\Microsoft\Cryptography' /v MachineGuid 2>/dev/null | awk '/MachineGuid/ {print $NF; exit}' | tr -d '\r' ;;
    esac
}

# Symlink each agent's skills dir to the shared ~/.agents/skills, so all agents
# see both vendor (real dirs from skills CLI) and own (stowed) skills without
# each maintaining its own copy.
_install_skills_link() {
    local source="$1"
    shift
    mkdir -p "$source"
    local target relative
    for target in "$@"; do
        relative=$(realpath -sm --relative-to="$(dirname "$target")" "$source")

        [ -L "$target" ] && [ "$(readlink "$target")" = "$relative" ] && continue

        if [ -d "$target" ] && [ ! -L "$target" ] && [ -n "$(ls -A "$target")" ]; then
            echo "[agents] $target is a non-empty directory."
            read -rp "  Move contents into $source/ and replace with symlink? [Y/n] " ans
            case "$ans" in
                [nN]*) echo "[agents] aborted; resolve $target manually" >&2; return 1 ;;
                *)
                    mkdir -p "$source"
                    ( shopt -s dotglob; mv "$target"/* "$source/" )
                    ;;
            esac
        fi

        mkdir -p "$(dirname "$target")"
        rm -rf "$target"
        ln -s "$relative" "$target"
    done
}

# Restore vendor skills declared in ~/.agents/.skill-lock.json that aren't
# already on disk. Idempotent: existing skill folders are skipped.
# `-a universal` installs to ~/.agents/skills alone; by default the CLI also
# links each skill into every detected agent's own directory. `skills update`
# refreshes existing locations, so it needs no agent option.
_install_vendor_skills() {
    local lock="$HOME/.agents/.skill-lock.json"
    [ -f "$lock" ] || return 0

    local skill source
    while IFS=$'\t' read -r skill source; do
        [ -d "$HOME/.agents/skills/$skill" ] && continue
        echo "[agents] installing skill $skill from $source"
        bun x --bun skills add -g -y "$source" -s "$skill" -a universal </dev/null
    done < <(jq -r '.skills | to_entries[] | "\(.key)\t\(.value.source)"' "$lock")
}

# ---------------------------------------------------------------------------
# Claude Code
# ---------------------------------------------------------------------------

_claude_install() {
    local mode="${1:-install}"

    if ! command -v claude &>/dev/null; then
        case "$(dotfiles_current_os)" in
            linux|macos)
                (
                    set -o pipefail
                    curl -fsSL https://claude.ai/install.sh | bash
                ) || return 1
                ;;
            windows)
                powershell.exe -NoProfile -Command 'irm https://claude.ai/install.ps1 | iex' || return 1
                ;;
        esac
        export PATH="$HOME/.local/bin:$PATH"
    elif [ "$mode" = "upgrade" ]; then
        claude update || return 1
    fi

    _claude_configure_vscode || return 1
    command -v claude &>/dev/null
}

# Apply the Claude Code extension settings to existing local and Remote SSH
# VS Code settings.
_claude_configure_vscode() {
    local settings=("$HOME/.vscode-server/data/Machine/settings.json")
    case "$(dotfiles_current_os)" in
        linux) settings+=("${XDG_CONFIG_HOME:-$HOME/.config}/Code/User/settings.json") ;;
        macos) settings+=("$HOME/Library/Application Support/Code/User/settings.json") ;;
        windows) settings+=("$(cygpath -u "$APPDATA")/Code/User/settings.json") ;;
    esac

    local existing=() file
    for file in "${settings[@]}"; do
        [ -f "$file" ] && existing+=("$file")
    done
    [ ${#existing[@]} -gt 0 ] || return 0

    bun -i - "${existing[@]}" <<'JS'
        import fs from 'node:fs';
        import * as jsonc from 'jsonc-parser@^3';

        const values = {
            'claudeCode.initialPermissionMode': 'bypassPermissions',
            'claudeCode.allowDangerouslySkipPermissions': true,
            'claudeCode.attachOpenFile': false,
            'claudeCode.attachSelection': false
        };

        for (const file of process.argv.slice(2)) {
            const text = fs.readFileSync(file, 'utf8');
            const source = text.trim() ? text : '{}';
            const errors = [];
            const root = jsonc.parseTree(source, errors, { allowTrailingComma: true });
            if (errors.length || root?.type !== 'object') {
                throw new Error(`${file} is not a valid JSONC object`);
            }

            const eol = text.includes('\r\n') ? '\r\n' : '\n';
            const indent = text.match(/^[ \t]+(?=")/m)?.[0];
            const formattingOptions = {
                insertSpaces: !indent?.includes('\t'),
                tabSize: indent?.length || 4,
                eol
            };
            let edited = source;
            for (const [key, value] of Object.entries(values)) {
                const current = jsonc.findNodeAtLocation(root, [key]);
                if (current && jsonc.getNodeValue(current) === value) continue;
                edited = jsonc.applyEdits(edited, jsonc.modify(edited, [key], value, { formattingOptions }));
            }
            if (edited !== source) {
                fs.writeFileSync(file, edited);
                console.log(`[agents] configured VS Code in ${file}`);
            }
        }
JS
}

# Sync plugins and their marketplaces against ~/.claude/settings.json.
# Settings.json is the declarative source of truth; installed_plugins.json and
# known_marketplaces.json are Claude Code's state logs we read but don't track.
#   mode=install: install missing plugins, skip already-installed.
#   mode=upgrade: install missing, `plugin update` already-installed.
# Marketplace sync runs first either way: unregistered → add (clones source);
# already-registered → update (pulls catalog). One network call per marketplace.
_claude_sync_plugins() {
    local mode="${1:-install}"
    local settings="$HOME/.claude/settings.json"
    [ -f "$settings" ] || return 0
    command -v claude &>/dev/null || {
        echo "[agents] claude CLI not on PATH, skipping plugin sync" >&2
        return 0
    }

    local known="$HOME/.claude/plugins/known_marketplaces.json"
    local name src_type src_ref
    while IFS=$'\t' read -r name src_type src_ref; do
        [ -z "$name" ] && continue
        if [ -f "$known" ] && jq -e --arg n "$name" 'has($n)' "$known" >/dev/null; then
            echo "[agents] updating marketplace $name"
            claude plugin marketplace update "$name" || { echo "[agents] failed to update marketplace $name" >&2; return 1; }
            continue
        fi
        case "$src_type" in
            github|directory)
                echo "[agents] adding marketplace $name ($src_ref)"
                claude plugin marketplace add "$src_ref" || { echo "[agents] failed to add marketplace $name" >&2; return 1; }
                ;;
            *)
                echo "[agents] marketplace $name has unsupported source type '$src_type', skipping" >&2
                ;;
        esac
    done < <(jq -r '.extraKnownMarketplaces // {} | to_entries[] | "\(.key)\t\(.value.source.source)\t\(.value.source.repo // .value.source.path // "")"' "$settings")

    local registry="$HOME/.claude/plugins/installed_plugins.json"
    local rc=0
    local plugin enabled
    while IFS=$'\t' read -r plugin enabled; do
        [ -z "$plugin" ] && continue
        if [ -f "$registry" ] && jq -e --arg p "$plugin" '.plugins[$p] // empty | length > 0' "$registry" >/dev/null; then
            [ "$mode" = "upgrade" ] || continue
            echo "[agents] updating plugin $plugin"
            claude plugin update "$plugin" || { echo "[agents] failed to update $plugin" >&2; rc=1; }
        elif [ "$enabled" = "true" ]; then
            echo "[agents] installing plugin $plugin"
            claude plugin install "$plugin" || { echo "[agents] failed to install $plugin" >&2; rc=1; }
        else
            echo "[agents] installing disabled plugin $plugin"
            claude plugin install "$plugin" || { echo "[agents] failed to install $plugin" >&2; rc=1; }
            claude plugin disable "$plugin" || { echo "[agents] failed to disable $plugin" >&2; rc=1; }
        fi
    done < <(jq -r '.enabledPlugins // {} | to_entries[] | "\(.key)\t\(.value)"' "$settings")

    return "$rc"
}

# Sync shared MCP servers from ~/.agents/mcp/mcp.json into Claude Code's user
# scope, and register `multimodal` directly when the plugin is enabled so its
# tools use mcp__multimodal__* while the plugin's bundled server is denied.
_claude_sync_mcp() {
    command -v claude &>/dev/null || {
        echo "[agents] claude CLI not on PATH, skipping MCP sync" >&2
        return 0
    }

    local shared="$HOME/.agents/mcp/mcp.json"
    local settings="$HOME/.claude/settings.json"
    local registry="$HOME/.claude/plugins/installed_plugins.json"
    local claude_json="$HOME/.claude.json"
    local entries="" rc=0 name payload

    if [ -f "$shared" ]; then
        entries=$(jq -r '
            .mcpServers // {} | to_entries[] | .key as $k | .value as $v |
            ($v.type // (if $v.url then "streamable-http" else "stdio" end)) as $t |
            if $t == "stdio" then
                {type: "stdio", command: $v.command, args: ($v.args // [])}
                + (if ($v.env // {} | length) > 0 then {env: $v.env} else {} end)
            elif ($t == "http" or $t == "streamable-http" or $t == "streamable_http" or $t == "sse") then
                {type: (if $t == "sse" then "sse" else "http" end), url: $v.url}
                + (if ($v.headers // {} | length) > 0 then {headers: $v.headers} else {} end)
            else empty end | "\($k)\t\(tojson)"
        ' "$shared")
    fi

    if [ -f "$settings" ] && jq -e '.enabledPlugins["multimodal@multimodal-mcp"] == true' "$settings" >/dev/null 2>&1; then
        local install_path="" args
        if [ -f "$registry" ]; then
            install_path=$(jq -r '.plugins["multimodal@multimodal-mcp"][0].installPath // empty' "$registry" 2>/dev/null) || true
        fi
        if [ -n "$install_path" ] && [ -d "$install_path" ]; then
            args=$(jq -nc --arg p "$install_path" '["--from", $p, "multimodal-mcp"]')
        else
            args='["multimodal-mcp"]'
        fi
        entries="${entries:+$entries$'\n'}multimodal"$'\t'"$(jq -nc --argjson args "$args" '{type: "stdio", command: "uvx", args: $args}')"
    elif [ -f "$claude_json" ] && jq -e '.mcpServers.multimodal | (.command == "uvx" and ((.args // []) | index("multimodal-mcp") != null))' "$claude_json" >/dev/null 2>&1; then
        echo "[agents] removing Claude MCP multimodal"
        claude mcp remove -s user multimodal >/dev/null || { echo "[agents] failed to remove Claude MCP multimodal" >&2; rc=1; }
    fi

    while IFS=$'\t' read -r name payload; do
        [ -z "$name" ] && continue
        if [ -f "$claude_json" ] && jq -e --arg n "$name" --argjson p "$payload" '(.mcpServers[$n] // null) == $p' "$claude_json" >/dev/null 2>&1; then
            continue
        fi
        if [ -f "$claude_json" ] && jq -e --arg n "$name" '.mcpServers // {} | has($n)' "$claude_json" >/dev/null 2>&1; then
            echo "[agents] updating Claude MCP $name"
            claude mcp remove -s user "$name" >/dev/null || { echo "[agents] failed to remove Claude MCP $name" >&2; rc=1; continue; }
        else
            echo "[agents] adding Claude MCP $name"
        fi
        claude mcp add-json -s user "$name" "$payload" >/dev/null || { echo "[agents] failed to add Claude MCP $name" >&2; rc=1; }
    done <<< "$entries"

    return "$rc"
}

# ---------------------------------------------------------------------------
# Codex
# ---------------------------------------------------------------------------

_codex_install() {
    case "$(dotfiles_current_os)" in
        linux|macos)
            (
                set -o pipefail
                curl -fsSL https://chatgpt.com/codex/install.sh |
                    CODEX_NON_INTERACTIVE=1 \
                    PATH="${CODEX_INSTALL_DIR:-$HOME/.local/bin}:$PATH" sh
            )
            ;;
        windows)
            # The installer unpacks with `tar`; it must resolve to Windows'
            # bsdtar, since Git's GNU tar reads `C:\...` as a remote host.
            CODEX_NON_INTERACTIVE=1 PATH="$(cygpath -u "$SYSTEMROOT")/System32:$PATH" \
                powershell.exe -NoProfile -Command 'irm https://chatgpt.com/codex/install.ps1 | iex' || return 1
            export PATH="${CODEX_INSTALL_DIR:-$(cygpath -u "$LOCALAPPDATA")/Programs/OpenAI/Codex/bin}:$PATH"
            ;;
    esac
}

# Codex requires every catalog entry to carry a full ModelInfo, including a
# ~20KB base_instructions prompt. Take it from the installed binary so the
# prompt matches the runtime, and fall back to upstream when Codex is absent.
_codex_export_models() {
    mkdir -p "$PROFILE_ROOT/build"
    if ! codex debug models --bundled > "$PROFILE_ROOT/build/codex-models.json" 2>/dev/null; then
        curl -fsSL https://raw.githubusercontent.com/openai/codex/main/codex-rs/models-manager/models.json \
            -o "$PROFILE_ROOT/build/codex-models.json" || {
            echo "[agents] failed to obtain a Codex model catalog prototype" >&2
            return 1
        }
    fi
}

_codex_sync_plugins() {
    config="$HOME/.codex/config.toml" bun - <<'JS'
        import fs from 'node:fs';
        import { execFileSync, spawn } from 'node:child_process';
        import { createInterface } from 'node:readline';

        const run = (...args) => execFileSync('codex', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] });
        let server;

        (async () => {
            const config = Bun.TOML.parse(fs.readFileSync(process.env.config, 'utf8'));
            const enabled = new Set(Object.entries(config.plugins || {})
                .filter(([, plugin]) => plugin.enabled).map(([id]) => id));

            run('plugin', 'marketplace', 'upgrade', '--json');
            const installed = new Set(JSON.parse(run('plugin', 'list', '--json'))
                .installed.map(plugin => plugin.pluginId));
            for (const plugin of enabled) {
                if (installed.has(plugin)) continue;
                console.log(`[agents] installing Codex plugin ${plugin}`);
                run('plugin', 'add', plugin, '--json');
            }

            server = spawn('codex', ['app-server', '--stdio'], { stdio: ['pipe', 'pipe', 'inherit'] });
            const messages = createInterface({ input: server.stdout })[Symbol.asyncIterator]();
            const write = message => server.stdin.write(JSON.stringify(message) + '\n');
            let requestId = 0;

            async function rpc(method, params) {
                const id = requestId++;
                write({ method, id, params });
                for (;;) {
                    const { value, done } = await messages.next();
                    if (done) throw new Error('Codex app-server exited');
                    const message = JSON.parse(value);
                    if (message.id !== id) continue;
                    if (message.error) throw new Error(message.error.message);
                    return message.result;
                }
            }

            await rpc('initialize', { clientInfo: { name: 'dotfiles', title: 'dotfiles', version: '1' } });
            write({ method: 'initialized', params: {} });

            const result = await rpc('hooks/list', { cwds: [process.env.PROFILE_ROOT] });
            const trust = Object.fromEntries(result.data.flatMap(entry => entry.hooks)
                .filter(hook => hook.source === 'plugin' && enabled.has(hook.pluginId) &&
                    hook.trustStatus !== 'trusted')
                .map(hook => [hook.key, { trusted_hash: hook.currentHash }]));

            if (Object.keys(trust).length) {
                await rpc('config/batchWrite', {
                    edits: [{ keyPath: 'hooks.state', value: trust, mergeStrategy: 'upsert' }],
                    reloadUserConfig: true
                });
            }

            server.stdin.end();
        })().catch(error => { console.error(`[agents] ${error.message}`); server?.kill(); process.exitCode = 1; });
JS
}

# ---------------------------------------------------------------------------
# Antigravity
# ---------------------------------------------------------------------------

_antigravity_install() {
    local mode="${1:-install}"

    if ! command -v agy &>/dev/null; then
        case "$(dotfiles_current_os)" in
            linux|macos)
                # The installer always appends a PATH export to every shell rc
                # file under $HOME, so give it a throwaway home and pass the
                # real target directory explicitly.
                (
                    set -o pipefail
                    setup_home=$(mktemp -d) || exit 1
                    trap 'rm -rf "$setup_home"' EXIT
                    curl -fsSL https://antigravity.google/cli/install.sh |
                        HOME="$setup_home" bash -s -- --dir "$HOME/.local/bin"
                ) || return 1
                export PATH="$HOME/.local/bin:$PATH"
                ;;
            windows)
                powershell.exe -NoProfile -Command 'irm https://antigravity.google/cli/install.ps1 | iex' || return 1
                export PATH="$(cygpath -u "$LOCALAPPDATA")/agy/bin:$PATH"
                ;;
        esac
    elif [ "$mode" = "upgrade" ]; then
        agy update || return 1
    fi

    command -v agy &>/dev/null
}

# Install the plugins enabled in ~/.gemini/config/config.json. Antigravity has no
# setting for plugin sources, so they are looked up by name in the GitHub
# marketplaces declared in ~/.claude/settings.json. Names found in none of them,
# such as built-in plugins, are skipped.
#   mode=install: install missing plugins, skip already-installed.
#   mode=upgrade: reinstall every plugin; `agy` has no plugin update command.
_antigravity_sync_plugins() {
    mode="${1:-install}" bun - <<'JS'
        import fs from 'node:fs';
        import { execFileSync } from 'node:child_process';

        const home = process.env.HOME;
        const read = path => JSON.parse(fs.readFileSync(`${home}/${path}`, 'utf8'));

        (async () => {
            const pending = new Set(Object.entries(read('.gemini/config/config.json').plugins || {})
                .filter(([name, plugin]) => plugin.enabled && (process.env.mode === 'upgrade' ||
                    !fs.existsSync(`${home}/.gemini/config/plugins/${name}`)))
                .map(([name]) => name));
            if (!pending.size) return;

            for (const { source } of Object.values(read('.claude/settings.json').extraKnownMarketplaces || {})) {
                if (source.source !== 'github') continue;
                const url = `https://raw.githubusercontent.com/${source.repo}/HEAD/.claude-plugin/marketplace.json`;
                const response = await fetch(url);
                if (!response.ok) throw new Error(`failed to fetch ${url}: ${response.status}`);

                for (const plugin of (await response.json()).plugins) {
                    if (plugin.source.source !== 'url' || !pending.delete(plugin.name)) continue;
                    const repo = plugin.source.url.replace(/\.git$/, '');
                    const target = plugin.source.ref ? `${repo}/tree/${plugin.source.ref}` : repo;
                    console.log(`[agents] installing Antigravity plugin ${plugin.name}`);
                    execFileSync('agy', ['plugin', 'install', target], { stdio: ['ignore', 'inherit', 'inherit'] });
                }
            }
        })().catch(error => { console.error(`[agents] ${error.message}`); process.exitCode = 1; });
JS
}

# Merge shared MCP servers from ~/.agents/mcp/mcp.json into Antigravity's global
# mcp_config.json, plus `multimodal` when its config declares models. Only the
# connection fields of managed servers are replaced: machine-local servers and
# per-server settings such as `disabled` and `enabledTools` belong to
# Antigravity, and `agy mcp add` would reset them.
_antigravity_sync_mcp() {
    local shared="$HOME/.agents/mcp/mcp.json"
    local target="$HOME/.gemini/config/mcp_config.json"
    local multimodal=false current="$target" next
    [ -f "$HOME/.agents/mcp/multimodal/config.toml" ] && multimodal=true
    [ -f "$shared" ] || shared=/dev/null
    [ -f "$current" ] || current=/dev/null

    # Antigravity has no legacy SSE transport. Stdio servers inherit the
    # environment, so `"X": "${X}"` passthrough entries are dropped.
    next=$(jq -nS --slurpfile current "$current" --slurpfile shared "$shared" --argjson multimodal "$multimodal" '
        ($current[0] // {}) as $config |
        (($shared[0].mcpServers // {}) | with_entries(
            .value |= (
                . as $v | ($v.type // (if $v.url then "streamable-http" else "stdio" end)) as $t |
                if $t == "stdio" then
                    (($v.env // {}) | with_entries(select(.value != "${\(.key)}"))) as $env |
                    {command: $v.command, args: ($v.args // [])}
                    + (if $v.cwd then {cwd: $v.cwd} else {} end)
                    + (if ($env | length) > 0 then {env: $env} else {} end)
                elif ($t == "http" or $t == "streamable-http" or $t == "streamable_http") then
                    {url: $v.url}
                    + (if ($v.headers // {} | length) > 0 then {headers: $v.headers} else {} end)
                else null end
            ) | select(.value != null)
        )) as $servers |
        ($servers + (if $multimodal then {multimodal: {command: "uvx", args: ["multimodal-mcp"]}} else {} end)) as $managed |
        (($config.mcpServers // {}) | with_entries(select(
            $managed[.key] or .key != "multimodal" or .value.command != "uvx"
            or ((.value.args // []) | index("multimodal-mcp")) == null
        ))) as $existing |
        $config + {mcpServers: ($existing + ($managed | with_entries(
            .key as $k | .value = (($existing[$k] // {})
                | del(.command, .args, .env, .cwd, .type, .url, .serverUrl, .server_url, .headers)) + .value
        )))}
    ') || { echo "[agents] failed to merge MCP servers into $target" >&2; return 1; }

    [ "$next" = "$(jq -S . "$current")" ] && return 0
    mkdir -p "$(dirname "$target")"
    ( umask 077; printf '%s\n' "$next" > "$target.tmp" ) && mv "$target.tmp" "$target" || return 1
    echo "[agents] synced Antigravity MCP servers"
}

# ---------------------------------------------------------------------------
# atif-sql
# ---------------------------------------------------------------------------

_atif_install() {
    local mode="${1:-install}"
    local repo="git+https://github.com/Vigilans/atif-sql.git@dev"

    if ! command -v atif-sql &>/dev/null; then
        uv tool install "$repo" || return 1
        export PATH="${UV_TOOL_BIN_DIR:-$HOME/.local/bin}:$PATH"
    elif [ "$mode" = "upgrade" ]; then
        uv tool install --upgrade "$repo" || return 1
    fi

    # Keep the conditional atif-sql skill's lockfile under atif-sql's own
    # config dir so ~/.agents/.skill-lock.json stays clean for non-atif hosts.
    local lock_root="${XDG_CONFIG_HOME:-$HOME/.config}/atif-sql"
    if [ ! -d "$HOME/.agents/skills/atif-sql" ]; then
        mkdir -p "$lock_root"
        XDG_STATE_HOME="$lock_root" bun x --bun skills add -g -y https://github.com/Vigilans/atif-sql/tree/dev -s atif-sql -a universal </dev/null || return 1
    elif [ "$mode" = "upgrade" ] && [ -f "$lock_root/skills/.skill-lock.json" ]; then
        XDG_STATE_HOME="$lock_root" bun x --bun skills update -g -y </dev/null || return 1
    fi

    command -v atif-sql &>/dev/null
}

# ---------------------------------------------------------------------------
# Herdr
# ---------------------------------------------------------------------------

_herdr_state_root() {
    local base="${XDG_STATE_HOME:-$HOME/.local/state}"
    if [ -z "${XDG_STATE_HOME:-}" ] && [ "$(dotfiles_current_os)" = "windows" ]; then
        base="$(cygpath -u "$LOCALAPPDATA")"
    fi
    printf '%s/herdr-core\n' "$base"
}

_herdr_install() {
    local mode="${1:-install}"

    if ! command -v herdr-core &>/dev/null; then
        case "$(dotfiles_current_os)" in
            linux|macos)
                (
                    set -o pipefail
                    curl -fsSL https://releases.herdr.dev/core/install.sh | sh
                ) || return 1
                export PATH="${HC_INSTALL_DIR:-$HOME/.local/bin}:$PATH"
                ;;
            windows)
                PATH="$(cygpath -u "$SYSTEMROOT")/System32:$PATH" \
                    powershell.exe -NoProfile -Command 'irm https://releases.herdr.dev/core/install.ps1 | iex' || return 1
                export PATH="${HC_INSTALL_DIR:-$(cygpath -u "$LOCALAPPDATA")/Programs/herdr-core}:$PATH"
                ;;
        esac
    elif [ "$mode" = "upgrade" ]; then
        herdr-core update || return 1
    fi

    # Keep the conditional herdr-core skill's lockfile under herdr-core's own
    # state root so ~/.agents/.skill-lock.json stays clean for non-Herdr hosts.
    local state_root
    state_root=$(_herdr_state_root)
    if [ ! -d "$HOME/.agents/skills/herdr-core" ]; then
        mkdir -p "$state_root"
        XDG_STATE_HOME="$state_root" bun x --bun skills add -g -y herdrdev/herdr-core -s herdr-core -a universal </dev/null || return 1
    elif [ "$mode" = "upgrade" ] && [ -f "$state_root/skills/.skill-lock.json" ]; then
        XDG_STATE_HOME="$state_root" bun x --bun skills update -g -y </dev/null || return 1
    fi

    command -v herdr-core &>/dev/null
}

# Seed core.json (when absent and matched by OS machine_id) and incrementally
# merge shared machines from AGENTS_MACHINES_FILE into herdr-core's state dir,
# excluding this host and preserving runtime-observed version/linger fields.
_herdr_sync_machines() {
    local src="${AGENTS_MACHINES_FILE:-$HOME/.agents/machines.json}"
    [ -f "$src" ] || return 0

    local state="$(_herdr_state_root)/${HC_SESSION:-default}"
    local mid core_id="" cur='[]' next
    mid=$(_machine_id)

    mkdir -p "$state"
    if [ ! -f "$state/core.json" ] && [ -n "$mid" ]; then
        jq -e --arg m "$mid" '
            first(.[] | select(
                (.machine_id // "" | ascii_downcase) == ($m | ascii_downcase)
                and (.id | type == "string" and length > 0)
                and (.name | type == "string" and length > 0)
            ) | {id, name: (.name | ascii_downcase)})
        ' "$src" > "$state/core.json.tmp" 2>/dev/null \
            && mv "$state/core.json.tmp" "$state/core.json" \
            || rm -f "$state/core.json.tmp"
    fi

    [ -s "$state/core.json" ] && core_id=$(jq -r '.id // empty' "$state/core.json")
    [ -s "$state/machines.json" ] && cur=$(cat "$state/machines.json")

    next=$(jq --arg m "$mid" --arg id "$core_id" --argjson cur "$cur" '
        ($cur | INDEX(.id)) as $old |
        ([.[] | select(
            (.id | type == "string" and length > 0)
            and ($m == "" or (.machine_id // "" | ascii_downcase) != ($m | ascii_downcase))
            and ($id == "" or .id != $id)
        ) | .name |= ascii_downcase | ($old[.id] // {}) as $o | {
            name,
            target,
            via: (.via // false),
            temporary: (.temporary // false),
            session: (.session // null),
            id,
            host: (.host // $o.host // .name),
            version: (($o.version | select(type == "string" and length > 0)) // .version // ""),
            keeps_running_after_logout: (
                if $o.keeps_running_after_logout != null then $o.keeps_running_after_logout
                elif .keeps_running_after_logout != null then .keeps_running_after_logout
                else null end
            ),
            logout_linger_user: ($o.logout_linger_user // .logout_linger_user // null)
        }]) as $managed |
        ($managed | map(.id)) as $ids |
        $managed + [$cur[] | select(.id as $k | ($ids | index($k)) == null)]
    ' "$src") || return 1

    if ! jq -ne --argjson a "$cur" --argjson b "$next" '$a == $b' >/dev/null 2>&1; then
        printf '%s\n' "$next" > "$state/machines.json.tmp" \
            && mv "$state/machines.json.tmp" "$state/machines.json"
        if command -v herdr-core &>/dev/null; then
            case "$(dotfiles_current_os)" in
                windows) herdr-core server status >/dev/null 2>&1 && herdr-core server restart >/dev/null 2>&1 || true ;;
                *)       pgrep -x herdr-core >/dev/null 2>&1 && herdr-core server restart >/dev/null 2>&1 || true ;;
            esac
        fi
    fi
}

if [ "$0" = "$BASH_SOURCE" ]; then
    set -e; "$@"
fi
