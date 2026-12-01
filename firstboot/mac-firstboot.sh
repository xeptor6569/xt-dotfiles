#!/usr/bin/env bash
# Guided first-boot setup for a new Mac: Homebrew, apps, sane defaults, dotfiles.
#   bash <(curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/firstboot/mac-firstboot.sh) [--yes] [--dry-run]
# Env: DOTFILES_REPO, DOTFILES_REF
set -euo pipefail
# shellcheck disable=SC2088  # "~" in messages is display text, not a path

REPO="${DOTFILES_REPO:-https://github.com/xeptor6569/xt-dotfiles}"
REF="${DOTFILES_REF:-main}"
RAW="${REPO/github.com/raw.githubusercontent.com}/$REF"
YES=0 DRY=0
for a in "$@"; do case "$a" in
  -y|--yes) YES=1;; -n|--dry-run) DRY=1;;
  -h|--help) sed -n '2,4p' "$0"; exit 0;;
  *) echo "unknown arg: $a" >&2; exit 1;;
esac; done
[[ $(uname -s) == Darwin ]] || { echo "error: this is the macOS script; use linux-firstboot.sh on Linux" >&2; exit 1; }
(( EUID != 0 )) || { echo "error: run as your normal user, not root (Homebrew refuses to run as root)" >&2; exit 1; }

SELF_DIR=""; [[ -f ${BASH_SOURCE[0]:-} ]] && SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -n $SELF_DIR && -r $SELF_DIR/../lib/ui.sh ]]; then
  # shellcheck source=../lib/ui.sh
  . "$SELF_DIR/../lib/ui.sh"
else
  _ui="$(mktemp)"; curl -fsSL "$RAW/lib/ui.sh" -o "$_ui" || { echo "error: could not download $RAW/lib/ui.sh" >&2; exit 1; }
  # shellcheck disable=SC1090
  . "$_ui"; rm -f "$_ui"
fi
# shellcheck disable=SC2034  # read by lib/ui.sh
UI_YES=$YES UI_DRY=$DRY UI_NAME=mac-firstboot

brew_env() { eval "$(/opt/homebrew/bin/brew shellenv 2>/dev/null || /usr/local/bin/brew shellenv)"; }
apply_defaults() {
  defaults write NSGlobalDomain KeyRepeat -int 2 &&
  defaults write NSGlobalDomain InitialKeyRepeat -int 15 &&
  defaults write NSGlobalDomain AppleShowAllExtensions -bool true &&
  defaults write com.apple.finder AppleShowAllFiles -bool true &&
  defaults write com.apple.finder ShowPathbar -bool true &&
  defaults write com.apple.dock autohide -bool true || return 1
  killall Finder Dock 2>/dev/null || true
}

ui_banner "xt-dotfiles Mac first boot" "Host   $(uname -n)  (macOS $(sw_vers -productVersion 2>/dev/null || echo '?'), $(uname -m))" \
  "User   $(id -un)" "Mode   $( ((DRY)) && echo 'dry-run (nothing will change)' || echo 'guided' )"

ui_multi "What should be set up?" \
  "#|Apps (Homebrew casks)" \
  "ghostty|Ghostty|GPU terminal, config comes from this repo|on" \
  "docker|Docker Desktop||on" \
  "rectangle|Rectangle|window snapping|on" \
  "raycast|Raycast|launcher|on" \
  "visual-studio-code|Visual Studio Code||on" \
  "font-jetbrains-mono-nerd-font|JetBrains Mono Nerd Font|icons in the terminal|on" \
  "#|System" \
  "defaults|macOS defaults|fast key repeat, show extensions/hidden files/path bar, auto-hide Dock|on" \
  "#|Dotfiles" \
  "dotfiles|Clone repo + run installer|existing rc files are kept (append mode)|on"

ncask=0; for _c in ghostty docker rectangle raycast visual-studio-code font-jetbrains-mono-nerd-font; do ui_has "$_c" && ncask=$((ncask+1)); done
UI_STEP_TOTAL=2; (( ncask )) && UI_STEP_TOTAL=$((UI_STEP_TOTAL+1)); ui_has defaults && UI_STEP_TOTAL=$((UI_STEP_TOTAL+1)); ui_has dotfiles && UI_STEP_TOTAL=$((UI_STEP_TOTAL+1))
if (( ! DRY )); then ui_confirm "Apply these changes?" y || { ui_info "Nothing changed."; exit 0; }; fi

ui_step "Xcode command line tools"
if xcode-select -p >/dev/null 2>&1; then ui_skip "Command line tools" "already installed"
else
  ui_info "A system dialog will open - accept it, wait for it to finish, then re-run this script if brew complains"
  if (( ! DRY )); then xcode-select --install 2>/dev/null || true; fi
fi

ui_step "Homebrew"
if command -v brew >/dev/null || [[ -x /opt/homebrew/bin/brew || -x /usr/local/bin/brew ]]; then
  (( DRY )) || brew_env; ui_skip "Homebrew" "already installed"
else
  ui_info "Installing Homebrew - it will ask for your password"
  if (( ! DRY )); then /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; brew_env; fi
fi

if (( ncask )); then
  ui_step "Apps"
  for c in ghostty docker rectangle raycast visual-studio-code font-jetbrains-mono-nerd-font; do
    ui_has "$c" || continue
    if (( ! DRY )) && brew list --cask "$c" >/dev/null 2>&1; then ui_skip "$c" "already installed"
    else ui_try "$c" brew install --cask "$c" || true; fi
  done
fi

if ui_has defaults; then
  ui_step "macOS defaults"
  ui_try "Key repeat, Finder, Dock" apply_defaults || true
fi

if ui_has dotfiles; then
  ui_step "Dotfiles"
  if [[ -d $HOME/.xt-dotfiles/.git ]]; then ui_try "Update repo" git -C "$HOME/.xt-dotfiles" pull --ff-only || true
  else ui_task "Clone repo" git clone --recurse-submodules --branch "$REF" "$REPO" "$HOME/.xt-dotfiles"; fi
  ui_info "Handing over to install.sh"
  if (( ! DRY )); then
    args=(--append); (( YES )) && args+=(--yes)
    "$HOME/.xt-dotfiles/install.sh" "${args[@]}"
  fi
fi

ui_done "Mac setup complete"
printf '\n  %sNext%s\n' "$C_BOLD" "$C_RESET"
ui_cmd 'exec $SHELL -l'
ui_hint "Ghostty config: ~/.config/ghostty/config (font: JetBrainsMono Nerd Font)"
exit 0
