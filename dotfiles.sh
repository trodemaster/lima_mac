#!/bin/bash
# Applies dotfiles with chezmoi (https://chezmoi.io) in a macOS guest. Run it by hand on a
# VM that should have them; no build or boot step calls it, and the CI runners don't want it.
#
# Usage, from the host:
#   limactl shell <instance> /Volumes/lima_mac/dotfiles.sh [github-user]
#
# It runs in the foreground. The first run can take 15-20 minutes, because the dotfiles
# install MacPorts ports too. Safe to repeat: a later run updates to the latest commit.
set -euo pipefail

github_user="${1:-trodemaster}"
bin_dir="$HOME/.local/bin"
chezmoi="$bin_dir/chezmoi"

if [[ "$OSTYPE" != darwin* || "$(sysctl -n kern.hv_vmm_present)" != 1 ]]; then
    echo "dotfiles.sh: run this inside a macOS VM, not on the host" >&2
    exit 1
fi

if [[ ! -x "$chezmoi" ]]; then
    installer=$(mktemp)
    trap 'rm -f "$installer"' EXIT
    curl -fsSL https://get.chezmoi.io -o "$installer"
    sh "$installer" -b "$bin_dir"
fi

if [[ -d "$HOME/.local/share/chezmoi/.git" ]]; then
    "$chezmoi" update --use-builtin-git true
else
    "$chezmoi" init --apply --use-builtin-git true "$github_user"
fi
echo "Dotfiles applied from $github_user"
