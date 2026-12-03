# ---------------------------------------------------------------------------
# Profile management
# ---------------------------------------------------------------------------

dotfiles_profile_dir() {
    local name="$1"
    local dir
    for dir in "$DOTFILES_ROOT/profiles/$name" "$DOTFILES_ROOT/profiles/local/$name"; do
        [ -d "$dir" ] && { echo "$dir"; return 0; }
    done
    return 1
}

dotfiles_is_profile_dir() {
    local f="$1/profile.sh"
    [ -f "$f" ] \
        && grep -q '^name=' "$f" \
        && grep -q '^supported_os=' "$f"
}

dotfiles_discover_profiles() {
    local dir
    for dir in "$DOTFILES_ROOT"/profiles/*/ "$DOTFILES_ROOT"/profiles/local/*/; do
        [ -f "$dir/profile.sh" ] && basename "$dir"
    done
}

dotfiles_load_profile() {
    local profile_dir
    profile_dir=$(dotfiles_profile_dir "$1") || return 1
    [ -f "$profile_dir/profile.sh" ] || return 1
    (
        set +u
        name="" description="" supported_os=() depends=() after=() before=()
        source "$profile_dir/profile.sh" 2>/dev/null
        [ -z "$name" ] && return 1
        # Use ASCII Unit Separator (\x1f) — non-whitespace, won't collapse on
        # empty interior fields the way \t would (bash IFS-whitespace rule).
        printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s' \
            "$name" \
            "${description%%$'\n'*}" \
            "$(printf '%s\n' "${supported_os[@]}" | sort | paste -sd ' ' -)" \
            "${depends[*]}" \
            "${after[*]}" \
            "${before[*]}"
    )
}

# Build a Stow --ignore regex keeping only the given top-level entries.
_dotfiles_pkg_ignore() {
    local _esc=() _e
    for _e in "$@"; do
        _e="${_e#./}"; _e="${_e%/}"
        [ -n "$_e" ] && _esc+=("$(printf '%s' "$_e" | sed -E 's/[][(){}.^$*+?|\\]/\\&/g')")
    done
    local IFS='|'
    printf '^(?!(%s)(/|$)).*' "${_esc[*]}"
}

# Source $1/profile.sh into the current subshell and resolve (_pkg_root, _pkg_starts[]).
# Pass $2 as an explicit external root override (or empty for canonical source).
_dotfiles_pkg_layout() {
    local _pdir="$1" _ov="${2:-}"
    [ -f "$_pdir/profile.sh" ] || return 1
    set +u; unset package
    source "$_pdir/profile.sh" >/dev/null 2>&1 || return 1
    if [[ $(declare -p package 2>/dev/null) == "declare -a"* ]]; then
        _pkg_root=$(realpath -m "${_ov:-$_pdir}")
        _pkg_starts=()
        local _e
        for _e in "${package[@]}"; do
            _e="${_e#./}"; _e="${_e%/}"
            [ -n "$_e" ] && _pkg_starts+=("$_e")
        done
    else
        local _sub="${package-dotfiles}"
        if [ -n "$_ov" ]; then _pkg_root=$(realpath -m "$_ov")
        elif [ -n "$_sub" ]; then _pkg_root=$(realpath -m "$_pdir/$_sub")
        else _pkg_root=""
        fi
        _pkg_starts=(.)
    fi
}

_dotfiles_walk_node() {
    local entry="$1" target="$2" rel_path="$3"
    if [ -L "$target" ]; then
        local expected=$(realpath -m "$entry" 2>/dev/null || true)
        local resolved=$(realpath -m "$target" 2>/dev/null || true)
        if [ -n "$expected" ] && [ "$resolved" = "$expected" ]; then
            _found=$((_found + 1))
            [ "${_detail:-0}" -eq 1 ] && _lines+=("  ✓ $rel_path")
        else
            _missing=$((_missing + 1))
            [ "${_detail:-0}" -eq 1 ] && _lines+=("  ✗ $rel_path  (symlink → ${resolved:-$(readlink "$target")})")
        fi
    elif [ -d "$entry" ] && [ ! -L "$entry" ] && [ -d "$target" ]; then
        _dotfiles_walk_dir "$entry" "$target" "${rel_path}/"
    else
        _missing=$((_missing + 1))
        [ "${_detail:-0}" -eq 1 ] || return 0
        if [ -d "$entry" ] && [ ! -L "$entry" ]; then _lines+=("  ✗ $rel_path/  (missing)")
        elif [ -e "$target" ]; then _lines+=("  ✗ $rel_path  (real file, not a symlink)")
        else _lines+=("  ✗ $rel_path  (missing)")
        fi
    fi
}

_dotfiles_walk_dir() {
    local src_dir="$1" target_dir="$2" prefix="$3" entry base
    local _old_nullglob=$(shopt -p nullglob 2>/dev/null)
    shopt -s nullglob
    for entry in "$src_dir"/.* "$src_dir"/*; do
        base="${entry##*/}"
        [[ "$base" == "." || "$base" == ".." ]] && continue
        _dotfiles_walk_node "$entry" "$target_dir/$base" "${prefix}${base}"
    done
    $_old_nullglob
}

_dotfiles_eval_status() {
    local _pkg_root="" _pkg_starts=() _found=0 _missing=0 _any=0 _s
    _dotfiles_pkg_layout "$1" "$2" || return 1
    if [ "${_pkg_starts[*]}" = "." ]; then
        [ -n "$_pkg_root" ] && [ -d "$_pkg_root" ] && { _any=1; _dotfiles_walk_dir "$_pkg_root" "$3" ""; }
    else
        for _s in "${_pkg_starts[@]}"; do
            { [ -e "$_pkg_root/$_s" ] || [ -L "$_pkg_root/$_s" ]; } && _any=1
        done
        if [ "$_any" -eq 1 ]; then
            for _s in "${_pkg_starts[@]}"; do
                if [ -e "$_pkg_root/$_s" ] || [ -L "$_pkg_root/$_s" ]; then
                    _dotfiles_walk_node "$_pkg_root/$_s" "$3/$_s" "$_s"
                else
                    _missing=$((_missing + 1))
                    [ "${_detail:-0}" -eq 1 ] && _lines+=("  ✗ $_s  (missing)")
                fi
            done
        fi
    fi

    if [ "$_any" -eq 0 ]; then _status="no dotfiles"
    elif [ "$_found" -eq 0 ] && [ "$_missing" -eq 0 ]; then _status="empty"
    elif [ "$_missing" -eq 0 ]; then _status="installed"
    elif [ "$_found" -eq 0 ]; then _status="not installed"
    else _status="partial"
    fi
}

dotfiles_profile_status() {
    local profile_dir _ov="" _home
    profile_dir=$(dotfiles_profile_dir "$1") || { echo "no dotfiles"; return; }
    [ -n "${DOTFILES_PACKAGE:-}" ] && _ov=$(realpath -m "$DOTFILES_PACKAGE")
    _home=$(realpath -m "${DOTFILES_HOME:-$HOME}")
    (
        _dotfiles_eval_status "$profile_dir" "$_ov" "$_home" || exit 1
        echo "$_status"
    ) || { echo "error"; return 1; }
}

dotfiles_status_detail() {
    local profile_name="$1" profile_dir _ov="" _home
    profile_dir=$(dotfiles_profile_dir "$profile_name") || { echo "Profile '$profile_name' not found" >&2; return 1; }
    [ -f "$profile_dir/profile.sh" ] || { echo "Profile '$profile_name' not found" >&2; return 1; }
    [ -n "${DOTFILES_PACKAGE:-}" ] && _ov=$(realpath -m "$DOTFILES_PACKAGE")
    _home=$(realpath -m "${DOTFILES_HOME:-$HOME}")

    (
        name="" description="" supported_os=() depends=()
        local _detail=1 _lines=() _status=""
        _dotfiles_eval_status "$profile_dir" "$_ov" "$_home" || { echo "Failed to load profile '$profile_name'" >&2; exit 1; }
        local p_name="${name:-$profile_name}"
        local p_desc="${description%%$'\n'*}"
        local p_os=$(printf '%s\n' "${supported_os[@]}" | sort | paste -sd ' ' -)
        echo "Profile: $p_name ($_status)"
        [ -n "$p_desc" ] && echo "  Description: $p_desc"
        [ -n "$p_os" ] && echo "  OS: $p_os"
        [ ${#depends[@]} -gt 0 ] && echo "  Depends: ${depends[*]}"
        echo ""
        if [ "$_status" = "no dotfiles" ]; then
            echo "  No dotfiles package directory"
        elif [ ${#_lines[@]} -gt 0 ]; then
            printf '%s\n' "${_lines[@]}"
        fi
    )
}

dotfiles_current_os() {
    case "$(uname -s)" in
        Darwin) echo "macos" ;;
        Linux)  echo "linux" ;;
        MINGW*|MSYS*|CYGWIN*) echo "windows" ;;
        *)      echo "$(uname -s | tr '[:upper:]' '[:lower:]')" ;;
    esac
}

# User-supplied paths may arrive in Windows form (C:\...) from PowerShell,
# while the framework compares against $HOME, which Git Bash reports as /c/...
dotfiles_posix_path() {
    case "$(dotfiles_current_os)" in
        windows) cygpath -u "$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

dotfiles_resolve_profiles() {
    local profiles=("$@")

    if [ ${#profiles[@]} -eq 0 ]; then
        profiles=()
        while IFS= read -r _p; do
            profiles+=("$_p")
        done < <(dotfiles_discover_profiles)
    fi

    local current_os
    current_os=$(dotfiles_current_os)

    local _in_set=""
    local install_set=()

    _resolve_profiles() {
        local p="$1"
        case " $_in_set " in *" $p "*) return 0 ;; esac

        local m
        m=$(dotfiles_load_profile "$p") || { echo "Unknown profile: $p" >&2; return 1; }

        local _n _d p_os deps _a _b
        IFS=$'\x1f' read -r _n _d p_os deps _a _b <<< "$m"
        if [ -n "$p_os" ]; then
            case " $p_os " in
                *" $current_os "*) ;;
                *) return 0 ;;
            esac
        fi

        _in_set="$_in_set $p"
        install_set+=("$p")

        if [ "${DOTFILES_SKIP_DEPENDENCIES:-0}" -ne 1 ]; then
            local dep
            for dep in $deps; do
                _resolve_profiles "$dep" || return 1
            done
        fi
    }

    local profile
    for profile in "${profiles[@]}"; do
        _resolve_profiles "$profile" || return 1
    done

    # Collect predecessor edges within install_set.
    # Each line in _edges is "target predecessor" meaning predecessor precedes target.
    local _edges=""
    for profile in "${install_set[@]}"; do
        local m _n _d _o deps after before
        m=$(dotfiles_load_profile "$profile")
        IFS=$'\x1f' read -r _n _d _o deps after before <<< "$m"

        local x
        for x in $deps $after; do
            case " $_in_set " in *" $x "*) ;; *) continue ;; esac
            _edges="${_edges}${profile} ${x}
"
        done
        for x in $before; do
            case " $_in_set " in *" $x "*) ;; *) continue ;; esac
            _edges="${_edges}${x} ${profile}
"
        done
    done

    # Topological sort via DFS over collected edges.
    local _visited="" _in_stack=""
    local order=()

    _topo_visit() {
        local p="$1"
        case " $_visited " in *" $p "*) return 0 ;; esac
        case " $_in_stack " in *" $p "*) echo "Circular dependency: $p" >&2; return 1 ;; esac
        _in_stack="$_in_stack $p"

        local _preds="" _t _x
        while IFS=' ' read -r _t _x; do
            [ -z "$_t" ] && continue
            case "$_t" in "$p") _preds="$_preds $_x" ;; esac
        done <<< "$_edges"

        local prev
        for prev in $_preds; do
            _topo_visit "$prev" || return 1
        done

        _in_stack="${_in_stack/ $p/}"
        _visited="$_visited $p"
        order+=("$p")
    }

    for profile in "${install_set[@]}"; do
        _topo_visit "$profile" || return 1
    done

    echo "${order[@]}"
}

dotfiles_create_profile() {
    local profile_name="$1"
    local description="${2:-}"
    local profile_dir="$DOTFILES_ROOT/profiles/$profile_name"
    local current_os
    current_os=$(dotfiles_current_os)

    [ -f "$profile_dir/profile.sh" ] && { echo "Profile '$profile_name' already exists" >&2; return 1; }

    mkdir -p "$profile_dir/dotfiles"
    sed -e "s/__NAME__/$profile_name/" \
        -e "s/__DESCRIPTION__/$description/" \
        -e "s/__OS__/$current_os/" \
        "$DOTFILES_ROOT/scripts/templates/profile.sh" > "$profile_dir/profile.sh"
    chmod +x "$profile_dir/profile.sh"
}

dotfiles_delete_profile() {
    local profile_name="$1"
    local profile_dir
    profile_dir=$(dotfiles_profile_dir "$profile_name") || { echo "Profile '$profile_name' does not exist" >&2; return 1; }

    local status
    status=$(dotfiles_profile_status "$profile_name") || return 1
    if [ "$status" = "installed" ] || [ "$status" = "partial" ]; then
        echo "Profile '$profile_name' is currently installed. Run 'dotfiles uninstall $profile_name' first." >&2
        return 1
    fi

    rm -rf "$profile_dir"
}

dotfiles_import() {
    local profile_name="$1"
    shift
    local profile_dir
    profile_dir=$(dotfiles_profile_dir "$profile_name") || { echo "Profile '$profile_name' does not exist. Run 'dotfiles create $profile_name' first." >&2; return 1; }

    _dotfiles_ensure_symlinks || return 1
    _dotfiles_ensure_stow || return 1

    local home_norm expanded abs rel path _expanded=() _rels=()
    home_norm=$(realpath -sm "$HOME")
    for path in "$@"; do
        expanded=$(dotfiles_posix_path "${path/#\~/$HOME}")
        [ -L "$expanded" ] && { echo "Cannot import symlink: $path" >&2; return 1; }
        [ -e "$expanded" ] || { echo "Not found: $path" >&2; return 1; }
        abs=$(realpath -sm "$expanded")
        [[ "$abs" == "$home_norm/"* ]] || { echo "Path '$path' is outside \$HOME" >&2; return 1; }
        _expanded+=("$expanded")
        _rels+=("${abs#$home_norm/}")
    done

    (
        local _pkg_root="" _pkg_starts=() _touched=() i _top _s _ok
        _dotfiles_pkg_layout "$profile_dir" "" || exit 1
        [ -n "$_pkg_root" ] || { echo "No dotfiles package configured for '$profile_name'" >&2; exit 1; }
        if [ "${_pkg_starts[*]}" != "." ]; then
            for rel in "${_rels[@]}"; do
                _top="${rel%%/*}"; _ok=0
                for _s in "${_pkg_starts[@]}"; do [ "$_top" = "$_s" ] && _ok=1; done
                [ "$_ok" -eq 1 ] || { echo "Path '$rel' is outside package=(${_pkg_starts[*]})" >&2; exit 1; }
                case " ${_touched[*]} " in *" $_top "*) ;; *) _touched+=("$_top") ;; esac
            done
        fi
        for i in "${!_expanded[@]}"; do
            expanded="${_expanded[$i]}"; rel="${_rels[$i]}"
            mkdir -p "$_pkg_root/$(dirname "$rel")"
            if [ -d "$expanded" ]; then
                [ -e "$_pkg_root/$rel" ] && { echo "Already exists in profile: $rel" >&2; continue; }
                mv "$expanded" "$_pkg_root/$rel"
            else
                touch "$_pkg_root/$rel"
            fi
        done
        local _args=(--adopt -v -d "$_pkg_root" -t "$HOME")
        [ "${_pkg_starts[*]}" = "." ] || _args+=(--ignore="$(_dotfiles_pkg_ignore "${_touched[@]}")")
        stow "${_args[@]}" .
    )
}

dotfiles_run_profile() {
    local profile_name="$1"
    local script="$2"
    local profile_dir
    profile_dir=$(dotfiles_profile_dir "$profile_name") || { echo "Profile '$profile_name' not found" >&2; return 1; }

    [ -f "$profile_dir/profile.sh" ] || { echo "Profile '$profile_name' not found" >&2; return 1; }

    local package_override=""
    [ -n "${DOTFILES_PACKAGE:-}" ] && package_override=$(realpath -m "$DOTFILES_PACKAGE")
    local home_dir=$(realpath -m "${DOTFILES_HOME:-$HOME}")

    profile_dir="$profile_dir" profile_name="$profile_name" \
        package_override="$package_override" home_dir="$home_dir" \
        bash -c 'set -e; unset package; source "$profile_dir/profile.sh"
        export DOTFILES_HOME="$home_dir"
        unset DOTFILES_PACKAGE
        _dotfiles_base_pwd="$profile_dir"
        if [[ $(declare -p package 2>/dev/null) == "declare -a"* ]]; then
            [ -z "$package_override" ] || { _dotfiles_base_pwd="$package_override"; cd "$package_override"; }
        else
            package="${package-dotfiles}"
            if [ -n "$package_override" ]; then
                package="$package_override"
            elif [ -n "$package" ]; then
                package="$(realpath -m "$profile_dir/$package")"
            fi
            [ -z "$package" ] || export DOTFILES_PACKAGE="$package"
        fi
        '"$script"
}

dotfiles_uninstall() {
    local profile_name="$1"
    local status
    status=$(dotfiles_profile_status "$profile_name")

    if [ "$status" = "not installed" ] || [ "$status" = "no dotfiles" ] || [ "$status" = "empty" ]; then
        echo "Profile '$profile_name' is not installed" >&2
        return 1
    fi

    _dotfiles_ensure_symlinks || return 1
    _dotfiles_ensure_stow || return 1

    dotfiles_run_profile "$profile_name" uninstall
}

_dotfiles_ensure_symlinks() {
    case "$(dotfiles_current_os)" in
        windows) ;;
        *) return 0 ;;
    esac

    local probe rc=0
    probe=$(mktemp -d)
    touch "$probe/target"
    if ! { ln -s target "$probe/link" && [ -L "$probe/link" ]; } 2>/dev/null; then
        echo "ERROR: cannot create native symlinks — enable Windows Developer Mode (Settings > System > For developers) or run from an elevated shell" >&2
        rc=1
    fi
    rm -rf "$probe"
    return $rc
}

_dotfiles_ensure_stow() {
    command -v stow &>/dev/null && return 0
    echo "Installing GNU Stow..."
    if command -v brew &>/dev/null; then
        brew install stow
    elif command -v apt &>/dev/null; then
        sudo apt install -y stow
    elif command -v pacman &>/dev/null; then
        sudo pacman -S --noconfirm stow
    elif [ "$(dotfiles_current_os)" = "windows" ]; then
        _dotfiles_build_stow
    else
        echo "ERROR: cannot install stow — no supported package manager found" >&2
        return 1
    fi
}

# Stow is pure Perl and Git Bash ships perl, so generate it from the GNU
# source tarball into scripts/stow (gitignored; bin/ is on PATH via
# dotfiles-rc.sh). Keep the bin/ and lib/ split: NTFS is case-insensitive,
# so bin/stow and lib/Stow/ cannot share a directory.
_dotfiles_build_stow() {
    local version=2.4.1
    local dst="$DOTFILES_ROOT/scripts/stow"
    local src
    src=$(mktemp -d)

    if curl -fsSL "https://ftp.gnu.org/gnu/stow/stow-$version.tar.gz" | tar -xz -C "$src" --strip-components=1; then
        mkdir -p "$dst/bin" "$dst/lib/Stow"
        local f
        for f in bin/stow lib/Stow.pm lib/Stow/Util.pm; do
            sed -e 's|@PERL@|/usr/bin/perl|' \
                -e "s|@VERSION@|$version|" \
                -e 's|@USE_LIB_PMDIR@|use FindBin; use lib "$FindBin::RealBin/../lib";|' \
                "$src/$f.in" > "$dst/$f"
        done
        # Stow reads its default ignore list from Stow.pm's __DATA__ section,
        # which the Makefile fills by appending default-ignore-list.
        cat "$src/default-ignore-list" >> "$dst/lib/Stow.pm"
        # MSYS perl's File::Spec->catdir() returns undef for an empty list,
        # so Stow warns on every link that points at a package's top-level
        # entry — which is every link when the package is ".".
        sed -i 's|my \$pkg_subpath = File::Spec->catdir(@dirs);|my $pkg_subpath = File::Spec->catdir(@dirs) // "";|' "$dst/lib/Stow.pm"
        chmod +x "$dst/bin/stow"
    fi
    rm -rf "$src"
    command -v stow &>/dev/null
}

_dotfiles_stow_conflicts() {
    local package_dir="$1" home_dir="$2"; shift 2
    { stow -n -v -d "$package_dir" -t "$home_dir" "$@" . 2>&1 || true; } \
        | grep 'existing target' \
        | sed -E 's/.*existing target ([^:]*: )?//' \
        | sed 's/ since .*//' \
        || true
}

_dotfiles_resolve_merge() {
    local home_file="$1"
    local dotfiles_file="$2"

    local tmp=$(mktemp)
    local base=$(mktemp)
    # Synthesize base from common lines for three-way merge without a real ancestor
    diff -u "$home_file" "$dotfiles_file" 2>/dev/null | grep '^ ' | sed 's/^ //' > "$base" || true
    cp "$home_file" "$tmp"
    git merge-file "$tmp" "$base" "$dotfiles_file" 2>/dev/null || true
    ${EDITOR:-vim} "$tmp"
    cp "$tmp" "$dotfiles_file"
    rm -f "$tmp" "$base"
}

_dotfiles_resolve_conflicts() {
    local profile_name="$1" package_root extra=()
    if [[ $(declare -p package 2>/dev/null) == "declare -a"* ]]; then
        [ ${#package[@]} -gt 0 ] || return 0
        package_root="${_dotfiles_base_pwd:-$PWD}"
        extra=(--ignore="$(_dotfiles_pkg_ignore "${package[@]}")")
    else
        [ -n "${package:-}" ] && [ -d "$package" ] || return 0
        package_root="$package"
    fi

    local conflicts
    conflicts=$(_dotfiles_stow_conflicts "$package_root" "$DOTFILES_HOME" "${extra[@]}" || true)
    [ -z "$conflicts" ] && return 0

    local backup_dir="$DOTFILES_ROOT/.backups/${profile_name}-$(date +%Y%m%d-%H%M%S)"
    local backed_up=0

    local rel_path
    while IFS= read -r rel_path; do
        [ -z "$rel_path" ] && continue
        local home_file="$DOTFILES_HOME/$rel_path"
        local dotfiles_file="$package_root/$rel_path"

        echo ""
        echo "CONFLICT: $DOTFILES_HOME/$rel_path"

        local choice
        while true; do
            printf '  [d]iff  [b]ackup  [k]eep  [M]erge: '
            read -r choice </dev/tty
            choice="${choice:-m}"
            case "$choice" in
                d|D)
                    git diff --no-index -- "$dotfiles_file" "$home_file" || true
                    ;;
                b|B)
                    mkdir -p "$backup_dir/$(dirname "$rel_path")"
                    mv "$home_file" "$backup_dir/$rel_path"
                    backed_up=1
                    break
                    ;;
                k|K)
                    cp "$home_file" "$dotfiles_file"
                    rm "$home_file"
                    break
                    ;;
                m|M)
                    _dotfiles_resolve_merge "$home_file" "$dotfiles_file"
                    rm "$home_file"
                    break
                    ;;
                *)
                    echo "  Invalid choice. Use d/b/k/m (default: m)"
                    ;;
            esac
        done
    done <<< "$conflicts"

    if [ "$backed_up" -eq 1 ]; then
        echo ""
        echo "Backups saved to $backup_dir/"
    fi
}

dotfiles_install() {
    local profile_name="$1"
    local profile_dir
    profile_dir=$(dotfiles_profile_dir "$profile_name") || { echo "Profile '$profile_name' not found" >&2; return 1; }

    [ -f "$profile_dir/profile.sh" ] || { echo "Profile '$profile_name' not found" >&2; return 1; }

    local status
    status=$(dotfiles_profile_status "$profile_name")
    if [ "$status" = "installed" ]; then
        echo "Profile '$profile_name' is already installed" >&2
        return 1
    fi

    _dotfiles_ensure_symlinks || return 1
    _dotfiles_ensure_stow || return 1

    dotfiles_run_profile "$profile_name" '
        echo "[$profile_name] prepare"
        prepare || exit
        cd "$_dotfiles_base_pwd"

        echo "[$profile_name] package"
        package || exit
        cd "$_dotfiles_base_pwd"

        _dotfiles_resolve_conflicts "$profile_name" || exit

        echo "[$profile_name] install"
        install
    '
}

dotfiles_package() {
    local profile_name="$1"
    local profile_dir
    profile_dir=$(dotfiles_profile_dir "$profile_name") || { echo "Profile '$profile_name' not found" >&2; return 1; }

    [ -f "$profile_dir/profile.sh" ] || { echo "Profile '$profile_name' not found" >&2; return 1; }

    # Copy the canonical dotfiles stow package into the explicit destination, excluding Git metadata.
    if [ -n "${DOTFILES_PACKAGE:-}" ]; then
        local dst_dir=$(realpath -m "$DOTFILES_PACKAGE")
        mkdir -p "$DOTFILES_PACKAGE"
        (
            local _pkg_root="" _pkg_starts=() _existing=() _s
            _dotfiles_pkg_layout "$profile_dir" "" || exit 1
            [ -n "$_pkg_root" ] && [ -d "$_pkg_root" ] && [ "$dst_dir" != "$_pkg_root" ] || exit 0
            for _s in "${_pkg_starts[@]}"; do
                if [ -e "$_pkg_root/$_s" ] || [ -L "$_pkg_root/$_s" ]; then
                    _existing+=("$_s")
                    [ "$_s" != "." ] && [ -d "$_pkg_root/$_s" ] && [ ! -L "$_pkg_root/$_s" ] && mkdir -p "$dst_dir/$_s"
                fi
            done
            [ ${#_existing[@]} -gt 0 ] || exit 0
            cd "$_pkg_root" && find "${_existing[@]}" -name .git -prune -o \( -type f -o -type l \) -exec cp -Pp --parents -t "$dst_dir" {} +
        ) || return 1
    fi

    echo "[$profile_name] package"
    dotfiles_run_profile "$profile_name" package
}

dotfiles_upgrade() {
    local profile_name="$1"
    local profile_dir
    profile_dir=$(dotfiles_profile_dir "$profile_name") || { echo "Profile '$profile_name' not found" >&2; return 1; }
    [ -f "$profile_dir/profile.sh" ] || { echo "Profile '$profile_name' not found" >&2; return 1; }

    local status
    status=$(dotfiles_profile_status "$profile_name") || return 1

    if [ "$status" = "not installed" ]; then
        echo "Profile '$profile_name' is not installed" >&2
        return 1
    fi

    echo "[$profile_name] upgrade"
    dotfiles_run_profile "$profile_name" upgrade
}

# Install a winget package non-interactively. Its installers only extend the
# registry PATH, so pull the new entries into this session afterwards.
_dotfiles_winget_install() {
    winget install -e --accept-source-agreements --accept-package-agreements --id "$1"
    local rc=$?

    local win_path
    win_path=$(powershell.exe -NoProfile -Command \
        '[Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")' \
        | tr -d '\r')
    local IFS=':' dir
    for dir in $(cygpath -p -u "$win_path"); do
        dir="${dir%/}"
        [ -n "$dir" ] || continue
        case ":$PATH:" in
            *":$dir:"*) ;;
            *) PATH="$PATH:$dir" ;;
        esac
    done
    export PATH
    return $rc
}

dotfiles_ensure_gh() {
    command -v gh &>/dev/null && return 0
    echo "Installing GitHub CLI..."
    if command -v brew &>/dev/null; then
        brew install gh
    elif command -v apt &>/dev/null; then
        sudo apt install -y gh
    elif command -v dnf &>/dev/null; then
        sudo dnf install -y gh
    elif command -v yum &>/dev/null; then
        sudo yum install -y gh
    elif command -v pacman &>/dev/null; then
        sudo pacman -S --noconfirm github-cli
    elif command -v winget &>/dev/null; then
        _dotfiles_winget_install GitHub.cli
    else
        echo "ERROR: cannot install gh — no supported package manager found" >&2
        return 1
    fi
}

# Check out a profile's submodule at the commit the superproject locks. The
# tracked lock decides the version, so an upstream change reaches other machines
# by being bumped here.
#
# Skipped when the submodule carries commits the lock doesn't contain:
# `submodule update` checks out unconditionally and would detach away from them
# without warning.
dotfiles_submodule_checkout() {
    local sub="$1"
    local state current locked
    state=$(git -C "$DOTFILES_ROOT" submodule status -- "$sub")

    # "-": submodule not checked out — nothing to compare against the lock yet.
    if [ "${state:0:1}" != "-" ]; then
        # No lock to check out while the gitlink is staged but not committed.
        locked=$(git -C "$DOTFILES_ROOT" ls-tree HEAD "$sub" | awk '{print $3}')
        [ -n "$locked" ] || return 0

        current=$(git -C "$sub" rev-parse HEAD)
        if [ "$current" != "$locked" ] && \
           ! git -C "$sub" merge-base --is-ancestor "$current" "$locked"; then
            echo "[$name] submodule has commits the dotfiles lock doesn't carry — skipping checkout." >&2
            echo "[$name] If this is intentional, bump the superproject:" >&2
            echo "[$name]     cd \"\$DOTFILES_ROOT\" && git add \"$sub\" && git commit -m 'Bump $name'" >&2
            return 0
        fi
    fi

    git -C "$DOTFILES_ROOT" submodule update --init --recursive -- "$sub"
}

dotfiles_ensure_uv() {
    command -v uv &>/dev/null && return 0

    local dir
    for dir in "${UV_INSTALL_DIR:-$HOME/.local/bin}" "${XDG_DATA_HOME:-$HOME/.local/share}/zinit/polaris/bin"; do
        if [ -x "$dir/uv" ] || [ -x "$dir/uv.exe" ]; then
            export PATH="$dir:$PATH"
            return 0
        fi
    done

    case "$(dotfiles_current_os)" in
        linux|macos)
            (
                set -o pipefail
                curl -fsSL https://astral.sh/uv/install.sh | UV_NO_MODIFY_PATH=1 sh
            ) || return 1
            export PATH="${UV_INSTALL_DIR:-$HOME/.local/bin}:$PATH"
            ;;
        windows)
            if command -v winget &>/dev/null; then
                _dotfiles_winget_install astral-sh.uv || return 1
            else
                powershell.exe -NoProfile -Command '$env:UV_NO_MODIFY_PATH="1"; irm https://astral.sh/uv/install.ps1 | iex' || return 1
                export PATH="${UV_INSTALL_DIR:-$HOME/.local/bin}:$PATH"
            fi
            ;;
        *)
            echo "ERROR: unsupported OS for uv installation" >&2
            return 1
            ;;
    esac

    command -v uv &>/dev/null
}

dotfiles_ensure_node() {
    command -v npm &>/dev/null && command -v npx &>/dev/null \
        && node -e 'process.exit(parseInt(process.versions.node) >= 18 ? 0 : 1)' 2>/dev/null \
        && return 0

    if command -v brew &>/dev/null; then
        brew install node
    elif command -v apt &>/dev/null && dpkg --compare-versions "$(apt-cache policy nodejs | awk '/Candidate:/ {print $2}')" ge 18; then
        sudo apt install -y nodejs npm
    elif command -v dnf &>/dev/null && LC_ALL=C dnf -q info nodejs 2>/dev/null | awk '$1 == "Version" && $3 + 0 >= 18 {found=1} END {exit !found}'; then
        sudo dnf install -y nodejs npm
    elif command -v yum &>/dev/null && LC_ALL=C yum -q info nodejs 2>/dev/null | awk '$1 == "Version" && $3 + 0 >= 18 {found=1} END {exit !found}'; then
        sudo yum install -y nodejs npm
    elif command -v pacman &>/dev/null; then
        sudo pacman -S --noconfirm nodejs npm
    elif command -v apk &>/dev/null; then
        sudo apk add -q nodejs npm
    elif command -v winget &>/dev/null; then
        _dotfiles_winget_install OpenJS.NodeJS.LTS
    elif [ -x "${XDG_DATA_HOME:-"$HOME/.local/share"}/zinit/plugins/node/bin/node" ]; then
        local zinit_home="${XDG_DATA_HOME:-"$HOME/.local/share"}/zinit"
        local node_dir="$zinit_home/plugins/node"
        local zinit_bin="$zinit_home/polaris/bin"

        mkdir -p "$zinit_bin"
        ln -sf "$node_dir/bin/node" "$zinit_bin/node"
        ln -sf "$node_dir/lib/node_modules/npm/bin/npm-cli.js" "$zinit_bin/npm"
        ln -sf "$node_dir/lib/node_modules/npm/bin/npx-cli.js" "$zinit_bin/npx"
        export PATH="$zinit_bin:$PATH"
    else
        echo "ERROR: Node.js 18 or newer is required" >&2
        return 1
    fi
}

dotfiles_ensure_bun() {
    command -v bun &>/dev/null && return 0

    local bun_bin="${BUN_INSTALL:-$HOME/.bun}/bin"
    if [ -x "$bun_bin/bun" ] || [ -x "$bun_bin/bun.exe" ]; then
        export PATH="$bun_bin:$PATH"
        return 0
    fi

    case "$(dotfiles_current_os)" in
        linux|macos)
            (
                set -o pipefail
                curl -fsSL https://bun.sh/install | bash
            ) || return 1
            export PATH="$bun_bin:$PATH"
            ;;
        windows)
            if command -v winget &>/dev/null; then
                _dotfiles_winget_install Oven-sh.Bun || return 1
            else
                powershell.exe -NoProfile -Command 'irm https://bun.sh/install.ps1 | iex' || return 1
                export PATH="$bun_bin:$PATH"
            fi
            ;;
        *)
            echo "ERROR: unsupported OS for bun installation" >&2
            return 1
            ;;
    esac

    command -v bun &>/dev/null
}

# Render Nunjucks templates from <src> tree to <dst> tree, mirroring structure
# and stripping the .j2 suffix. Non-.j2 files are ignored. Context is
# process.env — vars published via the .env channel are accessible as
# {{ VAR_NAME }} in templates. os.platform identifies the rendering platform;
# relative_path is the output path relative to dst.
#
# Dependencies are loaded ephemerally via `bun -i` (--install=fallback, cached
# in Bun's global cache), avoiding any committed package.json or node_modules.
render_templates_nunjucks() {
    local src="$1" dst="$2"
    [ -d "$src" ] || return 0
    src="$src" dst="$dst" bun -i - <<'JS'
        import path from 'node:path';
        import fs from 'node:fs';
        import nunjucks from 'nunjucks@^3';
        import * as toml from 'smol-toml@^1';
        const { src, dst } = process.env;
        const context = { ...process.env, HOME: process.env.HOME?.replaceAll('\\', '/') };
        const env = nunjucks.configure(src, { autoescape: false, throwOnUndefined: true });
        env.addGlobal('fs', {
            readFile(filename) {
                return fs.existsSync(filename) ? fs.readFileSync(filename, 'utf8') : null;
            }
        });
        env.addGlobal('fail', message => { throw new Error(message); });
        env.addGlobal('toml', {
            parse: toml.parse,
            stringify: toml.stringify,
            merge(target, key, value) {
                return { ...target, [key]: value };
            }
        });
        env.addGlobal('json', {
            parse: JSON.parse,
            merge(target, key, value) {
                return { ...target, [key]: value };
            }
        });
        (function walk(rel) {
            for (const e of fs.readdirSync(path.join(src, rel), { withFileTypes: true })) {
                const r = path.join(rel, e.name);
                if (e.isDirectory()) walk(r);
                else if (e.name.endsWith('.j2')) {
                    const relative_path = r.replace(/\.j2$/, '').split(path.sep).join('/');
                    const out = path.join(dst, relative_path);
                    const profile = path.dirname(src);
                    const rendered = env.render(r, { ...context, os: { environ: context, platform: process.platform }, relative_path });
                    // An empty render means the file is not wanted: drop any stale output.
                    if (!rendered.trim()) {
                        console.log('SKIP: ' + path.join(path.relative(profile, src), r));
                        fs.rmSync(out, { force: true });
                        continue;
                    }
                    console.log('RENDER: ' + path.join(path.relative(profile, src), r) + ' => ' + path.relative(profile, out));
                    fs.mkdirSync(path.dirname(out), { recursive: true });
                    fs.writeFileSync(out, rendered);
                }
            }
        })('');
JS
}
