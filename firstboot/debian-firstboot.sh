#!/usr/bin/env bash
# Kept so existing one-liners keep working; linux-firstboot.sh covers Debian and Ubuntu.
set -euo pipefail
REPO="${DOTFILES_REPO:-https://github.com/xeptor6569/xt-dotfiles}"
RAW="${REPO/github.com/raw.githubusercontent.com}/${DOTFILES_REF:-main}/firstboot/linux-firstboot.sh"
if [[ -f ${BASH_SOURCE[0]:-} && -f $(dirname "${BASH_SOURCE[0]}")/linux-firstboot.sh ]]; then exec bash "$(dirname "${BASH_SOURCE[0]}")/linux-firstboot.sh" "$@"; fi
curl -fsSL "$RAW" | bash -s -- "$@"
