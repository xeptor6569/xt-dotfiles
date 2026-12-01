#!/usr/bin/env bash
# Guided first-boot setup for Debian 13 / Ubuntu 24.04+ : VMs, bare metal and LXC containers.
#
#   curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/firstboot/linux-firstboot.sh \
#     | sudo bash -s -- [options] [username] [ssh-pubkey]
#
# Needs root *privileges*, not a root login: run it as root, or as any user with sudo.
# Interactive when a terminal is attached (wizard + checklist + plan); fully scripted with --yes
# or when there is no tty. Idempotent: safe to re-run, and safe on a host whose user already exists.
set -euo pipefail

REPO="${DOTFILES_REPO:-https://github.com/xeptor6569/xt-dotfiles}"
REF="${DOTFILES_REF:-main}"
RAW="${REPO/github.com/raw.githubusercontent.com}/$REF"
ORIG_ARGS=("$@")

usage() {
  cat <<'EOF'
Usage: linux-firstboot.sh [options] [username] [ssh-pubkey]

Positional (kept for old one-liners):
  username            account to create or configure (default: $SUDO_USER, else asked)
  ssh-pubkey          one public key to authorize, e.g. "ssh-ed25519 AAAA... me@laptop"

Identity
  -u, --user NAME     same as the positional username
  -k, --key "KEY"     public key to authorize (repeatable)
      --key-file F    read public key(s) from a file, e.g. ~/.ssh/id_ed25519.pub
      --github USER   fetch public keys from https://github.com/USER.keys
      --hostname H    set the hostname (default: unchanged)
      --timezone TZ   e.g. America/New_York, or "keep" (default: keep current, else America/New_York if UTC)

Behaviour
      --rc MODE       link | append : how to treat the user's existing ~/.bashrc, ~/.tmux.conf, ...
                      (default: link for a new user, append for an existing user)
      --with LIST     force features on  (comma list, see below)
      --without LIST  force features off (also: --no-<feature>)
  -y, --yes           no wizard / checklist / confirmation (implied when there is no tty)
  -n, --dry-run       run the wizard and show the plan, change nothing
  -h, --help          this text

Features (default on; in an LXC/container ufw, fail2ban and docker default off):
  upgrade     apt full-upgrade                    unattended   automatic security updates
  harden      sshd: key-only login (needs a key)  tidy         journald cap 200M, quiet stock MOTD
  ufw         firewall, allow ssh only            docker       Docker CE + log rotation
  fail2ban    ssh brute-force protection          dotfiles     dotfiles for the user
  rootdots    same shell setup for root

Environment (still honoured): HOSTNAME_NEW, TZ / TIMEZONE, DOTFILES_REPO, DOTFILES_REF
EOF
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
FEATURES="upgrade harden ufw fail2ban unattended tidy docker dotfiles rootdots"
for _f in $FEATURES; do eval "F_$_f="; done
feat_set() {  # feat_set <name> <0|1>
  case " $FEATURES " in *" $1 "*) eval "F_$1=$2" ;; *) die "unknown feature '$1' (features: $FEATURES)" ;; esac
}

NEWUSER="" PUBKEYS="" KEYFILES="" GITHUB_USERS="" RC=""
HOSTNAME_NEW="${HOSTNAME_NEW:-}"
TZ_WANT="${TIMEZONE:-${TZ:-}}"
YES=0 DRY=0 POS_N=0 RC_GIVEN=0
need_arg() { [[ $# -ge 2 && -n $2 ]] || die "$1 needs a value"; }
while (( $# )); do
  case "$1" in
    -u|--user)     need_arg "$@"; NEWUSER="$2"; shift 2 ;;
    -k|--key)      need_arg "$@"; PUBKEYS="$PUBKEYS$2"$'\n'; shift 2 ;;
    --key-file)    need_arg "$@"; KEYFILES="$KEYFILES$2"$'\n'; shift 2 ;;
    --github)      need_arg "$@"; GITHUB_USERS="$GITHUB_USERS$2 "; shift 2 ;;
    --hostname)    need_arg "$@"; HOSTNAME_NEW="$2"; shift 2 ;;
    --timezone)    need_arg "$@"; TZ_WANT="$2"; shift 2 ;;
    --rc)          need_arg "$@"; RC="$2"; RC_GIVEN=1; shift 2 ;;
    --with)        need_arg "$@"; for _f in ${2//,/ }; do feat_set "$_f" 1; done; shift 2 ;;
    --without)     need_arg "$@"; for _f in ${2//,/ }; do feat_set "$_f" 0; done; shift 2 ;;
    --no-*)        feat_set "${1#--no-}" 0; shift ;;
    -y|--yes)      YES=1; shift ;;
    -n|--dry-run)  DRY=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    --)            shift; break ;;
    -*)            usage >&2; die "unknown option: $1" ;;
    *)             POS_N=$((POS_N+1))
                   case $POS_N in 1) NEWUSER="$1";; 2) PUBKEYS="$PUBKEYS$1"$'\n';; *) die "unexpected argument: $1";; esac
                   shift ;;
  esac
done
[[ -z $RC || $RC == link || $RC == append ]] || die "--rc must be 'link' or 'append'"

# ---------- root check (privileges, not a root login) ----------
if (( EUID != 0 )); then
  me="$(id -un)"
  if [[ -f ${BASH_SOURCE[0]:-} ]] && command -v sudo >/dev/null; then
    echo "Not root - re-running with sudo as $me..." >&2
    exec sudo -E bash "${BASH_SOURCE[0]}" "${ORIG_ARGS[@]}"
  fi
  {
    echo "error: this script changes system settings (packages, users, sshd) so it needs root privileges."
    echo "You are '$me'. You do NOT need to log in as root - run it through sudo instead:"
    echo
    printf '  curl -fsSL %s/firstboot/linux-firstboot.sh | sudo bash -s --' "$RAW"
    (( ${#ORIG_ARGS[@]} )) && printf ' %q' "${ORIG_ARGS[@]}"
    echo; echo
    command -v sudo >/dev/null || echo "(sudo is not installed here: log in as root once, e.g. 'su -' or 'pct enter <id>', and run it there.)"
  } >&2
  exit 1
fi

# ---------- load the shared UI ----------
SELF_DIR=""; [[ -f ${BASH_SOURCE[0]:-} ]] && SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -n $SELF_DIR && -r $SELF_DIR/../lib/ui.sh ]]; then
  # shellcheck source=../lib/ui.sh
  . "$SELF_DIR/../lib/ui.sh"
else
  _ui="$(mktemp)"
  command -v curl >/dev/null || die "curl is required to fetch the installer UI"
  curl -fsSL "$RAW/lib/ui.sh" -o "$_ui" || die "could not download $RAW/lib/ui.sh (is the branch '$REF' pushed?)"
  # shellcheck disable=SC1090
  . "$_ui"; rm -f "$_ui"
fi
# shellcheck disable=SC2034  # read by lib/ui.sh
UI_YES=$YES UI_DRY=$DRY UI_NAME=firstboot
# shellcheck disable=SC2034
UI_LOG="/var/log/xt-firstboot-$(date +%Y%m%d-%H%M%S).log"
# shellcheck disable=SC2034
(( DRY )) && UI_LOG=""
export DEBIAN_FRONTEND=noninteractive

# ---------- detect ----------
# shellcheck disable=SC1091
. /etc/os-release
case "$ID" in
  debian) DOCKER_DISTRO=debian; CODENAME="${VERSION_CODENAME:-}" ;;
  ubuntu) DOCKER_DISTRO=ubuntu; CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}" ;;
  *) die "unsupported distro '$ID' (need debian or ubuntu)" ;;
esac
HAVE_SYSTEMD=0; [[ -d /run/systemd/system ]] && HAVE_SYSTEMD=1
VIRT="$(systemd-detect-virt 2>/dev/null || true)"; [[ $VIRT == none ]] && VIRT=""
CONTAINER="$(systemd-detect-virt -c 2>/dev/null || true)"; [[ $CONTAINER == none ]] && CONTAINER=""
if [[ -z $CONTAINER && -r /proc/1/environ ]]; then
  CONTAINER="$(tr '\0' '\n' </proc/1/environ 2>/dev/null | sed -n 's/^container=//p' | head -n1 || true)"
fi
IS_CONTAINER=0; [[ -n $CONTAINER ]] && IS_CONTAINER=1
CUR_HOST="$(hostname 2>/dev/null || cat /etc/hostname)"
CUR_TZ="$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || true)"
HOST_IP="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"

valid_key() { [[ $1 =~ ^(ssh-(ed25519|rsa|dss)|ecdsa-sha2-nistp[0-9]+|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)\ [A-Za-z0-9+/=]+(\ .*)?$ ]]; }
add_keys() {  # add_keys <text with one key per line> <source>
  local k
  while IFS= read -r k; do
    [[ -z $k ]] && continue
    if valid_key "$k"; then
      case $'\n'"$PUBKEYS" in *$'\n'"$k"$'\n'*) ;; *) PUBKEYS="$PUBKEYS$k"$'\n' ;; esac
    else die "not a valid ssh public key ($2): ${k:0:40}..."; fi
  done <<<"$1"
  return 0
}
user_home() { getent passwd "$1" | cut -d: -f6; }

# keys given as args are validated early
_pk="$PUBKEYS"; PUBKEYS=""; add_keys "$_pk" "--key"
for _f in $KEYFILES; do [[ -r $_f ]] || die "cannot read key file: $_f"; add_keys "$(cat "$_f")" "$_f"; done
for _g in $GITHUB_USERS; do add_keys "$(curl -fsSL "https://github.com/$_g.keys")" "github.com/$_g.keys"; done

# ---------- banner ----------
if (( DRY )); then _mode="dry-run (nothing will change)"
elif (( YES )); then _mode="non-interactive (--yes)"
elif (( UI_IN_TTY )); then _mode="interactive"
else _mode="no tty - using defaults"; fi
_kind="${VIRT:-bare metal}"; (( IS_CONTAINER )) && _kind="container ($CONTAINER)"
ui_banner "xt-dotfiles first boot" \
  "Host   $CUR_HOST  ${HOST_IP:+($HOST_IP)}" \
  "OS     ${PRETTY_NAME:-$ID}   $_kind" \
  "Run    as $(id -un)${SUDO_USER:+ via sudo from $SUDO_USER}   $_mode"

# ---------- username ----------
if [[ -z $NEWUSER ]]; then
  if [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]]; then
    ui_input "Username to create or configure" "$SUDO_USER"; NEWUSER="$UI_INPUT"
  else
    ui_input "Username to create or configure" ""; NEWUSER="$UI_INPUT"
  fi
fi
[[ -n $NEWUSER ]] || { usage >&2; die "a username is required (positional, --user, or run through sudo from the account to configure)"; }
[[ $NEWUSER =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || die "invalid username '$NEWUSER' (lowercase letters, digits, - and _)"
[[ $NEWUSER != root ]] || die "pick a regular user, not root"

USER_EXISTS=0 USER_HOME="/home/$NEWUSER" PW_STATE="" AUTH_COUNT=0
if id "$NEWUSER" >/dev/null 2>&1; then
  USER_EXISTS=1; USER_HOME="$(user_home "$NEWUSER")"
  PW_STATE="$(passwd -S "$NEWUSER" 2>/dev/null | awk '{print $2}' || true)"
  if [[ -f $USER_HOME/.ssh/authorized_keys ]]; then
    AUTH_COUNT="$(grep -cE '^(ssh-|ecdsa-|sk-)' "$USER_HOME/.ssh/authorized_keys" 2>/dev/null || true)"; AUTH_COUNT="${AUTH_COUNT:-0}"
  fi
fi
printf '\n'
if (( USER_EXISTS )); then
  case "$PW_STATE" in P) _pw="password set";; L|LK) _pw="password locked";; NP) _pw="no password";; *) _pw="password state unknown";; esac
  ui_info "User $NEWUSER already exists" "uid $(id -u "$NEWUSER"), $_pw, $AUTH_COUNT authorized key(s), home $USER_HOME"
else ui_info "User $NEWUSER will be created" "home $USER_HOME"; fi

# ---------- ssh key ----------
SET_PW=0
if [[ -z $PUBKEYS ]] && (( AUTH_COUNT == 0 )) && ui__can_ask; then
  ui_select "SSH public key for $NEWUSER (needed for key-only login)" paste \
    "paste|Paste a public key|e.g. ssh-ed25519 AAAA... you@laptop" \
    "github|Fetch from GitHub|uses https://github.com/<user>.keys" \
    "password|Set a password instead|you will be asked for it at the end; ssh stays password-based" \
    "skip|Skip|no key, no password: console access only"
  case "$UI_CHOICE" in
    paste)  ui_input "Paste public key" ""; [[ -z $UI_INPUT ]] || add_keys "$UI_INPUT" "pasted" ;;
    github) ui_input "GitHub username" ""; [[ -z $UI_INPUT ]] || add_keys "$(curl -fsSL "https://github.com/$UI_INPUT.keys")" "github.com/$UI_INPUT.keys" ;;
    password) SET_PW=1 ;;
  esac
fi
NKEYS=0; while IFS= read -r _k; do [[ -n $_k ]] && NKEYS=$((NKEYS+1)); done <<<"$PUBKEYS"
HAVE_KEYS=0; (( NKEYS + AUTH_COUNT > 0 )) && HAVE_KEYS=1

# ---------- hostname / timezone ----------
if [[ -z $HOSTNAME_NEW ]] && ui__can_ask; then ui_input "Hostname" "$CUR_HOST"; HOSTNAME_NEW="$UI_INPUT"; fi
[[ $HOSTNAME_NEW == "$CUR_HOST" ]] && HOSTNAME_NEW=""
[[ -z $HOSTNAME_NEW || $HOSTNAME_NEW =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || die "invalid hostname '$HOSTNAME_NEW'"

if [[ -z $TZ_WANT ]]; then
  case "$CUR_TZ" in ""|UTC|Etc/UTC) TZ_WANT="America/New_York" ;; *) TZ_WANT="keep" ;; esac
  ui__can_ask && { ui_input "Timezone (Region/City, or keep)" "$TZ_WANT"; TZ_WANT="$UI_INPUT"; }
fi
[[ $TZ_WANT == "$CUR_TZ" ]] && TZ_WANT="keep"

# ---------- features ----------
dflt() {  # dflt <feature> <default 0|1> -> effective 0|1 (explicit flags win)
  local v; eval "v=\$F_$1"; echo "${v:-$2}"
}
onoff() { if [[ $1 == 1 ]]; then echo on; else echo off; fi; }
c=1; (( IS_CONTAINER )) && c=0
k=$HAVE_KEYS
_cnote=""; (( IS_CONTAINER )) && _cnote=" - off by default in containers"
_dnote="Docker CE + log rotation"; (( IS_CONTAINER )) && _dnote="Docker CE; needs nesting=1,keyctl=1 on the LXC"
_knote="no key available - needs a key"; (( HAVE_KEYS )) && _knote="PasswordAuthentication no; root by key only"
ui_multi "What should be set up?" \
  "#|Security" \
  "harden|SSH key-only login|$_knote|$(onoff "$(dflt harden "$k")")" \
  "ufw|Firewall (ufw)|allow ssh only$_cnote|$(onoff "$(dflt ufw "$c")")" \
  "fail2ban|fail2ban|ssh brute-force protection$_cnote|$(onoff "$(dflt fail2ban "$c")")" \
  "unattended|Automatic security updates|unattended-upgrades|$(onoff "$(dflt unattended 1)")" \
  "#|System" \
  "upgrade|Full system upgrade|apt full-upgrade (can take a few minutes)|$(onoff "$(dflt upgrade 1)")" \
  "tidy|Tidy|journald capped at 200M, quiet stock MOTD|$(onoff "$(dflt tidy 1)")" \
  "docker|Docker|$_dnote|$(onoff "$(dflt docker "$c")")" \
  "#|Dotfiles" \
  "dotfiles|Dotfiles for $NEWUSER|zsh, starship, tmux, git, ssh; installs CLI packages|$(onoff "$(dflt dotfiles 1)")" \
  "rootdots|Same shell for root|shares the repo, keeps root's login shell|$(onoff "$(dflt rootdots 1)")"
has() { ui_has "$1"; }
if has harden && (( ! HAVE_KEYS )); then
  UI_SELECTED="${UI_SELECTED/harden /}"; ui_warn "SSH hardening skipped" "no key provided and none in authorized_keys"
fi

[[ -n $RC ]] || { if (( USER_EXISTS )); then RC="append"; else RC="link"; fi; }
if (( USER_EXISTS && ! RC_GIVEN )) && has dotfiles && ui__can_ask; then
  ui_select "$NEWUSER already exists - how to handle their shell config files?" "$RC" \
    "append|Append (recommended)|keep ~/.bashrc, ~/.tmux.conf etc., add one include line; backups made" \
    "link|Link|back up their files, replace with the repo versions"
  RC="$UI_CHOICE"
fi

# ---------- plan ----------
plan() { printf '    %s %s\n' "$S_DOT" "$1"; }
printf '\n  %sPlan%s\n' "$C_BOLD" "$C_RESET"
plan "Update apt, install base packages (sudo git curl vim locales openssh-server ...)"
has upgrade && plan "Full system upgrade"
plan "Locale en_US.UTF-8; timezone: ${TZ_WANT/keep/unchanged ($CUR_TZ)}; hostname: ${HOSTNAME_NEW:-unchanged}"
if (( USER_EXISTS )); then plan "User $NEWUSER: keep account, add to sudo, passwordless sudo (/etc/sudoers.d/90-$NEWUSER)"
else plan "Create user $NEWUSER (no password), add to sudo, passwordless sudo"; fi
(( NKEYS )) && plan "Authorize $NKEYS ssh key(s) for $NEWUSER"
has harden && plan "sshd: password login off, root only by key (validated with sshd -t before reload)"
has ufw && plan "ufw: deny incoming, allow ssh"
has fail2ban && plan "Enable fail2ban"
has unattended && plan "Enable unattended security upgrades"
has tidy && plan "Cap journald at 200M, quiet stock MOTD"
has docker && plan "Docker CE from the official repo, $NEWUSER in the docker group, /opt/stacks"
has dotfiles && plan "Dotfiles for $NEWUSER ($RC mode), zsh as login shell"
has rootdots && plan "Dotfiles for root (shared repo, root login shell unchanged)"
(( SET_PW )) && plan "Ask for a password for $NEWUSER at the end"
if (( IS_CONTAINER )); then
  printf '\n  %sContainer notes%s\n' "$C_BOLD" "$C_RESET"
  [[ -n $HOSTNAME_NEW ]] && ui_hint "Proxmox rewrites the hostname from the CT config at start; set it there (or: touch /etc/.pve-ignore.hostname)."
  ui_hint "Firewalling is normally done on the host / PVE firewall, and the kernel is shared (no reboot needed here)."
fi
(( HAVE_KEYS && DRY == 0 )) && has harden && ui_hint "Keep this session open and test a second ssh login before closing it."
if (( ! DRY )); then ui_confirm "Apply these changes?" y || { ui_info "Nothing changed."; exit 0; }; fi

# ---------- task bodies (use && / return: errexit is suppressed when tasks run under ui_try) ----------
apt_q() { env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -y -qq -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"; }
t_update()  { apt_q update; }
t_upgrade() { apt_q full-upgrade; }
t_base()    { apt_q install "$@"; }
t_locale() {
  { grep -q '^en_US.UTF-8 UTF-8' /etc/locale.gen || sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen; } &&
  { grep -q '^en_US.UTF-8 UTF-8' /etc/locale.gen || echo 'en_US.UTF-8 UTF-8' >> /etc/locale.gen; } &&
  locale-gen && update-locale LANG=en_US.UTF-8
}
t_timezone() {
  [[ -f /usr/share/zoneinfo/$TZ_WANT ]] || { echo "unknown timezone: $TZ_WANT"; return 1; }
  if (( HAVE_SYSTEMD )) && timeout 20 timedatectl set-timezone "$TZ_WANT"; then return 0; fi
  ln -sf "/usr/share/zoneinfo/$TZ_WANT" /etc/localtime && echo "$TZ_WANT" > /etc/timezone
}
t_hostname() {
  if ! { (( HAVE_SYSTEMD )) && timeout 20 hostnamectl set-hostname "$HOSTNAME_NEW"; }; then
    echo "$HOSTNAME_NEW" > /etc/hostname && hostname "$HOSTNAME_NEW" || return 1
  fi
  if grep -q '^127\.0\.1\.1' /etc/hosts; then sed -i "s/^127\.0\.1\.1.*/127.0.1.1\t$HOSTNAME_NEW/" /etc/hosts
  else printf '127.0.1.1\t%s\n' "$HOSTNAME_NEW" >> /etc/hosts; fi
}
t_user() {
  if ! id "$NEWUSER" >/dev/null 2>&1; then
    if command -v adduser >/dev/null; then adduser --disabled-password --gecos "" "$NEWUSER" || return 1
    else useradd -m -s /bin/bash "$NEWUSER" || return 1; fi
  fi
  usermod -aG sudo "$NEWUSER" || return 1
  local tmp rc; tmp="$(mktemp)"
  echo "$NEWUSER ALL=(ALL) NOPASSWD:ALL" > "$tmp" && visudo -cf "$tmp" && install -m 440 "$tmp" "/etc/sudoers.d/90-$NEWUSER"; rc=$?
  rm -f "$tmp"; return $rc
}
t_authkeys() {
  local home ak k; home="$(user_home "$NEWUSER")"; ak="$home/.ssh/authorized_keys"
  install -d -m 700 -o "$NEWUSER" -g "$NEWUSER" "$home/.ssh" && touch "$ak" || return 1
  while IFS= read -r k; do
    if [[ -n $k ]] && ! grep -qxF "$k" "$ak"; then echo "$k" >> "$ak"; fi
  done <<<"$PUBKEYS"
  chmod 600 "$ak" && chown "$NEWUSER:$NEWUSER" "$ak"
}
t_harden() {
  local conf=/etc/ssh/sshd_config.d/10-hardening.conf
  grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' /etc/ssh/sshd_config || { echo "sshd_config has no Include for sshd_config.d; refusing to guess"; return 1; }
  mkdir -p /etc/ssh/sshd_config.d /run/sshd || return 1
  printf 'PasswordAuthentication no\nPermitRootLogin prohibit-password\nKbdInteractiveAuthentication no\nAcceptEnv LANG LC_* TERM\n' > "$conf" || return 1
  if ! sshd -t; then rm -f "$conf"; echo "sshd -t rejected the config; hardening reverted"; return 1; fi
  if (( HAVE_SYSTEMD )); then systemctl reload ssh || systemctl restart ssh || return 1; fi
  return 0
}
t_ufw() {
  local port; mkdir -p /run/sshd; port="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')"
  ufw allow "${port:-22}/tcp" && ufw --force enable
}
t_fail2ban() { if (( HAVE_SYSTEMD )); then systemctl enable --now fail2ban; else echo "no systemd: skipped enabling"; fi; }
t_unattended() { dpkg-reconfigure -f noninteractive unattended-upgrades; }
t_tidy() {
  mkdir -p /etc/systemd/journald.conf.d && printf '[Journal]\nSystemMaxUse=200M\n' > /etc/systemd/journald.conf.d/size.conf || return 1
  if (( HAVE_SYSTEMD )); then systemctl restart systemd-journald && { journalctl --vacuum-size=200M >/dev/null 2>&1 || true; }; fi
  chmod -x /etc/update-motd.d/* 2>/dev/null || true
  return 0
}
t_docker_repo() {
  install -m 0755 -d /etc/apt/keyrings &&
  curl -fsSL "https://download.docker.com/linux/$DOCKER_DISTRO/gpg" -o /etc/apt/keyrings/docker.asc && chmod a+r /etc/apt/keyrings/docker.asc &&
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/$DOCKER_DISTRO $CODENAME stable" > /etc/apt/sources.list.d/docker.list &&
  apt_q update && apt_q install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
}
t_docker_conf() {
  usermod -aG docker "$NEWUSER" && mkdir -p /opt/stacks && chown "$NEWUSER:$NEWUSER" /opt/stacks || return 1
  if [[ ! -f /etc/docker/daemon.json ]]; then
    mkdir -p /etc/docker && printf '{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }\n' > /etc/docker/daemon.json || return 1
    if (( HAVE_SYSTEMD )); then systemctl restart docker || return 1; fi
  fi
  return 0
}
t_clone() {
  local home; home="$(user_home "$NEWUSER")"; cd "$home" || return 1
  if [[ -d $home/.xt-dotfiles/.git ]]; then sudo -u "$NEWUSER" -H git -C "$home/.xt-dotfiles" pull --ff-only || echo "could not update existing checkout; using it as is"
  else sudo -u "$NEWUSER" -H git clone --recurse-submodules --branch "$REF" "$REPO" "$home/.xt-dotfiles"; fi
}
t_install_user() { cd "$(user_home "$NEWUSER")" && sudo -u "$NEWUSER" -H env NO_COLOR=1 bash "$(user_home "$NEWUSER")/.xt-dotfiles/install.sh" --yes --no-chsh "--$RC"; }
t_chsh() { local z; z="$(command -v zsh)" && grep -qx "$z" /etc/shells && chsh -s "$z" "$NEWUSER"; }
t_install_root() {
  local home; home="$(user_home "$NEWUSER")"
  # an existing real directory (earlier bootstrap as root) is kept as root's own checkout
  if [[ ! -d /root/.xt-dotfiles || -L /root/.xt-dotfiles ]]; then ln -sfn "$home/.xt-dotfiles" /root/.xt-dotfiles || return 1; fi
  { git config --global --get-all safe.directory | grep -qxF "$home/.xt-dotfiles"; } || git config --global --add safe.directory "$home/.xt-dotfiles" || return 1
  env HOME=/root DOTFILES=/root/.xt-dotfiles NO_COLOR=1 /root/.xt-dotfiles/install.sh --yes --no-packages --no-chsh "--$RC"
}

# ---------- execute ----------
UI_STEP_TOTAL=3
{ (( NKEYS )) || has harden; } && UI_STEP_TOTAL=$((UI_STEP_TOTAL+1))
{ has ufw || has fail2ban || has unattended || has tidy; } && UI_STEP_TOTAL=$((UI_STEP_TOTAL+1))
has docker && UI_STEP_TOTAL=$((UI_STEP_TOTAL+1))
{ has dotfiles || has rootdots; } && UI_STEP_TOTAL=$((UI_STEP_TOTAL+1))

BASE_PKGS="sudo git curl wget vim locales tzdata ca-certificates gnupg lsb-release openssh-server"
has unattended && BASE_PKGS="$BASE_PKGS unattended-upgrades apt-listchanges needrestart"
has ufw && BASE_PKGS="$BASE_PKGS ufw"
has fail2ban && BASE_PKGS="$BASE_PKGS fail2ban python3-systemd"

ui_step "System packages"
ui_task "Refresh package index" t_update
has upgrade && ui_task "Full system upgrade" t_upgrade
# shellcheck disable=SC2086
ui_task "Base packages" t_base $BASE_PKGS

ui_step "Identity"
ui_try "Locale en_US.UTF-8" t_locale || true
if [[ $TZ_WANT != keep ]]; then ui_try "Timezone $TZ_WANT" t_timezone || true; else ui_skip "Timezone" "unchanged ($CUR_TZ)"; fi
if [[ -n $HOSTNAME_NEW ]]; then ui_try "Hostname $HOSTNAME_NEW" t_hostname || true; else ui_skip "Hostname" "unchanged ($CUR_HOST)"; fi

ui_step "User and sudo"
ui_task "User $NEWUSER + passwordless sudo" t_user

if (( NKEYS )) || has harden; then
  ui_step "SSH access"
  (( NKEYS )) && ui_task "Authorize $NKEYS key(s) for $NEWUSER" t_authkeys
  if has harden; then ui_try "sshd hardening (key-only)" t_harden || true; else ui_skip "sshd hardening" "password login unchanged"; fi
fi

if has ufw || has fail2ban || has unattended || has tidy; then
  ui_step "Security and housekeeping"
  has ufw        && { ui_try "Firewall (ufw): allow ssh, deny rest" t_ufw || ui_hint "containers often lack the iptables/nftables support ufw needs; use the host firewall"; }
  has fail2ban   && { ui_try "fail2ban" t_fail2ban || true; }
  has unattended && { ui_try "Automatic security updates" t_unattended || true; }
  has tidy       && { ui_try "journald cap + quiet MOTD" t_tidy || true; }
fi

if has docker; then
  ui_step "Docker"
  if command -v docker >/dev/null; then ui_skip "Docker already installed" "$(docker --version 2>/dev/null | cut -d, -f1)"
  else ui_task "Docker CE (official repo)" t_docker_repo; fi
  ui_try "Docker group, /opt/stacks, log rotation" t_docker_conf || true
  if ! ui_try "Docker daemon responds" docker info; then
    (( IS_CONTAINER )) && ui_hint "In Proxmox LXC enable Options > Features > nesting and keyctl, then restart the container."
  fi
fi

if has dotfiles || has rootdots; then
  ui_step "Dotfiles"
  if has dotfiles; then
    ui_task "Clone / update repo for $NEWUSER" t_clone
    ui_try "Install dotfiles for $NEWUSER ($RC)" t_install_user || true
    ui_try "zsh as login shell for $NEWUSER" t_chsh || true
  fi
  if has rootdots; then
    if [[ -d $(user_home "$NEWUSER")/.xt-dotfiles ]] || (( DRY )); then ui_try "Dotfiles for root" t_install_root || true
    else ui_skip "Dotfiles for root" "needs the user's repo (select Dotfiles for $NEWUSER)"; fi
  fi
fi

if (( SET_PW )) && (( ! DRY )); then
  printf '\n'; ui_info "Set a password for $NEWUSER"
  passwd "$NEWUSER" || ui_warn "password not set" "run: passwd $NEWUSER"
fi

# ---------- done ----------
ui_done "First boot complete"
printf '\n  %sNext%s\n' "$C_BOLD" "$C_RESET"
_target="${HOST_IP:-$CUR_HOST}"
if (( NKEYS + AUTH_COUNT > 0 )); then
  printf '    1. In a NEW terminal, confirm you can log in:\n'; ui_cmd "ssh $NEWUSER@$_target"
else
  printf '    1. Log in on the console as %s (no ssh key was set up).\n' "$NEWUSER"
fi
printf '    2. Then you can close this session. Shell setup: exec zsh -l\n'
if (( ! IS_CONTAINER )) && [[ -f /var/run/reboot-required ]]; then printf '    3. A reboot is recommended (kernel/libc updates pending): sudo reboot\n'; fi
if has docker; then printf '    %sdocker group membership applies at next login%s\n' "$C_DIM" "$C_RESET"; fi
exit 0
