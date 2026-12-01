#!/usr/bin/env bash
# Shared terminal UI for the xt-dotfiles scripts (install, uninstall, bootstrap, firstboot).
# Sourced, never executed. Works on bash 3.2 (macOS) and degrades to plain text when there is
# no tty, TERM=dumb or NO_COLOR is set. Nothing here depends on the rest of the repo.
#
#   Output     ui_banner ui_box ui_step ui_ok ui_warn ui_err ui_info ui_skip ui_kv ui_hint ui_cmd ui_done
#   Progress   ui_task "label" cmd...   (spinner + live last log line; fatal styling on failure)
#              ui_try  "label" cmd...   (same, but failure is shown as a warning)
#   Input      ui_confirm  ui_select  ui_multi  ui_input   (arrows/space/enter, numbered fallback)
#
# Inputs honour UI_YES=1 (take defaults) and no-tty (take defaults). UI_DRY=1 turns tasks into previews.

UI_YES="${UI_YES:-0}"
UI_DRY="${UI_DRY:-0}"
UI_NAME="${UI_NAME:-install}"
UI_LOG="${UI_LOG:-}"
UI_COUNT_OK=0 UI_COUNT_WARN=0 UI_COUNT_FAIL=0 UI_WARN_LIST=""
UI_STEP_N=0 UI_STEP_TOTAL=0
UI_SPIN_PID="" UI_CHOICE="" UI_SELECTED="" UI_INPUT="" UI_KEY=""

ui_init() {
  UI_OUT_TTY=0; [[ -t 1 ]] && UI_OUT_TTY=1
  UI_IN_TTY=0;  { : </dev/tty; } 2>/dev/null && UI_IN_TTY=1
  UI_ANSI=0;    if (( UI_OUT_TTY )) && [[ ${TERM:-dumb} != dumb ]]; then UI_ANSI=1; fi
  UI_COLOR=$UI_ANSI; [[ -n ${NO_COLOR:-} ]] && UI_COLOR=0
  UI_MENU=0;    if (( UI_ANSI && UI_IN_TTY )); then UI_MENU=1; fi

  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) UI_UTF=1 ;;
    *) UI_UTF=0 ;;
  esac

  UI_COLS="$(tput cols 2>/dev/null || true)"; [[ $UI_COLS =~ ^[0-9]+$ ]] || UI_COLS="${COLUMNS:-80}"
  (( UI_COLS < 50 )) && UI_COLS=50
  UI_W=$(( UI_COLS - 4 )); (( UI_W > 68 )) && UI_W=68

  if (( UI_COLOR )); then
    C_RESET=$'\033[0m' C_BOLD=$'\033[1m' C_DIM=$'\033[2m'
    C_RED=$'\033[1;31m' C_GREEN=$'\033[1;32m' C_YELLOW=$'\033[1;33m' C_BLUE=$'\033[1;34m' C_CYAN=$'\033[1;36m'
  else
    C_RESET="" C_BOLD="" C_DIM="" C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_CYAN=""
  fi
  if (( UI_ANSI )); then C_HIDE=$'\033[?25l' C_SHOW=$'\033[?25h' C_CLR=$'\r\033[K'
  else C_HIDE="" C_SHOW="" C_CLR=""; fi

  if (( UI_UTF )); then
    S_OK="✔" S_FAIL="✘" S_WARN="▲" S_INFO="●" S_SKIP="–" S_DRY="◌" S_RUN="…" S_PTR="❯" S_ASK="?"
    S_ON="◉" S_OFF="○" S_BAR_ON="▰" S_BAR_OFF="▱" S_ARROW="→" S_DOT="•" S_H="─"
    S_TL="╭" S_TR="╮" S_BL="╰" S_BR="╯" S_V="│"
    UI_FRAMES=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
  else
    S_OK="+" S_FAIL="x" S_WARN="!" S_INFO="*" S_SKIP="-" S_DRY="~" S_RUN="." S_PTR=">" S_ASK="?"
    S_ON="[x]" S_OFF="[ ]" S_BAR_ON="#" S_BAR_OFF="-" S_ARROW="->" S_DOT="-" S_H="-"
    S_TL="+" S_TR="+" S_BL="+" S_BR="+" S_V="|"
    UI_FRAMES=("|" "/" "-" "\\")
  fi
  return 0
}
ui_init

ui_cleanup() {
  if [[ -n $UI_SPIN_PID ]]; then kill "$UI_SPIN_PID" 2>/dev/null || true; UI_SPIN_PID=""; fi
  printf '%s' "$C_SHOW"
  return 0
}
trap ui_cleanup EXIT
trap 'ui_cleanup; printf "\n  interrupted\n"; exit 130' INT TERM

# ---------- small helpers ----------
ui_tilde() { local t='~' h="${HOME:-/nonexistent}"; printf '%s' "${1/#$h/$t}"; }
ui__rep()  { local s; s="$(printf '%*s' "$2" '')"; printf '%s' "${s// /$1}"; }   # ui__rep <char> <count>
ui__log_init() {
  [[ -n $UI_LOG ]] && return 0
  local d="${XDG_CACHE_HOME:-${HOME:-/tmp}/.cache}/xt-dotfiles"
  mkdir -p "$d" 2>/dev/null || d="${TMPDIR:-/tmp}"
  UI_LOG="$d/$UI_NAME-$(date +%Y%m%d-%H%M%S).log"
  return 0
}
ui__elapsed() {  # seconds -> 12s / 1m05s ; empty below 2s
  local s=$1
  if (( s >= 60 )); then printf '%dm%02ds' $((s/60)) $((s%60)); elif (( s >= 2 )); then printf '%ds' "$s"; fi
  return 0
}
ui__line() {  # symbol color text [detail]
  if [[ -n ${4:-} ]]; then printf '  %s%s%s %s  %s%s%s\n' "$2" "$1" "$C_RESET" "$3" "$C_DIM" "$4" "$C_RESET"
  else printf '  %s%s%s %s\n' "$2" "$1" "$C_RESET" "$3"; fi
}

# ---------- output ----------
ui_ok()   { UI_COUNT_OK=$((UI_COUNT_OK+1));     ui__line "$S_OK"   "$C_GREEN"  "$1" "${2:-}"; }
ui_warn() { UI_COUNT_WARN=$((UI_COUNT_WARN+1)); UI_WARN_LIST="$UI_WARN_LIST$1"$'\n'; ui__line "$S_WARN" "$C_YELLOW" "$1" "${2:-}"; }
ui_err()  { UI_COUNT_FAIL=$((UI_COUNT_FAIL+1)); ui__line "$S_FAIL" "$C_RED"    "$1" "${2:-}"; }
ui_info() { ui__line "$S_INFO" "$C_BLUE" "$1" "${2:-}"; }
ui_skip() { ui__line "$S_SKIP" "$C_DIM"  "$1" "${2:-}"; }
ui_hint() { printf '    %s%s%s\n' "$C_DIM" "$1" "$C_RESET"; }
ui_cmd()  { printf '    %s$ %s%s\n' "$C_BOLD" "$1" "$C_RESET"; }
ui_kv()   { printf '  %s%-12s%s %s\n' "$C_DIM" "$1" "$C_RESET" "$2"; }   # ui_kv label value
ui_blank() { printf '\n'; }

ui_box() {  # ui_box "Title" "plain line" ...
  local title="$1"; shift
  local iw=$(( UI_W - 4 )) line text fill=$(( UI_W - 5 - ${#title} ))
  (( fill < 1 )) && fill=1
  printf '\n  %s%s%s%s %s%s%s %s%s%s\n' "$C_CYAN" "$S_TL" "$S_H" "$C_RESET" "$C_BOLD" "$title" "$C_RESET" \
    "$C_CYAN" "$(ui__rep "$S_H" "$fill")$S_TR" "$C_RESET"
  for line in "$@"; do
    text="${line:0:$iw}"
    printf '  %s%s%s %-*s %s%s%s\n' "$C_CYAN" "$S_V" "$C_RESET" "$iw" "$text" "$C_CYAN" "$S_V" "$C_RESET"
  done
  printf '  %s%s%s%s%s\n' "$C_CYAN" "$S_BL" "$(ui__rep "$S_H" $(( UI_W - 2 )))" "$S_BR" "$C_RESET"
}
ui_banner() { ui_box "$1" "${@:2}"; }

ui_step() {  # ui_step "Title"   (uses UI_STEP_TOTAL set by the caller)
  UI_STEP_N=$((UI_STEP_N+1))
  local bar="" i filled=0 total=10
  (( UI_STEP_TOTAL > 0 )) && filled=$(( UI_STEP_N * total / UI_STEP_TOTAL ))
  for (( i=0; i<total; i++ )); do
    if (( i < filled )); then bar="$bar$S_BAR_ON"; else bar="$bar$S_BAR_OFF"; fi
  done
  printf '\n  %s%s%s  %s%d/%d%s  %s%s%s\n' "$C_CYAN" "$bar" "$C_RESET" "$C_DIM" "$UI_STEP_N" "$UI_STEP_TOTAL" "$C_RESET" "$C_BOLD" "$1" "$C_RESET"
}

ui_done() {  # ui_done "Headline"
  local parts="$UI_COUNT_OK done"
  (( UI_COUNT_WARN )) && parts="$parts, $UI_COUNT_WARN warning(s)"
  (( UI_COUNT_FAIL )) && parts="$parts, $UI_COUNT_FAIL failed"
  (( UI_DRY )) && parts="dry-run: nothing was changed"
  if [[ -n $UI_LOG ]]; then ui_box "$1" "$parts" "log: $(ui_tilde "$UI_LOG")"; else ui_box "$1" "$parts"; fi
  if [[ -n $UI_WARN_LIST ]]; then
    printf '\n  %sNeeds attention%s\n' "$C_YELLOW" "$C_RESET"
    printf '%s' "$UI_WARN_LIST" | while IFS= read -r l; do [[ -n $l ]] && printf '    %s %s\n' "$S_WARN" "$l"; done
  fi
  return 0
}

# ---------- tasks / progress ----------
ui__last_line() {
  { tail -c 600 "$UI_LOG" 2>/dev/null | tr '\r' '\n' | sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' \
    | grep -v '^[[:space:]]*$' | tail -n 1 | tr -d '\000-\010\013-\037'; } || true
  return 0
}

ui__task() {  # ui__task normal|soft "label" cmd args...
  local mode="$1" label="$2"; shift 2
  if (( UI_DRY )); then ui__line "$S_DRY" "$C_DIM" "$label" "dry-run"; return 0; fi
  ui__log_init
  { printf '\n[%s] %s\n$ ' "$(date +%T)" "$label"; printf '%q ' "$@"; printf '\n'; } >>"$UI_LOG" 2>/dev/null || true

  local start=$SECONDS rc=0 tick=0 detail="" frame max n=${#UI_FRAMES[@]} off
  off="$(wc -c <"$UI_LOG" 2>/dev/null | tr -d ' ')"; off="${off:-0}"
  "$@" >>"$UI_LOG" 2>&1 </dev/null &
  UI_SPIN_PID=$!
  if (( UI_ANSI )); then
    printf '%s' "$C_HIDE"
    while kill -0 "$UI_SPIN_PID" 2>/dev/null; do
      (( tick % 4 == 0 )) && detail="$(ui__last_line)"
      frame="${UI_FRAMES[tick % n]}"
      max=$(( UI_COLS - 18 - ${#label} )); (( max < 0 )) && max=0
      printf '%s  %s%s%s %s' "$C_CLR" "$C_CYAN" "$frame" "$C_RESET" "$label"
      (( max > 8 )) && [[ -n $detail ]] && printf '  %s%s%s' "$C_DIM" "${detail:0:$max}" "$C_RESET"
      printf ' %s%s%s' "$C_DIM" "$(ui__elapsed $(( SECONDS - start )))" "$C_RESET"
      tick=$((tick+1)); sleep 0.1
    done
    printf '%s%s' "$C_CLR" "$C_SHOW"
  else
    printf '  %s %s\n' "$S_RUN" "$label"
  fi
  if wait "$UI_SPIN_PID"; then rc=0; else rc=$?; fi
  UI_SPIN_PID=""

  local took; took="$(ui__elapsed $(( SECONDS - start )))"
  if (( rc == 0 )); then ui_ok "$label" "$took"; return 0; fi
  if [[ $mode == soft ]]; then
    ui_warn "$label" "failed (exit $rc) - see log"
    tail -c +$((off+1)) "$UI_LOG" 2>/dev/null | tail -n 5 | sed 's/^/      /' | cut -c1-$((UI_COLS-2)) | while IFS= read -r l; do printf '%s%s%s\n' "$C_DIM" "$l" "$C_RESET"; done
  else
    ui_err "$label" "failed (exit $rc)"
    tail -c +$((off+1)) "$UI_LOG" 2>/dev/null | tail -n 12 | cut -c1-$((UI_COLS-8)) | while IFS= read -r l; do printf '      %s%s%s\n' "$C_DIM" "$l" "$C_RESET"; done
    printf '      %sfull log: %s%s\n' "$C_DIM" "$UI_LOG" "$C_RESET"
  fi
  return "$rc"
}
ui_task() { ui__task normal "$@"; }
ui_try()  { ui__task soft "$@"; }

# ---------- input ----------
ui__can_ask() { (( ! UI_YES )) && (( UI_IN_TTY )); }

ui__key() {  # sets UI_KEY: up down enter space esc or the literal character
  local k rest=""
  IFS= read -rsn1 k </dev/tty || { UI_KEY=enter; return 0; }
  case $k in
    $'\033') IFS= read -rsn2 -t 1 rest </dev/tty || true
             case $rest in '[A'|'OA') UI_KEY=up;; '[B'|'OB') UI_KEY=down;; *) UI_KEY=esc;; esac ;;
    '') UI_KEY=enter ;;
    ' ') UI_KEY=space ;;
    *)  UI_KEY=$k ;;
  esac
  return 0
}

ui_confirm() {  # ui_confirm "Question" [y|n]   -> exit status 0 = yes
  local q="$1" def="${2:-y}" hint ans
  ui__can_ask || { [[ $def == y ]]; return; }
  if [[ $def == y ]]; then hint="Y/n"; else hint="y/N"; fi
  printf '\n  %s%s%s %s%s %s[%s]%s ' "$C_CYAN" "$S_ASK" "$C_RESET" "$C_BOLD" "$q" "$C_DIM" "$hint" "$C_RESET"
  while :; do
    ui__key
    case $UI_KEY in
      y|Y) printf '%sYes%s\n' "$C_GREEN" "$C_RESET"; return 0 ;;
      n|N) printf '%sNo%s\n'  "$C_YELLOW" "$C_RESET"; return 1 ;;
      enter) if [[ $def == y ]]; then printf '%sYes%s\n' "$C_GREEN" "$C_RESET"; return 0
             else printf '%sNo%s\n' "$C_YELLOW" "$C_RESET"; return 1; fi ;;
    esac
  done
}

ui_input() {  # ui_input "Prompt" "default"  -> UI_INPUT
  local q="$1" def="${2:-}" ans=""
  UI_INPUT="$def"
  ui__can_ask || return 0
  printf '\n  %s%s%s %s%s%s %s[%s]%s ' "$C_CYAN" "$S_ASK" "$C_RESET" "$C_BOLD" "$q" "$C_RESET" "$C_DIM" "${def:-none}" "$C_RESET"
  IFS= read -r ans </dev/tty || ans=""
  UI_INPUT="${ans:-$def}"
  return 0
}

# ui_select "Title" default_key "key|Label|Description" ...   -> UI_CHOICE=key
ui_select() {
  local title="$1" def="$2"; shift 2
  local n=$# i=0 sel=0 lw=0 item k l d
  local keys=() labels=() descs=()
  for item in "$@"; do
    IFS='|' read -r k l d <<<"$item"
    keys[i]="$k"; labels[i]="$l"; descs[i]="${d:-}"
    (( ${#l} > lw )) && lw=${#l}
    [[ $k == "$def" ]] && sel=$i
    i=$((i+1))
  done
  UI_CHOICE="${keys[sel]}"
  ui__can_ask || return 0

  if (( ! UI_MENU )); then
    printf '\n  %s%s%s %s%s%s\n' "$C_CYAN" "$S_ASK" "$C_RESET" "$C_BOLD" "$title" "$C_RESET"
    for (( i=0; i<n; i++ )); do printf '    %d) %-*s %s%s%s\n' $((i+1)) "$lw" "${labels[i]}" "$C_DIM" "${descs[i]}" "$C_RESET"; done
    local ans; printf '  choice [%s]: ' "$((sel+1))"; IFS= read -r ans </dev/tty || ans=""
    if [[ $ans =~ ^[0-9]+$ ]] && (( ans >= 1 && ans <= n )); then UI_CHOICE="${keys[ans-1]}"; fi
    return 0
  fi

  local lines=$(( n + 2 )) maxd=$(( UI_COLS - lw - 10 ))
  ui__select_draw() {
    local j
    printf '%s  %s%s%s %s%s%s\n' "$C_CLR" "$C_CYAN" "$S_ASK" "$C_RESET" "$C_BOLD" "$title" "$C_RESET"
    for (( j=0; j<n; j++ )); do
      if (( j == sel )); then printf '%s    %s%s %-*s%s' "$C_CLR" "$C_CYAN" "$S_PTR" "$lw" "${labels[j]}" "$C_RESET"
      else printf '%s      %-*s' "$C_CLR" "$lw" "${labels[j]}"; fi
      (( maxd > 8 )) && printf '  %s%s%s' "$C_DIM" "${descs[j]:0:$maxd}" "$C_RESET"
      printf '\n'
    done
    printf '%s    %sup/down move  enter select%s\n' "$C_CLR" "$C_DIM" "$C_RESET"
  }
  printf '\n%s' "$C_HIDE"
  ui__select_draw
  while :; do
    ui__key
    case $UI_KEY in
      up|k)   sel=$(( (sel + n - 1) % n )) ;;
      down|j) sel=$(( (sel + 1) % n )) ;;
      enter)  break ;;
      [1-9])  (( UI_KEY <= n )) && sel=$(( UI_KEY - 1 )) ;;
    esac
    printf '\033[%dA' "$lines"; ui__select_draw
  done
  printf '\033[%dA\033[J' "$lines"
  printf '  %s%s%s %s%s%s  %s%s %s%s\n%s' "$C_GREEN" "$S_OK" "$C_RESET" "$C_BOLD" "$title" "$C_RESET" "$C_CYAN" "$S_ARROW" "${labels[sel]}" "$C_RESET" "$C_SHOW"
  UI_CHOICE="${keys[sel]}"
  return 0
}

# ui_multi "Title" "key|Label|Description|on|off" ... ("#|Heading" adds a group header) -> UI_SELECTED="k1 k2"
ui_multi() {
  local title="$1"; shift
  local n=$# i=0 sel=0 lw=0 item k l d s
  local keys=() labels=() descs=() on=() hdr=()
  for item in "$@"; do
    IFS='|' read -r k l d s <<<"$item"
    keys[i]="$k"; labels[i]="$l"; descs[i]="${d:-}"
    if [[ $k == "#" ]]; then hdr[i]=1; on[i]=0; else hdr[i]=0; if [[ ${s:-on} == on ]]; then on[i]=1; else on[i]=0; fi
      (( ${#l} > lw )) && lw=${#l}; fi
    i=$((i+1))
  done
  while (( hdr[sel] )); do sel=$((sel+1)); done

  ui__multi_collect() { local j; UI_SELECTED=""; for (( j=0; j<n; j++ )); do (( on[j] )) && UI_SELECTED="$UI_SELECTED${keys[j]} "; done; return 0; }
  ui__multi_collect
  ui__can_ask || return 0

  if (( ! UI_MENU )); then
    local ans num
    printf '\n  %s%s%s %s%s%s\n' "$C_CYAN" "$S_ASK" "$C_RESET" "$C_BOLD" "$title" "$C_RESET"
    while :; do
      for (( i=0; i<n; i++ )); do
        if (( hdr[i] )); then printf '   %s%s%s\n' "$C_BOLD" "${labels[i]}" "$C_RESET"
        else printf '   %2d %s %-*s %s%s%s\n' $((i+1)) "$( ((on[i])) && printf '%s' "$S_ON" || printf '%s' "$S_OFF")" "$lw" "${labels[i]}" "$C_DIM" "${descs[i]}" "$C_RESET"; fi
      done
      printf '  toggle numbers (e.g. 2 4), Enter to accept: '; IFS= read -r ans </dev/tty || ans=""
      [[ -z $ans ]] && break
      for num in $ans; do
        if [[ $num =~ ^[0-9]+$ ]] && (( num >= 1 && num <= n )) && (( ! hdr[num-1] )); then on[num-1]=$(( 1 - on[num-1] )); fi
      done
    done
    ui__multi_collect; return 0
  fi

  local lines=$(( n + 2 )) maxd=$(( UI_COLS - lw - 14 ))
  ui__multi_draw() {
    local j mark
    printf '%s  %s%s%s %s%s%s\n' "$C_CLR" "$C_CYAN" "$S_ASK" "$C_RESET" "$C_BOLD" "$title" "$C_RESET"
    for (( j=0; j<n; j++ )); do
      if (( hdr[j] )); then printf '%s    %s%s%s\n' "$C_CLR" "$C_DIM" "${labels[j]}" "$C_RESET"; continue; fi
      if (( on[j] )); then mark="$C_GREEN$S_ON$C_RESET"; else mark="$C_DIM$S_OFF$C_RESET"; fi
      if (( j == sel )); then printf '%s  %s%s%s %s %s%-*s%s' "$C_CLR" "$C_CYAN" "$S_PTR" "$C_RESET" "$mark" "$C_BOLD" "$lw" "${labels[j]}" "$C_RESET"
      else printf '%s    %s %-*s' "$C_CLR" "$mark" "$lw" "${labels[j]}"; fi
      (( maxd > 8 )) && printf '  %s%s%s' "$C_DIM" "${descs[j]:0:$maxd}" "$C_RESET"
      printf '\n'
    done
    printf '%s    %sup/down move  space toggle  a all  n none  enter confirm%s\n' "$C_CLR" "$C_DIM" "$C_RESET"
  }
  printf '\n%s' "$C_HIDE"
  ui__multi_draw
  while :; do
    ui__key
    case $UI_KEY in
      up|k)   sel=$(( (sel + n - 1) % n )); while (( hdr[sel] )); do sel=$(( (sel + n - 1) % n )); done ;;
      down|j) sel=$(( (sel + 1) % n ));     while (( hdr[sel] )); do sel=$(( (sel + 1) % n )); done ;;
      space)  on[sel]=$(( 1 - on[sel] )) ;;
      a)      for (( i=0; i<n; i++ )); do (( hdr[i] )) || on[i]=1; done ;;
      n)      for (( i=0; i<n; i++ )); do on[i]=0; done ;;
      enter)  break ;;
    esac
    printf '\033[%dA' "$lines"; ui__multi_draw
  done
  ui__multi_collect
  printf '\033[%dA\033[J' "$lines"
  local count=0 j; for (( j=0; j<n; j++ )); do (( on[j] )) && count=$((count+1)); done
  printf '  %s%s%s %s%s%s  %s%d selected%s\n%s' "$C_GREEN" "$S_OK" "$C_RESET" "$C_BOLD" "$title" "$C_RESET" "$C_DIM" "$count" "$C_RESET" "$C_SHOW"
  return 0
}
ui_has() { case " $UI_SELECTED " in *" $1 "*) return 0;; *) return 1;; esac; }
