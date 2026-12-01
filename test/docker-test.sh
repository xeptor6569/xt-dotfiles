#!/usr/bin/env bash
# Run the installer (or the firstboot script) in a throwaway container, then drop into zsh.
#   test/docker-test.sh                       # fresh Debian 13 box, install.sh --link
#   test/docker-test.sh existing              # simulate a box with an existing .zshrc, --append
#   test/docker-test.sh firstboot             # linux-firstboot.sh end to end (user, sudo, ssh hardening, dotfiles)
#   test/docker-test.sh interactive           # same as fresh but with the real checklist UI (needs a tty)
#   IMAGE=ubuntu:24.04 test/docker-test.sh    # any of the above on Ubuntu
set -euo pipefail
DOTFILES="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-fresh}"
IMAGE="${IMAGE:-debian:13}"
# Repo is mounted read-only at /src and copied to a writable location, so git submodule updates and chmod
# work without touching the host checkout. CRLF is stripped for checkouts made on Windows.
PRE='apt-get update -qq && apt-get install -y -qq sudo git curl ca-certificates rsync >/dev/null
rsync -a --exclude .git /src/ /root/.xt-dotfiles/
find /root/.xt-dotfiles -type f -exec sed -i "s/\r$//" {} + && chmod +x /root/.xt-dotfiles/*.sh /root/.xt-dotfiles/firstboot/*.sh'
# firstboot clones its repo, so give it a local one containing the working tree
LOCALREPO='git config --system --add safe.directory "*" && cp -r /root/.xt-dotfiles /tmp/dotrepo &&
git -C /tmp/dotrepo init -q -b main && git -C /tmp/dotrepo add -A && git -C /tmp/dotrepo -c user.name=t -c user.email=t@t commit -qm t'
case "$MODE" in
  fresh)       CMD="$PRE && /root/.xt-dotfiles/install.sh --yes --link --no-chsh && exec zsh -l" ;;
  existing)    CMD="$PRE && echo 'alias ll=\"echo OLD\"' > /root/.zshrc && /root/.xt-dotfiles/install.sh --yes --append --no-chsh && exec zsh -l" ;;
  interactive) CMD="$PRE && /root/.xt-dotfiles/install.sh --no-chsh && exec zsh -l" ;;
  firstboot)   CMD="$PRE && $LOCALREPO && DOTFILES_REPO=/tmp/dotrepo /root/.xt-dotfiles/firstboot/linux-firstboot.sh --yes --without docker,ufw,fail2ban,upgrade --key 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqaVq6t0L7gFnqBvM5Zp1Yb4pI6Fm1a5y9bYmQk3Z test@test' tester && exec su - tester" ;;
  *) echo "usage: $0 [fresh|existing|interactive|firstboot]"; exit 1 ;;
esac
docker run --rm -it -v "$DOTFILES:/src:ro" -e DOTFILES=/root/.xt-dotfiles -e USER=root "$IMAGE" bash -c "$CMD"