#!/usr/bin/env bash
# Remove dotfiles wiring and restore the most recent backups. Packages are left installed.
# Usage: uninstall.sh [--yes] [--dry-run]
set -euo pipefail
# shellcheck disable=SC2088  # "~" in messages is display text, not a path

YES=0 DRY=0
for a in "$@"; do case "$a" in
  -y|--yes) YES=1;; -n|--dry-run) DRY=1;;
  -h|--help) sed -n '2,3p' "$0"; exit 0;;
  *) echo "unknown arg: $a" >&2; exit 1;;
esac; done

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES="${DOTFILES:-$HOME/.xt-dotfiles}"
# shellcheck source=lib/ui.sh
. "$SELF_DIR/lib/ui.sh"
# shellcheck disable=SC2034  # read by lib/ui.sh
UI_YES=$YES UI_DRY=$DRY UI_NAME=uninstall

# file|pattern that identifies our include line (a plain list: macOS ships bash 3.2, which has no associative arrays)
TARGETS=(
  "$HOME/.zshrc|xt-dotfiles/shell/common.sh"
  "$HOME/.bashrc|xt-dotfiles/shell/common.sh"
  "$HOME/.tmux.conf|xt-dotfiles/tmux.conf"
  "$HOME/.gitconfig|xt-dotfiles/gitconfig"
  "$HOME/.ssh/config|xt-dotfiles/ssh_config"
  "$HOME/.config/ghostty/config|xt-dotfiles/ghostty/config"
)

ui_banner "xt-dotfiles uninstall" "Repo   $DOTFILES" "Mode   $( ((DRY)) && echo 'dry-run (nothing will change)' || echo 'restores backups, removes include lines' )"

printf '\n  %sFound%s\n' "$C_BOLD" "$C_RESET"
found=0
for t in "${TARGETS[@]}"; do
  rc="${t%%|*}"; pat="${t#*|}"; shown="$(ui_tilde "$rc")"
  latest="$(ls -t "$rc".bak.* 2>/dev/null | head -1 || true)"
  if [[ -L $rc && $(readlink "$rc") == "$DOTFILES/"* ]]; then
    found=$((found+1)); ui_info "$shown" "symlink to repo${latest:+; will restore $(basename "$latest")}"
  elif [[ -f $rc ]] && grep -q "$pat" "$rc"; then
    found=$((found+1)); ui_info "$shown" "contains an include line (will be removed)"
  else ui_skip "$shown" "not wired"; fi
done
(( found )) || { ui_info "Nothing to undo."; exit 0; }
if (( ! DRY )); then ui_confirm "Undo these $found item(s)?" y || { ui_info "Nothing changed."; exit 0; }; fi

UI_STEP_TOTAL=1; ui_step "Restoring"
for t in "${TARGETS[@]}"; do
  rc="${t%%|*}"; pat="${t#*|}"; shown="$(ui_tilde "$rc")"
  if [[ -L $rc && $(readlink "$rc") == "$DOTFILES/"* ]]; then
    latest="$(ls -t "$rc".bak.* 2>/dev/null | head -1 || true)"
    if (( DRY )); then ui__line "$S_DRY" "$C_DIM" "$shown" "would unlink${latest:+ and restore $(basename "$latest")}"; continue; fi
    rm "$rc"
    if [[ -n $latest ]]; then mv "$latest" "$rc"; ui_ok "$shown" "restored from $(basename "$latest")"; else ui_ok "$shown" "unlinked"; fi
  elif [[ -f $rc ]] && grep -q "$pat" "$rc"; then
    if (( DRY )); then ui__line "$S_DRY" "$C_DIM" "$shown" "would remove include line"; continue; fi
    # strip the include/source line and our "# dotfiles" marker
    sed -i.tmp -e "\#$pat#d" -e '/^# dotfiles$/d' "$rc" && rm -f "$rc.tmp"
    ui_ok "$shown" "include line removed"
  fi
done

ui_done "Done"
printf '\n  %sLeft in place%s\n' "$C_BOLD" "$C_RESET"
ui_hint "Packages and the login shell. Revert the shell with: chsh -s /bin/bash"
ui_hint "Remove the repo with: rm -rf $DOTFILES"
exit 0
