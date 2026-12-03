---
name: dotfiles-cli
description: Use this skill when adding or modifying CLI commands in `scripts/dotfiles-cli.sh`, extending library functions in `scripts/dotfiles-lib.sh`, updating shell completions in `scripts/completions/`, modifying the profile template in `scripts/templates/profile.sh`, or changing how `bootstrap.sh` or `scripts/dotfiles-rc.sh` initializes the environment. Triggers whenever work touches `scripts/` — the framework layer that profiles depend on. Also use when deciding whether logic belongs in the CLI/lib versus inside a profile.
---

# Dotfiles CLI

The `dotfiles` CLI (`scripts/dotfiles-cli.sh`) is the primary interface for managing profiles — for both humans and AI agents. Library functions live in `scripts/dotfiles-lib.sh`; the CLI is a thin wrapper that parses arguments, calls lib functions, and formats output.

## Architecture

```
scripts/
├── dotfiles-cli.sh            # CLI entrypoint (arg parsing + output)
├── dotfiles-lib.sh            # Library functions (all logic lives here)
├── dotfiles-rc.sh             # Environment loader (sources .env + lib)
├── stow/                      # GNU Stow generated from source on Windows (gitignored)
├── templates/
│   └── profile.sh             # Template for `dotfiles create`
└── completions/
    ├── dotfiles.bash           # Bash completion
    └── dotfiles.zsh            # Zsh completion
```

`bootstrap.sh` at the repo root:
1. Parses `DOTFILES_EXTRA_PROFILES` (whitespace-tolerant `name=url` pairs) and clones each into `profiles/<name>/`. If the cloned repo isn't a framework profile (verified by `dotfiles_is_profile_dir` grep on `name=` and `supported_os=`), its contents are wrapped under `dotfiles/` and a `profile.sh` is generated from the standard template via `dotfiles_create_profile`. Detection uses grep, not source — remote code only runs at install phase. Each external profile is recorded in the local `.git/info/exclude`, so it stays out of the superproject's index and its name out of tracked files.
2. Appends extra profile names to `DOTFILES_PROFILES`, resolves dependencies and OS filtering via `dotfiles_resolve_profiles`, installs each profile in dependency order.
3. Symlinks the CLI to `~/.local/bin/dotfiles`. On Windows it also writes `~/.local/bin/dotfiles.cmd`, which runs the CLI through Git's `bin\bash.exe` launcher so PowerShell and cmd get the same MINGW64 environment as Git Bash.

## Current commands

```
Profile management:
  list        List profiles and their status
  create      Create a new profile from template
  remove      Remove a profile from the repository
  import      Import dotfiles into a profile (stow --adopt)

Installation:
  status      Show detailed install status for a profile
  install     Install a profile (prepare + package + resolve conflicts + install)
  package     Run the `package()` phase without stowing
  uninstall   Uninstall a profile from the configured home
  upgrade     Upgrade an installed profile

Self management:
  self update    Pull latest dotfiles repository (and initialized submodules)
  self version   Show framework commit SHA, message, and age

Shell integration:
  completion  Output shell completion script (bash|zsh)
```

## Install flow & conflict resolution

`dotfiles install <profile>` runs four stages: `prepare → package → resolve conflicts → install`. The `package()` node here is the profile lifecycle phase; its output is the dotfiles stow package selected by the profile's `package` metadata (or overridden externally via `--package` / `DOTFILES_PACKAGE`).

Before any stage, the commands that write symlinks (`install`, `uninstall`, `import`, where `import` always targets `$HOME`) run `_dotfiles_ensure_symlinks` and then `_dotfiles_ensure_stow`. The first is a no-op except on Windows, where it probes that `ln -s` produces a native symlink. The second installs Stow from the system package manager, or on Windows calls `_dotfiles_build_stow` to generate it from the GNU source tarball into `scripts/stow/`.

When files in `DOTFILES_HOME` conflict with the selected dotfiles stow package, `_dotfiles_resolve_conflicts` prompts per file:

- `[d]iff` — preview with `git diff --no-index` (repeatable, returns to prompt)
- `[b]ackup` — move HOME file to `$DOTFILES_ROOT/.backups/<profile>-<timestamp>/`
- `[k]eep` — copy HOME content into dotfiles dir, remove HOME file (git preserves original)
- `[M]erge` (default) — `_dotfiles_resolve_merge` synthesizes a base from common lines (`diff -u | grep '^ '`), runs `git merge-file` to produce conflict markers, opens `$EDITOR` for resolution, writes result to dotfiles dir

After all conflicts are resolved, the profile's `install()` phase runs stow without conflicts.

## Dotfiles stow package and home overrides

The commands accept:

```text
dotfiles package [--package DIR] [--home DIR] PROFILE
dotfiles install [--package DIR] [--home DIR] PROFILE...
dotfiles upgrade [--package DIR] [--home DIR] PROFILE...
```

Inside `profile.sh`, `package` declares the canonical source relative to `$PROFILE_ROOT` (scalar `package=dotfiles` or array `package=(.ssh .agents)`), and `DOTFILES_HOME` sets the stow destination (`${DOTFILES_HOME:-$HOME}`). `profile.sh` consumes `package` and `DOTFILES_HOME` directly.

When `--package DIR` (or `DOTFILES_PACKAGE` in the caller environment) is set:
- `dotfiles_run_profile` overrides `package="$DIR"` after sourcing a scalar profile, or runs `cd "$DIR"` while preserving `package=(...)` for an array profile.
- `dotfiles package` overlays the profile's canonical static files and symlinks (from `$PROFILE_ROOT/$package` for scalar profiles, or each `$PROFILE_ROOT/<dir>` for array profiles) into `DIR`, excluding `.git`, before running `package()`. Install and upgrade never perform this overlay; an explicitly selected external dotfiles stow package must already be assembled.

A selected external dotfiles stow package accepts exactly one profile. Install keeps that profile without adding its dependencies. `--home` may be used with multiple profiles.

## Environment loading

`dotfiles-rc.sh` is the single loader, guarded by `DOTFILES_RC_LOADED`:
1. Sets `DOTFILES_ROOT` if not already set
2. Sources `.env` with `set -a` (skips if `.env` doesn't exist — repo ships `.env.example`)
3. Restores the caller's exported values over the channel, keeping the `PATH` that `.env` composed
4. Sources `dotfiles-lib.sh`
5. On Windows, exports `MSYS=winsymlinks:nativestrict` and prepends `scripts/stow/bin` to `PATH`

All profiles also source this file, so lib functions are always available inside lifecycle functions.

## Profile discovery

Profiles live in two places:
- `profiles/<name>/` — tracked in the main repo, or cloned via `DOTFILES_EXTRA_PROFILES` (self-protecting via nested `.git/`)
- `profiles/local/<name>/` — gitignored escape hatch for local-only profiles

`dotfiles_discover_profiles` scans both paths. `dotfiles_profile_dir <name>` resolves a name to a directory by searching the two locations in order, used by every lib function that needs the profile path.

## Template system

`scripts/templates/profile.sh` contains `__NAME__`, `__DESCRIPTION__`, `__OS__` placeholders. `dotfiles_create_profile` replaces them via `sed` and auto-detects the current OS via `dotfiles_current_os`.

Profile templates may read runtime-managed state from `DOTFILES_HOME` and fall back to the dotfiles stow package destination.

## Adding a new command

1. Add a `dotfiles_<verb>()` function in `dotfiles-lib.sh` with all logic.
2. Add a `cmd_<verb>()` wrapper in `dotfiles-cli.sh` that validates args and calls the lib function.
3. Add a `case` entry in the dispatch block.
4. Add it to the help text under the right section.
5. Add it to both completion files (`dotfiles.bash` and `dotfiles.zsh`).

## Conventions

### Library functions

- **Naming**: `dotfiles_<verb>` for public functions, `_dotfiles_<name>` for internal helpers.
- **Profile path resolution**: use `dotfiles_profile_dir <name>` to map a profile name to its directory. It searches `profiles/<name>` then `profiles/local/<name>`. All lib functions that take a profile name use this.
- **Framework profile detection**: `dotfiles_is_profile_dir <dir>` greps for `name=` and `supported_os=` in `<dir>/profile.sh` to verify it's a framework profile (not e.g. a POSIX `profile.sh` that just sets PATH). Used by bootstrap to decide whether a cloned repo needs wrapping. Detection is grep-based rather than source-based to avoid running unintended remote code.
- **Profile loading**: use `dotfiles_run_profile <profile> <script>` to source a profile.sh and run a lifecycle function or workflow in a subprocess. This isolates side effects (cd, env changes); after the profile is sourced, `DOTFILES_HOME` is enforced and any external `--package` override is applied to `package` (for scalar profiles) or `$PWD` (for array profiles).
- **Metadata reading**: use `dotfiles_load_profile <name>` which sources in a subshell with `set +u` and emits unit-separated fields, and `_dotfiles_pkg_layout <profile_dir> [override]` to resolve `(_pkg_root, _pkg_starts[])` for scalar or array `package` metadata.
- **Status checking**: `dotfiles_profile_status <name>` returns one of: `installed`, `not installed`, `partial`, `empty`, `no dotfiles`. It compares the profile's scalar or array `package` (or external `DOTFILES_PACKAGE` override) against `DOTFILES_HOME` and handles Stow directory folding.
- **Profile resolution**: `dotfiles_resolve_profiles [profile...]` takes profile names (or discovers all if none given), filters by current OS, and returns a topologically sorted list. It auto-includes dependencies unless `DOTFILES_SKIP_DEPENDENCIES=1`. Used by `bootstrap.sh`; caller is responsible for parsing `DOTFILES_PROFILES` from `.env`.
- **OS detection**: `dotfiles_current_os` returns `macos`, `linux`, or `windows` (Git Bash / MSYS2).
- **User-supplied paths**: pass through `dotfiles_posix_path` before comparing with `$HOME`; on Windows it converts `C:\...` to `/c/...`. The CLI does this for `--home`, `--package`, and `import` arguments.
- **Windows packages**: install with `_dotfiles_winget_install <id>`; it runs winget unattended and pulls the registry `PATH` into the session so the binary is usable in the same run.
- **Errors**: print to stderr and `return 1`. The CLI translates non-zero returns to appropriate exit codes.

### CLI

- `set -euo pipefail` at the top.
- DOTFILES_ROOT resolved via `realpath` on `BASH_SOURCE` to handle the `~/.local/bin/dotfiles` symlink.
- Exit code 2 for usage errors, 1 for runtime errors, 0 for success.
- Commands that accept multiple profiles loop over `"$@"`.
- Destructive operations (`remove`) check install status and refuse if installed.
