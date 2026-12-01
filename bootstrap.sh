#!/usr/bin/env bash
# One-liner entry point: installs git if needed, clones/updates the repo, then runs install.sh.
#   curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/bootstrap.sh | bash -s -- [install.sh args]
# Works as a normal user (uses sudo only to install git) or as root (LXC / fresh VM, no sudo needed).
# Env: DOTFILES_REPO=<git url>  DOTFILES_REF=<branch|tag>  DOTFILES=<target dir, default ~/.xt-dotfiles>
set -euo pipefail
REPO="${DOTFILES_REPO:-https://github.com/xeptor6569/xt-dotfiles}"
REF="${DOTFILES_REF:-main}"
DOTFILES="${DOTFILES:-$HOME/.xt-dotfiles}"

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then B=$'\033[1;36m' W=$'\033[1;33m' E=$'\033[1;31m' R=$'\033[0m'; else B="" W="" E="" R=""; fi
say()  { printf '%s>%s %s\n' "$B" "$R" "$*"; }
warn() { printf '%s!%s %s\n' "$W" "$R" "$*" >&2; }
die()  { printf '%sx%s %s\n' "$E" "$R" "$*" >&2; exit 1; }
as_root() {
  if (( EUID == 0 )); then "$@"
  elif command -v sudo >/dev/null; then sudo "$@"
  else die "need root to install git, but sudo is not installed. Re-run as root (e.g. 'su -' or 'pct enter <id>'), or install git first."; fi
}

say "xt-dotfiles bootstrap  (repo: $REPO @ $REF, target: $DOTFILES)"

if ! command -v git >/dev/null; then
  say "git not found - installing it"
  if command -v apt-get >/dev/null; then
    as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git ca-certificates
  elif command -v brew >/dev/null; then brew install git
  else die "git is required (no apt-get or brew found)"; fi
fi

if [[ -d $DOTFILES/.git ]]; then
  say "Updating existing checkout"
  git -C "$DOTFILES" pull --ff-only || warn "could not fast-forward (local changes?) - continuing with the current checkout"
else
  say "Cloning"
  git clone --recurse-submodules --branch "$REF" "$REPO" "$DOTFILES"
fi

say "Starting installer"
exec "$DOTFILES/install.sh" "$@"
