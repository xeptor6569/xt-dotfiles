# dotfiles

Standardized terminal setup for Debian 13, Ubuntu 24.04+ and macOS. One repo, one installer,
identical shell everywhere (zsh preferred, bash as fallback), idempotent and safe to
run on machines that already have a config. Works on VMs, bare metal and LXC containers.

Every script is guided: a checklist of what to set up, a plan you confirm, live progress per step,
and a summary at the end. With `--yes` (or no terminal attached) the same scripts run unattended.

## Pick your path

| I have... | Run | Section |
|---|---|---|
| A **brand-new Debian/Ubuntu VM or server** (users, ssh, firewall, docker, dotfiles) | `firstboot/linux-firstboot.sh` | [New Linux host](#new-linux-host-vm-or-bare-metal) |
| A **new Proxmox LXC** | `firstboot/linux-firstboot.sh` (container-aware defaults) | [LXC](#proxmox-lxc) |
| A **VM cloned from a template** where my user already exists | same script, pass the existing username | [Cloned template](#cloned-template-user-already-exists) |
| A machine that is **already set up** and I only want the shell/tmux/git config | `bootstrap.sh` | [Existing machine](#existing-machine-dotfiles-only) |
| A **new Mac** | `firstboot/mac-firstboot.sh` | [macOS](#macos) |

> Review scripts before piping to bash, or `git clone` and run them from the checkout. Replace the repo with
> your fork via `DOTFILES_REPO=` (and a branch/tag via `DOTFILES_REF=`). The repo is cloned to `~/.xt-dotfiles`
> (override with `DOTFILES=`).

## Install guides

### New Linux host (VM or bare metal)

You need **root privileges, not a root login**. Use whichever you have:

```sh
# logged in as root (fresh image, console, or ssh root@host)
curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/firstboot/linux-firstboot.sh \
  | bash -s -- --user alice --github alice --hostname web01

# logged in as a normal user that has sudo (cloud images, templates)
curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/firstboot/linux-firstboot.sh \
  | sudo bash -s -- --user alice --key "ssh-ed25519 AAAA... alice@laptop"
```

With a terminal attached you get a wizard (anything you did not pass as an argument is asked), a checklist,
and a plan:

```text
  ╭─ xt-dotfiles first boot ─────────────────────────────────────────╮
  │ Host   web01  (192.168.1.50)                                     │
  │ OS     Debian GNU/Linux 13 (trixie)   kvm                        │
  │ Run    as root   interactive                                     │
  ╰──────────────────────────────────────────────────────────────────╯

  ? What should be set up?
    Security
  ❯ ◉ SSH key-only login          PasswordAuthentication no; root by key only
    ◉ Firewall (ufw)              allow ssh only
    ◉ fail2ban                    ssh brute-force protection
    ...
    up/down move  space toggle  a all  n none  enter confirm

  ▰▰▰▰▱▱▱▱▱▱  3/6  User and sudo
  ✔ User alice + passwordless sudo
  ⠹ Base packages  Unpacking vim (2:9.1.1230-2) ...  14s
```

Always **keep your current session open and test `ssh alice@host` from a second terminal** before closing it:
the script turns off password login once a key is installed.

Re-running is safe; each step checks before it acts. Everything is logged to `/var/log/xt-firstboot-*.log`.

### Proxmox LXC

Same script. It detects the container (`systemd-detect-virt -c`) and changes the defaults:

```sh
# on the PVE host: pct enter <id>   (you are root in the container)
apt-get update && apt-get install -y curl      # minimal templates may not ship curl
curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/firstboot/linux-firstboot.sh \
  | bash -s -- --user alice --github alice
```

| Piece | In an LXC |
|---|---|
| user, sudo, ssh key, sshd hardening, locale, unattended-upgrades, journald cap, dotfiles | works as on a VM |
| timezone | works; falls back to `/etc/localtime` if `timedatectl` has no D-Bus |
| hostname | the script sets it, but **Proxmox rewrites it from the CT config on start** - set it in the PVE UI (or `touch /etc/.pve-ignore.hostname`) |
| ufw, fail2ban | **off by default**: they need iptables/nftables that unprivileged containers usually lack. Firewall on the PVE host/datacenter instead. Force on with `--with ufw,fail2ban`; a failure is a warning, not an abort |
| Docker | **off by default**: needs *Options > Features > nesting* and *keyctl* on the CT (then `--with docker`). overlay2 on ZFS-backed CTs can need extra work |
| reboot / kernel | the kernel belongs to the host; no reboot hint |

`bootstrap.sh` and `install.sh` also work inside an LXC: they run fine as root and no longer require `sudo`.

> The firstboot flow is exercised in Debian 13 and Ubuntu 24.04 Docker containers (no systemd). The LXC-specific
> defaults above are driven by container detection and have not been run against a live Proxmox CT yet - treat the
> first run there with `--dry-run` as a sanity check.

### Cloned template (user already exists)

Cloning a VM template that already has your user is fine and the common case. **Pass that username**:

```sh
# as that user, with sudo
curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/firstboot/linux-firstboot.sh | sudo bash -s -- alice
# ...or just `| sudo bash` and accept the pre-filled username (taken from $SUDO_USER)
```

What it does to an **existing** account:

| Item | Behaviour |
|---|---|
| Account, password, home | never recreated or changed |
| sudo | added to the `sudo` group; passwordless sudo file `/etc/sudoers.d/90-alice` written (validated with `visudo -cf`). Remove with `sudo rm /etc/sudoers.d/90-alice` |
| ssh keys | existing `authorized_keys` kept; new keys appended (duplicates skipped). Key-only login is offered only if a key exists |
| shell files | **append mode** by default (your `.bashrc` stays, one include line added, backup made). `--rc link` replaces them with the repo versions instead |
| login shell | changed to zsh |

### Existing machine (dotfiles only)

```sh
# keeps your rc files, adds one include line (recommended on laptops / customized hosts)
curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/bootstrap.sh | bash -s -- --append

# server: make the host exactly the repo (originals backed up)
curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/bootstrap.sh | bash -s -- --yes --link
```

Works as a normal user (needs `sudo` only to install packages) or as root (no sudo needed). Prefer to look first?
`git clone` the repo to `~/.xt-dotfiles` and run `./install.sh --dry-run`.

### macOS

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/xeptor6569/xt-dotfiles/main/firstboot/mac-firstboot.sh)
```

Checklist of Homebrew casks (Ghostty, Docker, Rectangle, Raycast, VS Code, Nerd Font), macOS defaults and the
dotfiles. Run it as your normal user. Then open a new terminal or `exec $SHELL -l`.

## `linux-firstboot.sh` reference

```text
linux-firstboot.sh [options] [username] [ssh-pubkey]
```

**Positional arguments** (kept so old one-liners keep working)

| Arg | Meaning |
|---|---|
| `username` | Account to create **or** configure. Default: `$SUDO_USER`, otherwise it is asked. Must be a regular user (not `root`) |
| `ssh-pubkey` | One public key string to authorize. Quote it: `"ssh-ed25519 AAAA... me@laptop"` |

**Options**

| Option | Meaning |
|---|---|
| `-u, --user NAME` | Same as the positional username |
| `-k, --key "KEY"` | Authorize a public key (repeatable). Validated before anything is changed |
| `--key-file FILE` | Read key(s) from a file, e.g. `~/.ssh/id_ed25519.pub` |
| `--github USER` | Fetch keys from `https://github.com/USER.keys` |
| `--hostname H` | Set the hostname (default: unchanged) |
| `--timezone TZ` | e.g. `Europe/Berlin`, or `keep`. Default: keep the current zone; if it is UTC use `America/New_York` |
| `--rc link\|append` | Existing `~/.bashrc`, `~/.tmux.conf`, ... handling. Default `link` for a new user, `append` for an existing one |
| `--with LIST` / `--without LIST` | Force features on/off (comma list). `--no-docker` style also works |
| `-y, --yes` | No wizard, checklist or confirmation (implied without a tty) |
| `-n, --dry-run` | Wizard + plan, change nothing |
| `-h, --help` | Usage |

**Features** (the checklist; all on by default; in a container `ufw`, `fail2ban` and `docker` default off)

| Feature | Does |
|---|---|
| `harden` | sshd: `PasswordAuthentication no`, root by key only. Needs a key (given now or already in `authorized_keys`). Config is validated with `sshd -t` and reverted if invalid |
| `ufw` | Deny incoming, allow the sshd port |
| `fail2ban` | ssh brute-force protection |
| `unattended` | Automatic security updates |
| `upgrade` | `apt full-upgrade` |
| `tidy` | journald capped at 200M, stock MOTD quieted (fastfetch runs from the shell instead) |
| `docker` | Docker CE from the official repo, user in the `docker` group, `/opt/stacks`, log rotation |
| `dotfiles` | Clone this repo for the user and run `install.sh` (zsh becomes the login shell) |
| `rootdots` | Same aliases/prompt for root (shares the user's repo; root's login shell is untouched) |

**Environment** (still honoured): `HOSTNAME_NEW`, `TZ` / `TIMEZONE`, `DOTFILES_REPO`, `DOTFILES_REF`.
Prefer the flags: in `curl ... | bash` a variable must sit in front of `bash`, not `curl`
(`curl ... | HOSTNAME_NEW=x bash -s -- user`; `HOSTNAME_NEW=x curl ... | bash` only sets it for curl).

### Do I need to be logged in as root?

No. The script needs root *privileges*:

- If you are root, run it directly.
- If you are a normal user with sudo, pipe it into `sudo bash -s --` (shown above). Run from a file it re-launches itself
  through `sudo` automatically. Otherwise it stops and prints the exact `sudo` command to use.
- The `username` argument is the account being set up, not the account you are logged in as. It can be you.

### Safety nets

- Username, hostname and ssh keys are validated up front; nothing is changed if they are wrong.
- Key-only ssh is applied only if a key exists, and the new sshd config is tested before reload (reverted if it fails).
- Optional steps (firewall, fail2ban, docker, hostname, timezone) warn and continue; the summary lists them.
- The user gets passwordless sudo (`NOPASSWD`) by design, since new accounts have no password. Remove
  `/etc/sudoers.d/90-<user>` if you want sudo to ask.

## What you get

| Area | Tools / config |
|---|---|
| Shell | zsh (autosuggestions, syntax-highlighting, pinned via submodules) or bash; shared history/completion settings |
| Prompt | [starship](https://starship.rs) — identical on every host, shows git/docker/duration |
| CLI replacements | `eza` (ls), `bat` (cat), `fd` (find), `ripgrep` (grep), `duf` (df), `btop` (top), `zoxide` (cd), `fzf`, `tldr`, `delta` (git diff), `ncdu`, `jq`, `fastfetch` |
| Aliases | general (`shell/aliases.sh`), docker/compose (`shell/docker.sh`), helpers (`shell/functions.sh`) |
| Terminal | [Ghostty](https://ghostty.org) (macOS) — `ghostty/config`: Nerd Font, light/dark theme, Option-as-Alt, ssh terminfo integration, native splits |
| tmux | `C-a` prefix, mouse, true color (incl. `xterm-ghostty`), OSC52 clipboard, focus events; `t` opens/attaches session `main` |
| git | delta pager, `pull.rebase`, `push.autoSetupRemote`, aliases; identity in `~/.gitconfig.local` |
| ssh | connection multiplexing, keepalives, `~/.ssh/config.d/*` for per-site hosts |
| Linux firstboot | user+sudo, ssh key-only, ufw, fail2ban, unattended-upgrades, locale, journald cap, Docker CE + log rotation, root gets the same shell |

## Supported platforms

| OS | Notes |
|---|---|
| Debian 13 | Reference platform. |
| Ubuntu 24.04+ | `fastfetch` isn't packaged before 25.04 (skipped; no SSH login banner). Packaged `fzf` is 0.44, too old for `fzf --zsh/--bash`, so the installer downloads a pinned release (`FZF_VERSION` in `install.sh`) to `~/.local/bin`. Docker uses the Ubuntu repo in firstboot. |
| macOS | Homebrew. |
| LXC / containers | Debian 13 and Ubuntu 24.04 templates; see [Proxmox LXC](#proxmox-lxc). |

The installer reads `/etc/os-release` (`DISTRO`, `DISTRO_FAMILY`) and treats anything Debian-like as apt-based.
Distro differences stay in small conditionals; there are no per-OS templates.

## Repository layout

```text
bootstrap.sh          curl|bash entry: installs git if needed, clones/pulls repo, runs install.sh
install.sh            the installer (checklist, plan, progress; flags below)
uninstall.sh          removes wiring, restores latest backups
lib/ui.sh             shared terminal UI: menus, checklists, spinners, steps, summary (bash 3.2 safe)
shell/common.sh       env, PATH, tool init, loads aliases/docker/functions, update check
shell/aliases.sh      general aliases
shell/docker.sh       docker + compose aliases/functions
shell/functions.sh    helper functions
zshrc / bashrc        thin rc files -> source shell/common.sh
tmux.conf gitconfig ssh_config starship.toml
ghostty/config        Ghostty terminal config (macOS), included from ~/.config/ghostty/config
plugins/              git submodules (zsh-autosuggestions, zsh-syntax-highlighting)
firstboot/            linux-firstboot.sh (Debian/Ubuntu/LXC; debian-firstboot.sh is a compat wrapper), mac-firstboot.sh
test/docker-test.sh   run the installer or firstboot in a throwaway Debian/Ubuntu container
.github/workflows     shellcheck + install / uninstall / firstboot smoke tests
```

## The terminal UI

All scripts share `lib/ui.sh`:

| Situation | What you see |
|---|---|
| Interactive terminal | Arrow-key checklists and menus (`space` toggles, `a` all, `n` none, `enter` confirms), a spinner with the last log line and elapsed time per task, `▰▰▰▱▱ 3/7` step progress, a closing summary with warnings |
| Terminal without ANSI / non-UTF-8 locale | Numbered prompts and ASCII symbols |
| `--yes`, no tty, CI | No prompts; plain, line-oriented output |
| `NO_COLOR=1` | No colors |
| Failure | The failing task prints the last lines of its output; the full log path is in the summary (`~/.cache/xt-dotfiles/` or `/var/log/`) |

## install.sh

```text
install.sh [--yes] [--dry-run] [--append|--link] [--no-packages] [--no-chsh]
```

| Flag | Effect |
|---|---|
| (none) | Interactive: shows what exists, a checklist of components, one question for existing files, a plan, then runs |
| `--yes` | Accept defaults, no prompts |
| `--dry-run` | Show the plan and every action, change nothing |
| `--append` | For existing config files: keep them, add one include/source line |
| `--link` | Back up existing files to `<file>.bak.<epoch>`, replace with symlinks into the repo |
| `--no-packages` | Skip apt/brew and tool downloads |
| `--no-chsh` | Don't change default shell |

### Behavior on existing systems

| Case | Result |
|---|---|
| Package already installed | Skipped (checked with `dpkg -s` / `brew list`) |
| Package not in repo | Reported and skipped, install continues |
| No `sudo` (e.g. fresh LXC) | Works as root; as a non-root user without sudo the package step is skipped with a warning |
| Alias already defined elsewhere | No error. Ours load last and win; put anything you want to **keep** in `~/.aliases.local` (loads after everything) |
| Existing `.zshrc` / `.bashrc` / `.tmux.conf` / `.gitconfig` / `.ssh/config` | `--append`: untouched + one include line. `--link`: backed up + symlinked. Interactive: asked once (append / link / ask per file / skip) |
| Already wired (symlink or include present) | Detected, skipped |
| Plugins already present | Skipped |
| Interrupted mid-run | Just re-run; every step is check-then-act |

Append vs link in practice:

- **append** — your old rc runs first, then ours. Zero risk to nvm/conda/oh-my-zsh init. Recommended for laptops and anything you've customized.
- **link** — the host becomes exactly the repo. Recommended for servers. To convert later: `install.sh --link`.

### Where host-specific things go (not in git)

| File | Purpose |
|---|---|
| `~/.aliases.local` | per-host aliases/env, lazy-loaded tools (nvm, pyenv) |
| `~/.gitconfig.local` | `[user] name/email` |
| `~/.ssh/config.d/*` | site host lists; `00-term.conf` on mac sets `TERM` for remote hosts |
| `~/.config/starship.toml` | copied once, then yours to edit |

## Daily use

| Command | What |
|---|---|
| `dotup` | pull repo + re-run installer (no packages) + reload shell |
| `dotupfull` | same, also installs new packages |
| `dots` | cd to repo |
| `reload` | restart shell |
| `t` | tmux attach-or-create `main` |
| `shellbench` | time 3 shell startups (target < 150 ms) |
| `ssh-terminfo host` | push local terminfo to a host that doesn't know your terminal |

Once a day, in the background, the shell checks whether the repo is behind origin and prints
`dotfiles: updates available — run dotup`.

### Alias cheat-sheet

**Files:** `ls ll la lt lS lm` (eza) · `cat`→bat · `grep`→rg · `df`→duf · `top`→btop · `help`→tldr
**Nav:** `.. ... ....` · `-` · `mkd` · `mkcd` · `z <dir>` (zoxide) · `Ctrl-R` history · `Ctrl-T` files · `Alt-C` dirs (fzf)
**System:** `aup ai as ash` (apt) · `bup` (brew) · `sc scs scr jf ju` (systemd) · `ports myip lip psg please`
**Git:** `g gs ga gc gp gl gd glog lg`
**Docker compose:** `dc dcu dcub dcd dcdv dcr dcs dcl dcps dce dcpull dcup dcconf`
**Docker:** `dps dpa di dl dex dstats dip dprune dpruneall lzd` · `dsh <c>` shell in · `dfe`/`dfl` fzf pick exec/logs · `dkill <c>` · `dcupall [dir]` pull+up every stack under `/opt/stacks`

`type <name>` shows what any alias expands to.

## Fonts / icons

Icons (`eza --icons`, starship glyphs) are rendered by **your terminal**, so the Nerd Font only
needs to be on the machine you type on — i.e. the Mac. The installer offers
`font-jetbrains-mono-nerd-font`; the Ghostty config already selects it (Ghostty also bundles
Nerd Font symbol fallback). Servers need nothing.

## Root shells

`linux-firstboot.sh` (feature `rootdots`) symlinks `/root/.xt-dotfiles` to the user's repo and runs the installer for
root with `--no-chsh`, so `sudo -i` has the same aliases. Day to day prefer `sudo -s`
(keeps your env). On an existing host do it manually:

```sh
sudo ln -sfn ~/.xt-dotfiles /root/.xt-dotfiles
sudo git config --global --add safe.directory ~/.xt-dotfiles
sudo DOTFILES=/root/.xt-dotfiles /root/.xt-dotfiles/install.sh --yes --link --no-packages --no-chsh
```

## Testing

```sh
test/docker-test.sh              # fresh Debian 13 container, --link
test/docker-test.sh existing     # container with a pre-existing .zshrc, --append
test/docker-test.sh interactive  # the real checklist UI in a container
test/docker-test.sh firstboot    # linux-firstboot.sh end to end, then log in as the new user
IMAGE=ubuntu:24.04 test/docker-test.sh   # same on Ubuntu
shellcheck install.sh bootstrap.sh uninstall.sh lib/*.sh firstboot/*.sh shell/*.sh
~/.xt-dotfiles/install.sh --dry-run
```

CI (`.github/workflows/lint.yml`) runs shellcheck, a full install + uninstall, and the firstboot flow (new user,
key hardening, idempotent re-run) in `debian:13` and `ubuntu:24.04` containers on every push.

`.gitattributes` forces LF line endings, so a checkout on Windows still produces scripts that run in WSL, containers and VMs.

## Maintenance

**Add an alias:** edit `shell/aliases.sh` (or `docker.sh`), commit, push; `dotup` on each host.

**Add a package:** add to `DEB_PKGS` / `BREW_PKGS` in `install.sh`; `dotupfull` on hosts.

**Change what firstboot offers:** features are the `ui_multi` list and the `t_*` task functions in
`firstboot/linux-firstboot.sh`. Task bodies chain with `&&` / `|| return` on purpose: `set -e` is suppressed when a task
runs under `ui_try`.

**Set up the plugin submodules (once, when creating the repo):**

```sh
git submodule add https://github.com/zsh-users/zsh-autosuggestions plugins/zsh-autosuggestions
git submodule add https://github.com/zsh-users/zsh-syntax-highlighting plugins/zsh-syntax-highlighting
git -C plugins/zsh-autosuggestions checkout v0.7.1
git -C plugins/zsh-syntax-highlighting checkout 0.8.0
git add . && git commit -m "pin zsh plugins"
```

**Bump plugins:** `git -C plugins/<name> checkout <newtag> && git add plugins && git commit`.

**Uninstall:** `~/.xt-dotfiles/uninstall.sh` — shows what it found, then removes symlinks/include lines and restores the most
recent `.bak`. Packages stay. `chsh -s /bin/bash` if you want bash back.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `error: this script ... needs root privileges` | You are not root. Use `... \| sudo bash -s -- ...` (the message prints the command). No root login needed |
| `could not download .../lib/ui.sh` | The branch/ref the one-liner points at doesn't contain `lib/ui.sh` yet; push it or set `DOTFILES_REF` |
| Locked out after firstboot | Hardening only applies with a key. Use the console: `sudo rm /etc/ssh/sshd_config.d/10-hardening.conf && sudo systemctl reload ssh` |
| `ufw`/`fail2ban` warning in an LXC | Expected; use the host firewall, or give the CT the capabilities and `--with ufw,fail2ban` |
| `docker info` fails in an LXC | Enable nesting + keyctl on the CT and restart it |
| Hostname reverts after CT restart | Proxmox owns it; set it in the CT config |
| `bat`/`fd` not found on Debian/Ubuntu | Installer symlinks `batcat`/`fdfind` into `~/.local/bin`; check it's on `PATH` (`path`) |
| Boxes instead of icons | Terminal font isn't a Nerd Font |
| Plain `?`/`[x]` instead of arrows and circles | Locale isn't UTF-8 (`locale -a`, `dpkg-reconfigure locales`) or `TERM=dumb`; the scripts fall back to ASCII on purpose |
| Alt-C / Alt-b/f don't work in Ghostty | `macos-option-as-alt = true` (set in `ghostty/config`); reload config with Cmd-Shift-, |
| Ghostty config errors | `ghostty +validate-config` |
| Remote host: `unknown terminal type xterm-ghostty` | Ghostty's `ssh-terminfo` feature handles it; else `ssh-terminfo host` |
| `WARNING: terminal is not fully functional` / tmux colors wrong over ssh | `ssh-terminfo host`, or ensure `~/.ssh/config.d/00-term.conf` exists on the Mac |
| `perl: warning: Setting locale failed` | Host lacks `en_US.UTF-8`; firstboot runs `locale-gen`. Manually: `sudo dpkg-reconfigure locales` |
| Slow shell start | `shellbench`; move nvm/pyenv/conda init into `~/.aliases.local` and lazy-load |
| `chsh: PAM authentication failed` | Run `chsh -s $(which zsh)` yourself; or ignore and keep bash |
| Git says "dubious ownership" as root | `git config --global --add safe.directory /home/<user>/.xt-dotfiles` |
| Old alias still winning in append mode | It's defined in `~/.aliases.local` or your terminal app; `type <alias>`, then remove or override |
| `bad interpreter: /usr/bin/env bash\r` | CRLF line endings from a Windows checkout; `.gitattributes` prevents it for new clones, otherwise `git add --renormalize .` |

## When to outgrow this

- **Per-host templating, secrets, many OS variants** → [chezmoi](https://www.chezmoi.io) (same layout, adds templates/encryption/`chezmoi update`).
- **Fleet config that must be re-applied** (users, sshd, firewall, docker daemon) → convert `firstboot/linux-firstboot.sh` to an Ansible playbook; it's already structured as idempotent tasks.
