#!/usr/bin/env bash

export PROFILE_ROOT="$( cd "$( dirname -- "${BASH_SOURCE:-$0}" )" >/dev/null 2>&1 && pwd )"; cd "$PROFILE_ROOT"
if [ -z "$DOTFILES_ROOT" ]; then
    export DOTFILES_ROOT=$(realpath "$PROFILE_ROOT/../..")
fi
export DOTFILES_HOME="${DOTFILES_HOME:-$HOME}"
source "$DOTFILES_ROOT/scripts/dotfiles-rc.sh"

# Profile metadata
name=__NAME__
description="__DESCRIPTION__"
supported_os=(__OS__)  # e.g. (macos linux windows)
package=dotfiles       # or package=(.dir1 .dir2) to cherry-pick an explicit set of folders as the dotfiles package
depends=()             # required profiles, auto-pulled into profiles to install if missing
after=()               # order current profile after these during install
before=()              # order current profile before these during install

# Install upstream packages/binaries (brew, apt, github-release, etc.)
prepare() {
    :
}

# Assemble files in the dotfiles stow package before stowing (clone plugins, build artifacts, etc.)
package() {
    :
}

# Stow dotfiles into $DOTFILES_HOME and run post-install setup
install() {
    stow -v -d "$package" -t "$DOTFILES_HOME" .
    # For array package=(.dir1 .dir2):
    # local IFS='|'; stow -v -d . -t "$DOTFILES_HOME" --ignore="^(?!(${package[*]//./\\.})(/|$)).*" .
}

# Re-prepare and update runtime components
upgrade() {
    prepare
    package
    stow -v -d "$package" -t "$DOTFILES_HOME" .
    # local IFS='|'; stow -v -d . -t "$DOTFILES_HOME" --ignore="^(?!(${package[*]//./\\.})(/|$)).*" .
}

# Unstow dotfiles from $DOTFILES_HOME and clean up
uninstall() {
    stow -v -D -d "$package" -t "$DOTFILES_HOME" .
    # local IFS='|'; stow -v -D -d . -t "$DOTFILES_HOME" --ignore="^(?!(${package[*]//./\\.})(/|$)).*" .
}

if [ "$0" = "$BASH_SOURCE" ]; then
    set -e; "$@"
fi
