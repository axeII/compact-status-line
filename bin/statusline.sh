#!/usr/bin/env bash
# Minimal single-line Claude Code status line.
# Reads the status line JSON payload from stdin and prints one compact line.
set -u
input="$(cat)"

get() {
  printf '%s' "$input" | jq -r "$1 // empty" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Terminal background detection
#
# Claude Code does not pass its theme (or the terminal background) in the
# status line JSON, so we work it out ourselves. Everything below stays on the
# terminal's own ANSI palette so the line matches whatever theme is loaded --
# we only pick *which* palette entries read well against the background.
#
# Order: explicit override, then COLORFGBG (set by some terminals), then the
# macOS system appearance, then dark. A terminal that follows the system
# appearance (Ghostty with `theme = dark:...,light:...`, for example) matches
# the macOS answer. On Linux without COLORFGBG the result is dark.
#
# The answer is cached in $TMPDIR for 10 seconds, because the status line
# re-renders often and `defaults read` costs a process spawn.
#
# Override with: CLAUDE_STATUSLINE_THEME=light|dark
# ---------------------------------------------------------------------------
bg_cache="${TMPDIR:-/tmp}/claude-statusline-bg"
bg_cache_ttl=10

# GNU form first: GNU `stat -f` means --file-system, so `stat -f %m` prints a
# filesystem report to stdout before failing, and that text would end up in
# the mtime. BSD/macOS `stat -c` fails without printing anything to stdout.
file_mtime() {
  stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null
}

probe_background() {
  # COLORFGBG is "fg;bg"; a background index of 7 or 9-15 is a light one.
  if [ -n "${COLORFGBG:-}" ]; then
    case "${COLORFGBG##*;}" in
      7|9|10|11|12|13|14|15) printf 'light'; return ;;
      0|1|2|3|4|5|6|8)       printf 'dark';  return ;;
    esac
  fi
  if [ "$(uname -s 2>/dev/null)" = "Darwin" ]; then
    # The key is absent entirely in light mode, which is the "light" answer.
    if [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" = "Dark" ]; then
      printf 'dark'
    else
      printf 'light'
    fi
    return
  fi
  printf 'dark'
}

background="${CLAUDE_STATUSLINE_THEME:-}"
if [ -z "$background" ]; then
  now_ts="$(date +%s)"
  cached_at="$(file_mtime "$bg_cache")"
  # Anything but a plain number means no usable cache; under `set -u`,
  # arithmetic on stray text would stop the script.
  case "$cached_at" in ''|*[!0-9]*) cached_at="" ;; esac
  if [ -n "$cached_at" ] && [ $(( now_ts - cached_at )) -lt "$bg_cache_ttl" ]; then
    background="$(cat "$bg_cache" 2>/dev/null)"
  fi
  if [ -z "$background" ]; then
    background="$(probe_background)"
    printf '%s' "$background" > "$bg_cache" 2>/dev/null
  fi
fi

# ---------------------------------------------------------------------------
# Palette
#
# DIM (SGR 2) rather than a hard-coded gray: it dims whatever the terminal's
# own foreground already is, so it stays legible on both backgrounds.
#
# On a light background the mid-tone hues of most themes (yellow and magenta
# especially) sit close to white, so they are rendered bold to thicken the
# strokes, and the usage bars borrow blue -- which stays strong on light --
# instead of magenta. On dark the plain hues already have plenty of contrast.
# ---------------------------------------------------------------------------
BOLD='\033[1m'; DIM='\033[2m'; RESET='\033[0m'

if [ "$background" = "light" ]; then
  CYAN="${BOLD}\033[36m"
  GREEN="${BOLD}\033[32m"
  YELLOW="${BOLD}\033[33m"
  RED="${BOLD}\033[31m"
  USAGE="${BOLD}\033[34m"
else
  CYAN='\033[36m'
  GREEN='\033[32m'
  YELLOW='\033[33m'
  RED='\033[31m'
  USAGE='\033[35m'
fi

# Green under 70%, yellow 70-89%, red 90%+.
level_color() {
  pct="$1"
  if [ "$pct" -ge 90 ]; then printf '%s' "$RED"
  elif [ "$pct" -ge 70 ]; then printf '%s' "$YELLOW"
  else printf '%s' "$GREEN"; fi
}

# Renders a "snake" bar: filled block cells up to pct of width, faint
# block cells for the rest. Any nonzero pct shows at least one filled
# cell, since a bar's width is often too coarse to round it up on its
# own (e.g. 5% on an 8-cell bar rounds to zero otherwise).
#
# The empty cells are drawn dim rather than in the accent color: a colored
# shade block is nearly invisible on a light background, so an unfilled bar
# would otherwise vanish there.
render_bar() {
  local pct=$1 width=$2 color=$3
  local filled=$(( (pct * width + 50) / 100 ))
  [ "$filled" -eq 0 ] && [ "$pct" -gt 0 ] && filled=1
  [ "$filled" -gt "$width" ] && filled=$width
  local empty=$((width - filled))
  local on="" off="" i
  for (( i = 0; i < filled; i++ )); do on+="█"; done
  for (( i = 0; i < empty; i++ )); do off+="░"; done
  printf '%s' "${on:+${color}${on}${RESET}}${off:+${DIM}${off}${RESET}}"
}

# Formats a countdown in seconds as "Xd" once a day or more remains, else
# "Xh Ym" (or "Ym" under an hour).
format_remaining() {
  local secs=$1
  [ "$secs" -lt 0 ] && secs=0
  local days=$(( secs / 86400 ))
  if [ "$days" -ge 1 ]; then
    printf '%dd' "$days"
  else
    local hours=$(( secs / 3600 )) mins=$(( (secs % 3600) / 60 ))
    if [ "$hours" -ge 1 ]; then printf '%dh %dm' "$hours" "$mins"
    else printf '%dm' "$mins"; fi
  fi
}

cwd="$(get '.workspace.current_dir')"
[ -z "$cwd" ] && cwd="$(get '.cwd')"
[ -z "$cwd" ] && cwd="$PWD"

# ~-relative short path; collapse to ".../parent/leaf" if it's still deep.
home="${HOME%/}"
case "$cwd" in
  "$home"|"$home"/*) short_cwd="~${cwd#$home}" ;;
  *) short_cwd="$cwd" ;;
esac
IFS='/' read -ra __parts <<< "$short_cwd"
__n=${#__parts[@]}
if [ "$__n" -gt 3 ]; then
  short_cwd=".../${__parts[$((__n-2))]}/${__parts[$((__n-1))]}"
fi

# Git branch + cheap dirty/ahead-behind indicator (single git status call).
git_info=""
if command -v git >/dev/null 2>&1 && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch="$(git -C "$cwd" --no-optional-locks branch --show-current 2>/dev/null)"
  [ -z "$branch" ] && branch="$(git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null)"
  status_out="$(git -C "$cwd" --no-optional-locks status --porcelain=v2 --branch 2>/dev/null)"
  ahead="$(printf '%s\n' "$status_out" | awk '/^# branch.ab/ {gsub(/\+/,"",$3); print $3}')"
  behind="$(printf '%s\n' "$status_out" | awk '/^# branch.ab/ {gsub(/-/,"",$4); print $4}')"
  dirty=""
  if printf '%s\n' "$status_out" | grep -qv '^#'; then dirty="*"; fi
  ab=""
  [ -n "$ahead" ] && [ "$ahead" != "0" ] && ab="${ab}↑${ahead}"
  [ -n "$behind" ] && [ "$behind" != "0" ] && ab="${ab}↓${behind}"
  if [ -n "$branch" ]; then
    git_info=" · ${branch}${dirty}${ab:+ $ab}"
  fi
fi

model="$(get '.model.display_name')"

# Extended-context models (e.g. 1M-token Sonnet/Opus) get a "(1M context)"
# annotation; the default 200K window isn't worth calling out.
ctx_size="$(get '.context_window.context_window_size')"
ctx_annotation=""
if [ -n "$ctx_size" ] && [ "$ctx_size" -gt 200000 ] 2>/dev/null; then
  ctx_m=$(( ctx_size / 1000000 ))
  [ "$ctx_m" -ge 1 ] && ctx_annotation=" (${ctx_m}M context)"
fi
model_colored="${CYAN}[${model}${ctx_annotation}]${RESET}"

# Reasoning effort, only shown when Claude Code actually exposes it.
effort="$(get '.effort.level')"
effort_part=""
[ -n "$effort" ] && effort_part=" ${DIM}(${effort})${RESET}"

# Context window usage — filling "snake" bar (█ filled / ░ empty).
ctx_pct="$(get '.context_window.used_percentage')"
ctx_part=""
if [ -n "$ctx_pct" ]; then
  ctx_int="$(LC_ALL=C printf '%.0f' "$ctx_pct")"
  ctx_color="$(level_color "$ctx_int")"
  ctx_bar="$(render_bar "$ctx_int" 10 "$ctx_color")"
  ctx_part=" ${ctx_bar} ${ctx_color}${ctx_int}%${RESET}"
fi

# 5h / 7-day rate-limit usage — only present for Claude.ai subscribers after
# the first API response of the session; omitted otherwise. A single "usage"
# hue regardless of level, so they read as "usage" rather than "alert".
# Each is labeled with the time left until that window resets.
now="$(date +%s)"
five="$(get '.rate_limits.five_hour.used_percentage')"
five_resets="$(get '.rate_limits.five_hour.resets_at')"
week="$(get '.rate_limits.seven_day.used_percentage')"
week_resets="$(get '.rate_limits.seven_day.resets_at')"
limits_part=""
lp=""
if [ -n "$five" ]; then
  five_int="$(LC_ALL=C printf '%.0f' "$five")"
  five_bar="$(render_bar "$five_int" 8 "$USAGE")"
  five_left=""
  case "$five_resets" in ''|*[!0-9]*) ;; *) five_left="$(format_remaining $(( five_resets - now )))" ;; esac
  lp="${DIM}Usage${RESET} ${five_bar} ${five_int}%"
  [ -n "$five_left" ] && lp="${lp} ${DIM}(${five_left} / 5h)${RESET}"
fi
if [ -n "$week" ]; then
  week_int="$(LC_ALL=C printf '%.0f' "$week")"
  week_bar="$(render_bar "$week_int" 8 "$USAGE")"
  week_left=""
  case "$week_resets" in ''|*[!0-9]*) ;; *) week_left="$(format_remaining $(( week_resets - now )))" ;; esac
  w="${DIM}Weekly${RESET} ${week_bar} ${week_int}%"
  [ -n "$week_left" ] && w="${w} ${DIM}(${week_left} / Weekly)${RESET}"
  lp="${lp:+$lp | }$w"
fi
[ -n "$lp" ] && limits_part=" | $lp"

printf '%s%s | %b%b%b%b\n' "$short_cwd" "$git_info" "$model_colored" "$effort_part" "$ctx_part" "$limits_part"
exit 0
