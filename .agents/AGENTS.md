# AGENTS.md

This file provides guidance to Coding agents when working with code in this repository.

## Project overview

Profile-based dotfiles repository, PKGBUILD-inspired. Each profile is a self-contained unit that bundles configuration files plus an installation lifecycle, and is wired into `$HOME` via GNU Stow symlinks. There are no daemons or background sync — installation and updates are explicit, manual operations.

## Repository layout

```
dotfiles/
├── bootstrap.sh                        # One-click setup: install profiles from .env, then install CLI
├── .env.example                        # Template for .env (DOTFILES_PROFILES, etc.)
├── scripts/
│   ├── dotfiles-cli.sh                 # CLI entrypoint (executable as `dotfiles`)
│   ├── dotfiles-lib.sh                 # Library functions (profile management, stow helpers)
│   ├── dotfiles-rc.sh                  # Loads .env and lib, idempotent (DOTFILES_RC_LOADED guard)
│   ├── stow/                           # GNU Stow generated from source on Windows (gitignored)
│   ├── templates/
│   │   └── profile.sh                  # Template for `dotfiles create`
│   └── completions/
│       ├── dotfiles.bash               # Bash completion
│       └── dotfiles.zsh                # Zsh completion
└── profiles/
    ├── {name}/                        # Standard profile (tracked, or external clone via DOTFILES_EXTRA_PROFILES)
    │   ├── profile.sh                  # Lifecycle script (see below)
    │   ├── dotfiles/                   # Mirrors $HOME — stowed into ~ on install
    │   │   └── .config/{app}/...
    │   └── build/                      # Profile-local build artifacts (gitignored)
    └── local/                          # Gitignored escape hatch for local-only profiles
        └── {name}/...
```

## CLI (`dotfiles`)

The `dotfiles` CLI is the primary interface. Install via `bash ./bootstrap.sh` (resolves profiles from `.env`, installs them, then symlinks CLI to `~/.local/bin/dotfiles`; on Windows also writes `dotfiles.cmd` beside it).

```bash
# Profile management
dotfiles list                           # List profiles and their status
dotfiles create <name> [description]    # Create profile from template
dotfiles remove <name>                  # Delete profile directory
dotfiles import <name> <path>...        # Import existing dotfiles (stow --adopt)

# Installation
dotfiles status <name>                  # Show detailed install status
dotfiles install <name>...              # prepare + package + resolve conflicts + install
dotfiles uninstall <name>...            # Unstow from $HOME
dotfiles upgrade <name>...              # Upgrade installed profile

# Shell integration
dotfiles completion <bash|zsh>          # Output completion script
# Usage: eval "$(dotfiles completion zsh)"
```

## Profile lifecycle (`profile.sh`)

Each profile declares metadata and defines lifecycle functions:

- `name`, `description`, `supported_os=(...)`, `package=...` (scalar folder such as `dotfiles`, or array such as `(.ssh .agents)`), `depends=(...)`, `after=(...)`, `before=(...)`
- `prepare()` — install upstream packages (brew, apt, pacman, winget, github-release)
- `package()` — assemble files in the dotfiles stow package: download into `build/`, clone plugins, or render templates via `render_templates_<engine>` helpers
- `install()` — stow the dotfiles stow package into `$DOTFILES_HOME`, then start services
- `upgrade()` — rebuild and redeploy dotfiles, update runtime components
- `uninstall()` — stop services, then `stow -v -D` from `$DOTFILES_HOME`

The trailing `if [ "$0" = "$BASH_SOURCE" ]; then set -e; "$@"; fi` makes phases invokable directly: `./profile.sh prepare`.

Reference: [profiles/tmux/profile.sh](profiles/tmux/profile.sh).

## Configuration

`.env` (gitignored, copy from `.env.example`) drives behavior; auto-exported via `set -a` in `dotfiles-rc.sh`.

- `DOTFILES_PROFILES` — comma-separated profile list
- `DOTFILES_EXTRA_PROFILES` — `name=url` pairs (whitespace-tolerant); bootstrap clones each into `profiles/<name>/` and appends names to `DOTFILES_PROFILES`. Used to manage secrets in a separate private repo without coupling to the public framework.
- Profile-specific vars: prefix with profile name (e.g. `YABAI_*`)

Each profile may drop a `.env` at `profiles/<name>/.env`; the framework re-reads all profile `.env` files at every phase invocation, so one profile can publish env vars for downstream profiles.

Runtime exports (set by the framework, not `.env`):
- `DOTFILES_ROOT` — absolute path to repo root
- `DOTFILES_HOME` — stow destination (defaults to `$HOME`)
- `DOTFILES_RC_LOADED` — single-load guard
- `PROFILE_ROOT` — set inside each `profile.sh`

## Stow conventions

Inside `profile.sh`, working directory starts at `$PROFILE_ROOT` and `package` declares the source layout:

```bash
stow -v -d "$package" -t "$DOTFILES_HOME" .      # scalar install
stow -v -D -d "$package" -t "$DOTFILES_HOME" .    # scalar uninstall
# Array package=(.dir1 .dir2):
local IFS='|'; stow -v -d . -t "$DOTFILES_HOME" --ignore="^(?!(${package[*]//./\\.})(/|$)).*" .
```

Stow creates directory-level symlinks (folding), so edits under `profiles/{name}/dotfiles/` are reflected immediately in `$HOME` — no re-stow needed. Re-stow is only required when adding a new top-level path.

On Windows the framework runs under Git Bash. `dotfiles-rc.sh` exports `MSYS=winsymlinks:nativestrict` so Stow and `ln -s` create native NTFS symlinks (requires Developer Mode), and `_dotfiles_ensure_symlinks` verifies this before install, uninstall, and import.

## Working in the repo

- `tmp/`, `build/`, `.backups/`, and `profiles/local/` are gitignored. Per-profile `.gitignore` files exclude build outputs (e.g. `dotfiles/.config/tmux/plugins/`).
- `.env` is gitignored; `.env.example` is committed.
- There is no test suite, linter config, or CI in this repo.

## Project skills

When working on specific aspects of this repo, the following skills exist under `.agents/skills/`:
- `dotfiles-cli` — extending the CLI, library functions, completions, templates, framework code
- `dotfiles-profile` — creating or modifying profiles, stow layout, lifecycle conventions
