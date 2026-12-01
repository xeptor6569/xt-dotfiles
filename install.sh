#!/usr/bin/env bash
# Terminal QoL installer for Debian 13, Ubuntu 24.04+ and macOS. Idempotent; safe on existing systems.
#
# Interactive: pick components from a checklist, review the plan, confirm. Every step shows live progress.
# Non-interactive (--yes, or no tty): accepts defaults, prints plain text.
# shellcheck disable=SC2088  # "~" in messages is display text, not a path
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: install.sh [--yes] [--dry-run] [--append|--link] [--no-packages] [--no-chsh]

  -y, --yes        non-interactive: accept defaults (also implied when there is no tty)
  -n, --dry-run    show the plan and every action, change nothing
      --append     existing rc/config files: keep them, add one include line
      --link       existing rc/config files: back up, replace with symlinks into the repo
      --no-packages  skip apt/brew and tool downloads
      --no-chsh    never change the login shell
  -h, --help       this text

Env: DOTFILES=<repo dir> (default ~/.xt-dotfiles)   NO_COLOR=1 for plain output
EOF
}

YES=0 DRY=0 PKGS=1 CHSH=1 RCMODE=""
for a in "$@"; do case "$a" in
  --yes|-y) YES=1;; --dry-run|-n) DRY=1;; --append) RCMODE="append";; --link) RCMODE="link";;
  --no-packages) PKGS=0;; --no-chsh) CHSH=0;;
  -h|--help) usage; exit 0;;
  *) echo "unknown arg: $a" >&2; usage >&2; exit 1;;
esac; done

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES="${DOTFILES:-$HOME/.xt-dotfiles}"
OS="$(uname -s)"
USER="${USER:-$(id -un)}"
CUR_SHELL="${SHELL:-}"
HOST="${HOSTNAME:-$(uname -n)}"

# shellcheck source=lib/ui.sh
. "$SELF_DIR/lib/ui.sh"
# shellcheck disable=SC2034  # read by lib/ui.sh
UI_YES=$YES UI_DRY=$DRY UI_NAME=install

# DISTRO: debian | ubuntu | macos | <other os-release ID>. DISTRO_FAMILY: debian (apt) | macos | unknown.
DISTRO="" DISTRO_FAMILY=unknown
if [[ $OS == Darwin ]]; then DISTRO=macos DISTRO_FAMILY=macos
elif [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  DISTRO="$(. /etc/os-release && echo "${ID:-linux}")"
  DISTRO_ID_LIKE="$(. /etc/os-release && echo "${ID_LIKE:-}")"
  case "$DISTRO $DISTRO_ID_LIKE" in *debian*|*ubuntu*) DISTRO_FAMILY=debian;; esac
fi

DEB_PKGS=(zsh git curl wget unzip tmux htop btop ncdu duf tree jq eza bat fd-find ripgrep fzf
          zoxide git-delta tealdeer fastfetch micro rsync ca-certificates gnupg locales needrestart)
FZF_VERSION=0.60.3
BREW_PKGS=(zsh git curl wget tmux htop btop ncdu duf tree jq eza bat fd ripgrep fzf zoxide
           git-delta tlrc fastfetch micro coreutils gnu-sed starship lazygit lazydocker)

BACKUPS="" CHSH_DONE=0

# ---------- helpers ----------
run() {
  if (( DRY )); then local c="$*"; c="${c%%$'\n'*}"; ui__line "$S_DRY" "$C_DIM" "${c:0:70}" "dry-run"; else "$@"; fi
}
as_root() { if (( EUID == 0 )); then "$@"; else sudo "$@"; fi; }
have_tool() { command -v "$1" >/dev/null 2>&1 || { [[ $1 == bat ]] && command -v batcat >/dev/null 2>&1; } || { [[ $1 == fd ]] && command -v fdfind >/dev/null 2>&1; }; }

prime_sudo() {
  (( EUID == 0 )) && return 0
  command -v sudo >/dev/null 2>&1 || return 1
  sudo -n true 2>/dev/null && return 0
  (( YES || DRY || ! UI_IN_TTY )) && return 1
  ui_info "sudo password needed for system changes"
  sudo -v
}

file_note() {
  local f="$1"
  if [[ -L $f ]]; then
    if [[ $(readlink "$f") == "$DOTFILES/"* ]]; then echo "linked to the repo"; else echo "symlink -> $(readlink "$f")"; fi
  elif [[ -f $f ]]; then
    if grep -qF 'xt-dotfiles' "$f" 2>/dev/null; then echo "already includes dotfiles"
    else echo "existing, $(wc -l <"$f" | tr -d ' ') lines"; fi
  else echo "absent"; fi
}
is_unwired() { [[ -s $1 && ! -L $1 ]] && ! grep -qF 'xt-dotfiles' "$1" 2>/dev/null; }

append_file()  { printf '\n# dotfiles\n%s\n' "$2" >> "$1"; }
prepend_file() { local t; t="$(mktemp)"; { printf '%s\n\n' "$2"; cat "$1"; } > "$t" && cat "$t" > "$1"; rm -f "$t"; }
append_line() {  # append_line <file> <line> [--prepend]
  local f="$1" line="$2"
  grep -qF -- "${line##*$'\n'}" "$f" 2>/dev/null && return 0
  if [[ ${3:-} == --prepend ]]; then run prepend_file "$f" "$line"; else run append_file "$f" "$line"; fi
}

compute_missing() {
  MISSING_PKGS=""
  local p installed
  case "$DISTRO_FAMILY" in
    debian) for p in "${DEB_PKGS[@]}"; do dpkg -s "$p" &>/dev/null || MISSING_PKGS="$MISSING_PKGS $p"; done ;;
    macos)
      if command -v brew >/dev/null; then
        installed="$(brew list --formula -1 2>/dev/null || true)"
        for p in "${BREW_PKGS[@]}"; do grep -qx "$p" <<<"$installed" || MISSING_PKGS="$MISSING_PKGS $p"; done
      else MISSING_PKGS=" ${BREW_PKGS[*]}"; fi ;;
  esac
  MISSING_PKGS="${MISSING_PKGS# }"
}

# wire <src> <dst> <append-line> [--prepend]
wire() {
  local src="$1" dst="$2" line="$3" pre="${4:-}" mode="$RCMODE" shown
  shown="$(ui_tilde "$dst")"
  if [[ -L $dst && $(readlink "$dst") == "$src" ]]; then ui_skip "$shown" "already linked"; return 0; fi
  # match on the last line only: multi-line includes start with generic headers like [include]
  if [[ -f $dst ]] && grep -qF -- "${line##*$'\n'}" "$dst"; then ui_skip "$shown" "already includes dotfiles"; return 0; fi
  if [[ -z $mode ]]; then
    if [[ -s $dst ]]; then
      ui_select "$shown already has content - how to handle it?" append \
        "append|Append|keep your file, add one include line (recommended on existing systems)" \
        "link|Link|back up your file, replace with the dotfiles version" \
        "skip|Skip|leave it alone"
      mode="$UI_CHOICE"
    else mode="link"; fi
  fi
  if [[ $mode == skip && ! -s $dst ]]; then mode="link"; fi
  case "$mode" in
    append) local note="include line added"
            [[ -f $dst ]] || run touch "$dst"
            if [[ -s $dst ]]; then run cp -p "$dst" "$dst.bak.$(date +%s)"; BACKUPS="$BACKUPS$shown.bak.*"$'\n'; note="include line added; original backed up"; fi
            append_line "$dst" "$line" "$pre"; ui_ok "$shown" "$note" ;;
    link)   if [[ -e $dst && ! -L $dst ]]; then run mv "$dst" "$dst.bak.$(date +%s)"; BACKUPS="$BACKUPS$shown.bak.*"$'\n'; fi
            run ln -sfn "$src" "$dst"; ui_ok "$shown" "linked to repo" ;;
    *)      ui_skip "$shown" "left alone" ;;
  esac
}

SRC_LINE='[[ -f "$HOME/.xt-dotfiles/shell/common.sh" ]] && source "$HOME/.xt-dotfiles/shell/common.sh"'

# ---------- task bodies (run in the background under ui_task) ----------
apt_env() { as_root env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a "$@"; }
apt_install() { apt_env apt-get install -y -qq -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"; }
apt_install_each() {  # one transaction first; if it fails, retry individually so one bad package doesn't block the rest
  apt_install "$@" && return 0
  local p rc=0
  for p in "$@"; do apt_install "$p" || { echo "FAILED: $p"; rc=1; }; done
  return $rc
}
download_fzf() {
  curl -fsSL "https://github.com/junegunn/fzf/releases/download/v$FZF_VERSION/fzf-$FZF_VERSION-linux_$1.tar.gz" | tar xz -C "$HOME/.local/bin" fzf
}
install_starship() { curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b "$HOME/.local/bin"; }
install_lazydocker() {  # the upstream script unpacks into the cwd, so give it a scratch dir
  local d rc; d="$(mktemp -d)" && cd "$d" || return 1
  curl -fsSL https://raw.githubusercontent.com/jesseduffield/lazydocker/master/scripts/install_update_linux.sh | DIR="$HOME/.local/bin" bash; rc=$?
  cd / && rm -rf "$d"; return $rc
}
add_shell() { printf '%s\n' "$1" | as_root tee -a /etc/shells >/dev/null; }
write_gitlocal() { printf '[user]\n\tname = %s\n\temail = %s\n' "$1" "$2" > "$HOME/.gitconfig.local"; }
brew_shellenv() { eval "$(/opt/homebrew/bin/brew shellenv 2>/dev/null || /usr/local/bin/brew shellenv)"; }

# ---------- 1. preflight ----------
if (( DRY )); then MODE_TXT="dry-run (nothing will change)"
elif (( YES )); then MODE_TXT="non-interactive (--yes)"
elif (( UI_IN_TTY )); then MODE_TXT="interactive"
else MODE_TXT="no tty - using defaults"; fi
ui_banner "xt-dotfiles installer" \
  "Host   $HOST  ($OS / ${DISTRO:-unknown})" \
  "User   $USER   shell: ${CUR_SHELL:-unknown}" \
  "Mode   $MODE_TXT"

printf '\n  %sTools%s\n' "$C_BOLD" "$C_RESET"
col=0
for t in zsh eza bat fd rg fzf zoxide starship tmux btop delta docker; do
  (( col % 4 == 0 )) && printf '  '
  if have_tool "$t"; then printf '%s%s%s %-10s' "$C_GREEN" "$S_OK" "$C_RESET" "$t"; else printf '%s%s %-10s%s' "$C_DIM" "$S_FAIL" "$t" "$C_RESET"; fi
  col=$((col+1)); (( col % 4 == 0 )) && printf '\n'
done
(( col % 4 == 0 )) || printf '\n'

printf '\n  %sConfig files%s\n' "$C_BOLD" "$C_RESET"
for rc in ~/.zshrc ~/.bashrc ~/.tmux.conf ~/.gitconfig ~/.ssh/config; do
  note="$(file_note "$rc")"
  case "$note" in
    absent) ui_skip "$(printf '%-16s' "$(ui_tilde "$rc")")" "$note" ;;
    existing*|symlink*) ui_info "$(printf '%-16s' "$(ui_tilde "$rc")")" "$note" ;;
    *) ui_ok "$(printf '%-16s' "$(ui_tilde "$rc")")" "$note" ;;
  esac
done
UI_COUNT_OK=0

# ---------- 2. choose ----------
CAN_PKGS=0; (( PKGS )) && [[ $DISTRO_FAMILY == debian || $DISTRO_FAMILY == macos ]] && CAN_PKGS=1
if (( PKGS && ! CAN_PKGS )); then
  ui_warn "Unsupported OS: $OS/${DISTRO:-unknown}" "need Debian/Ubuntu or macOS - skipping packages"
fi
MISSING_PKGS=""; (( CAN_PKGS )) && compute_missing
nmissing=0; for _p in $MISSING_PKGS; do nmissing=$((nmissing+1)); done

pkg_mgr="apt"; [[ $DISTRO_FAMILY == macos ]] && pkg_mgr="Homebrew"
items=()
if (( CAN_PKGS )); then
  items+=("#|Software")
  if (( nmissing )); then items+=("pkgs|System packages|$nmissing missing via $pkg_mgr: $(echo "$MISSING_PKGS" | cut -c1-60)|on")
  else items+=("pkgs|System packages|all present (only checks pinned fzf + shims)|on"); fi
  if [[ $DISTRO_FAMILY == debian ]]; then
    if ! have_tool starship; then items+=("starship|Starship prompt|installs to ~/.local/bin|on"); fi
    if ! have_tool lazydocker && command -v docker >/dev/null; then items+=("lazydocker|lazydocker|docker TUI, installs to ~/.local/bin|on"); fi
  fi
  if [[ $DISTRO_FAMILY == macos ]] && command -v brew >/dev/null && ! brew list --cask font-jetbrains-mono-nerd-font &>/dev/null; then
    items+=("font|JetBrains Mono Nerd Font|icons in the terminal (this machine only)|on")
  fi
fi
items+=("#|Shell" "zsh|zsh config|autosuggestions, syntax highlighting, starship, fzf, zoxide ($(file_note ~/.zshrc))|on")
if (( CHSH )) && [[ $(basename "${CUR_SHELL:-none}") != zsh ]]; then items+=("chsh|Make zsh the login shell||on"); fi
items+=("bash|bash config|fallback / root shells ($(file_note ~/.bashrc))|on")
items+=("#|Config" "tmux|tmux|prefix C-a, mouse, true color ($(file_note ~/.tmux.conf))|on")
items+=("git|git|delta pager, aliases, identity in ~/.gitconfig.local ($(file_note ~/.gitconfig))|on")
items+=("ssh|ssh client|multiplexing, keepalives ($(file_note ~/.ssh/config))|on")
if [[ $OS == Darwin ]] && { command -v ghostty >/dev/null || [[ -d /Applications/Ghostty.app ]] || [[ -d $HOME/.config/ghostty ]]; }; then
  items+=("ghostty|Ghostty|terminal config ($(file_note ~/.config/ghostty/config))|on")
fi
[[ -f $HOME/.config/starship.toml ]] || items+=("starshipcfg|starship.toml|copied once, then yours to edit|on")
[[ -f $HOME/.aliases.local ]] || items+=("aliaslocal|~/.aliases.local|per-host overrides, not in git|on")

ui_multi "What should be set up?" "${items[@]}"
SELECTED="$UI_SELECTED"

# strategy for existing files, asked once
if [[ -z $RCMODE ]]; then
  existing=0
  ui_has zsh  && is_unwired "$HOME/.zshrc"      && existing=$((existing+1))
  ui_has bash && is_unwired "$HOME/.bashrc"     && existing=$((existing+1))
  ui_has tmux && is_unwired "$HOME/.tmux.conf"  && existing=$((existing+1))
  ui_has git  && is_unwired "$HOME/.gitconfig"  && existing=$((existing+1))
  ui_has ssh  && is_unwired "$HOME/.ssh/config" && existing=$((existing+1))
  if (( existing )); then
    ui_select "$existing existing config file(s) found - how should they be handled?" append \
      "append|Append (recommended)|keep your files, add one include line; originals backed up" \
      "link|Link|back up your files, replace with symlinks into the repo" \
      "ask|Ask per file|decide for each file as we go" \
      "skip|Skip existing|only wire files that don't exist yet"
    case "$UI_CHOICE" in append|link|skip) RCMODE="$UI_CHOICE";; esac
  fi
fi

# ---------- plan ----------
printf '\n  %sPlan%s\n' "$C_BOLD" "$C_RESET"
plan() { printf '    %s %s\n' "$S_DOT" "$1"; }
ui_has pkgs     && plan "Install ${nmissing} missing package(s) via $pkg_mgr$( [[ $DISTRO_FAMILY == debian && $EUID -ne 0 ]] && echo ' (uses sudo)')"
ui_has starship && plan "Install starship to ~/.local/bin"
ui_has lazydocker && plan "Install lazydocker to ~/.local/bin"
ui_has font     && plan "Install JetBrains Mono Nerd Font (brew cask)"
cfgs=""; for _k in zsh bash tmux git ssh ghostty; do ui_has "$_k" && cfgs="$cfgs $_k"; done
if [[ -n $cfgs ]]; then
  case "${RCMODE:-ask}" in
    append) plan "Wire$cfgs: keep existing files, add an include line (backup first)" ;;
    link)   plan "Wire$cfgs: back up existing files, replace with symlinks" ;;
    skip)   plan "Wire$cfgs: only files that don't exist yet" ;;
    *)      plan "Wire$cfgs: asking per existing file" ;;
  esac
fi
ui_has chsh && plan "Set zsh as the login shell"
ui_has starshipcfg && plan "Copy starship.toml to ~/.config"
ui_has aliaslocal  && plan "Create ~/.aliases.local"
if [[ -z $SELECTED ]]; then ui_info "Nothing selected."; exit 0; fi
if (( ! DRY )); then ui_confirm "Apply these changes?" y || { ui_info "Nothing changed."; exit 0; }; fi

UI_STEP_TOTAL=0
for _g in "pkgs starship lazydocker font" "zsh" "zsh bash" "tmux" "git" "ssh" "ghostty" "starshipcfg aliaslocal"; do
  for _k in $_g; do if ui_has "$_k"; then UI_STEP_TOTAL=$((UI_STEP_TOTAL+1)); break; fi; done
done

# ---------- 3. execute ----------
if ui_has pkgs || ui_has starship || ui_has lazydocker || ui_has font; then
  ui_step "Packages and tools"
  case "$DISTRO_FAMILY" in
    debian)
      run mkdir -p "$HOME/.local/bin"
      if ui_has pkgs; then
        if ! prime_sudo; then
          ui_warn "No root access (no sudo, or it needs a password and there is no tty)" "skipping apt - re-run as root or via sudo: dotupfull"
        else
          ui_try "Refresh package index" apt_env apt-get update -qq || true
          # one apt-cache call: packages with a candidate are installable, the rest don't exist on this release
          # shellcheck disable=SC2086
          avail="$(apt-cache policy $MISSING_PKGS 2>/dev/null | awk '/^[^ ]/{p=$1; sub(/:$/,"",p)} /Candidate:/ && $2!="(none)"{printf "%s ", p}' || true)"
          unavail=""
          for p in $MISSING_PKGS; do case " $avail " in *" $p "*) ;; *) unavail="$unavail $p";; esac; done
          [[ -n $unavail ]] && ui_skip "Not available on $DISTRO:${unavail}" "skipped"
          if [[ -n $avail ]]; then
            navail=0; for _p in $avail; do navail=$((navail+1)); done
            # shellcheck disable=SC2086
            ui_try "Install $navail packages" apt_install_each $avail || true
          else ui_ok "All apt packages present"; fi
        fi
        [[ -x /usr/bin/batcat && ! -e $HOME/.local/bin/bat ]] && { run ln -sf /usr/bin/batcat "$HOME/.local/bin/bat"; ui_ok "bat shim" "~/.local/bin/bat -> batcat"; }
        [[ -x /usr/bin/fdfind && ! -e $HOME/.local/bin/fd  ]] && { run ln -sf /usr/bin/fdfind "$HOME/.local/bin/fd"; ui_ok "fd shim" "~/.local/bin/fd -> fdfind"; }
        # Ubuntu 24.04 packages fzf 0.44; the shell integration (fzf --zsh/--bash) needs >= 0.48.
        if ! PATH="$HOME/.local/bin:$PATH" fzf --bash >/dev/null 2>&1; then
          case "$(uname -m)" in x86_64) fzf_arch=amd64;; aarch64|arm64) fzf_arch=arm64;; *) fzf_arch="";; esac
          if [[ -n $fzf_arch ]]; then
            ui_try "fzf $FZF_VERSION (distro package missing or too old for shell integration)" download_fzf "$fzf_arch" || true
          else ui_warn "No prebuilt fzf for $(uname -m)" "key bindings fall back to distro files if present"; fi
        fi
      fi
      if ui_has starship;   then ui_try "Starship prompt" install_starship || true; fi
      if ui_has lazydocker; then ui_try "lazydocker" install_lazydocker || true; fi ;;
    macos)
      if ! command -v brew >/dev/null; then
        ui_info "Installing Homebrew - it will ask for your password"
        run /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        (( DRY )) || brew_shellenv
      fi
      if ui_has pkgs; then
        if [[ -n $MISSING_PKGS ]]; then
          # shellcheck disable=SC2086
          ui_try "Install $nmissing brew formulae" brew install $MISSING_PKGS || true
        else ui_ok "All brew packages present"; fi
      fi
      if ui_has font; then ui_try "JetBrains Mono Nerd Font" brew install --cask font-jetbrains-mono-nerd-font || true; fi ;;
  esac
fi

if ui_has zsh; then
  ui_step "zsh plugins (pinned)"
  if [[ -d $DOTFILES/.git ]]; then ui_try "Sync submodules" git -C "$DOTFILES" submodule update --init --recursive -q || true; fi
  # Fallback if repo was copied without .git
  if [[ ! -f $DOTFILES/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh ]]; then
    ui_try "zsh-autosuggestions v0.7.1" git clone -q --depth 1 -b v0.7.1 https://github.com/zsh-users/zsh-autosuggestions "$DOTFILES/plugins/zsh-autosuggestions" || true
    ui_try "zsh-syntax-highlighting 0.8.0" git clone -q --depth 1 -b 0.8.0 https://github.com/zsh-users/zsh-syntax-highlighting "$DOTFILES/plugins/zsh-syntax-highlighting" || true
  else ui_ok "Plugins present"; fi
fi

if ui_has zsh || ui_has bash; then
  ui_step "Shell"
  if ui_has zsh; then
    if command -v zsh >/dev/null || { (( DRY )) && ui_has pkgs; }; then
      wire "$DOTFILES/zshrc" "$HOME/.zshrc" "$SRC_LINE"
      ZSH_PATH="$(command -v zsh || echo /usr/bin/zsh)"
      if ui_has chsh; then
        if [[ $OS == Darwin ]]; then
          ui_info "Run once to switch shell:" "chsh -s $ZSH_PATH"
        else
          grep -qx "$ZSH_PATH" /etc/shells 2>/dev/null || ui_try "Register $ZSH_PATH in /etc/shells" add_shell "$ZSH_PATH" || true
          if ui_try "Set zsh as login shell for $USER" as_root chsh -s "$ZSH_PATH" "$USER"; then CHSH_DONE=1
          else ui_hint "run manually: chsh -s $ZSH_PATH"; fi
        fi
      fi
    else ui_warn "zsh is not installed" "bash only - install zsh (or re-run with packages enabled) and run install.sh again"; fi
  fi
  ui_has bash && wire "$DOTFILES/bashrc" "$HOME/.bashrc" "$SRC_LINE"
fi

if ui_has tmux; then
  ui_step "tmux"
  # prepended in append mode so your existing settings load later and win
  wire "$DOTFILES/tmux.conf" "$HOME/.tmux.conf" 'source-file ~/.xt-dotfiles/tmux.conf' --prepend
fi

if ui_has git; then
  ui_step "git"
  # prepended in append mode (later git config wins), so your existing settings override ours
  wire "$DOTFILES/gitconfig" "$HOME/.gitconfig" '[include]
	path = ~/.xt-dotfiles/gitconfig' --prepend
  if [[ ! -f $HOME/.gitconfig.local ]]; then
    gname="$(git config --global user.name 2>/dev/null || true)"; gemail="$(git config --global user.email 2>/dev/null || true)"
    if (( ! YES && ! DRY )); then
      ui_input "git user.name" "$gname";  gname="$UI_INPUT"
      ui_input "git user.email" "$gemail"; gemail="$UI_INPUT"
    fi
    if [[ -n $gname && -n $gemail ]]; then run write_gitlocal "$gname" "$gemail"; ui_ok "~/.gitconfig.local" "$gname <$gemail>"
    else ui_warn "git identity not set" "create ~/.gitconfig.local with [user] name/email"; fi
  fi
fi

if ui_has ssh; then
  ui_step "ssh client"
  run install -d -m 700 "$HOME/.ssh" "$HOME/.ssh/config.d"
  # appended (not prepended) in append mode: ssh uses the FIRST value found, so your own Host blocks win.
  # 'Match all' ends any preceding Host block so the Include applies globally.
  wire "$DOTFILES/ssh_config" "$HOME/.ssh/config" 'Match all
Include ~/.xt-dotfiles/ssh_config'
  [[ -e $HOME/.ssh/config ]] && run chmod 600 "$HOME/.ssh/config"
  if [[ $OS == Darwin && ! -f $HOME/.ssh/config.d/00-term.conf ]]; then
    run bash -c "printf 'Host *\n  SetEnv TERM=xterm-256color\n' > '$HOME/.ssh/config.d/00-term.conf'"
    ui_ok "~/.ssh/config.d/00-term.conf" "TERM for remote hosts"
  fi
fi

if ui_has ghostty; then
  ui_step "Ghostty"
  run mkdir -p "$HOME/.config/ghostty"
  # '?' makes the include optional (no error if the repo is removed)
  wire "$DOTFILES/ghostty/config" "$HOME/.config/ghostty/config" "config-file = ?$DOTFILES/ghostty/config"
fi

if ui_has starshipcfg || ui_has aliaslocal; then
  ui_step "Extras"
  run mkdir -p "$HOME/.config" "$HOME/.cache"
  if ui_has starshipcfg; then run cp "$DOTFILES/starship.toml" "$HOME/.config/starship.toml"; ui_ok "~/.config/starship.toml"; fi
  if ui_has aliaslocal;  then run touch "$HOME/.aliases.local"; ui_ok "~/.aliases.local" "your per-host overrides"; fi
fi
if command -v tldr >/dev/null; then ui_try "Update tldr cache" tldr --update || true; fi

# ---------- 4. done ----------
ui_done "Done"
if [[ -n $BACKUPS ]]; then
  printf '\n  %sBackups%s %s(restore with uninstall.sh)%s\n' "$C_BOLD" "$C_RESET" "$C_DIM" "$C_RESET"
  printf '%s' "$BACKUPS" | sort -u | while IFS= read -r b; do [[ -n $b ]] && printf '    %s %s\n' "$S_DOT" "$b"; done
fi
printf '\n  %sNext%s\n' "$C_BOLD" "$C_RESET"
ui_cmd 'exec $SHELL -l'
if (( CHSH_DONE )); then ui_hint "login shell changed - takes effect at next login"; fi
exit 0
