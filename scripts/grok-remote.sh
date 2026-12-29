#!/usr/bin/env bash
# Keep one hidden Grok CLI session running so Remote Control stays reachable
# while this user is logged in and the computer is awake.
#
# Remote Control needs a live interactive Grok UI. A grok -p run does not count.
# This helper never starts that UI until grok 2.0+ is installed, tmux is
# available, and the CLI is signed in.

set -euo pipefail

SESSION_NAME="${GROK_REMOTE_SESSION:-grok-remote}"
WORKDIR="${GROK_REMOTE_CWD:-$HOME}"
RETRY_SECONDS="${GROK_REMOTE_RETRY_SECONDS:-10}"

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

log() {
  # /bin/echo is a separate process, so each line reaches a launchd log file
  # immediately. Bash printf to a redirected stdout stays fully buffered.
  /bin/echo "grok-remote: $*"
}

find_grok() {
  local candidate
  candidate="$(command -v grok 2>/dev/null || true)"
  if [[ -n "$candidate" ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  if [[ -x "$HOME/.local/bin/grok" ]]; then
    printf '%s\n' "$HOME/.local/bin/grok"
    return 0
  fi
  return 1
}

grok_major_version() {
  local grok_bin="$1"
  "$grok_bin" --version 2>/dev/null | awk '{
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^[0-9]+/) {
        split($i, parts, /[^0-9]/)
        print parts[1]
        exit
      }
    }
  }'
}

grok_is_signed_in() {
  local grok_bin="$1"
  local json
  json="$("$grok_bin" whoami --format json 2>/dev/null || true)"
  printf '%s' "$json" | grep -Eq '"isAuthenticated"[[:space:]]*:[[:space:]]*true'
}

session_is_running() {
  tmux has-session -t "$SESSION_NAME" 2>/dev/null
}

start_session() {
  local grok_bin="$1"
  # A detached tmux session gives grok a real terminal. --fullscreen keeps the
  # UI that Remote Control expects, even though nobody is attached.
  tmux new-session -d -x 120 -y 40 -s "$SESSION_NAME" -c "$WORKDIR" \
    "exec $(printf '%q' "$grok_bin") --fullscreen --cwd $(printf '%q' "$WORKDIR")"
}

grok_bin="$(find_grok || true)"
if [[ -z "$grok_bin" ]]; then
  log 'grok is not installed; not starting a Remote Control session'
  exit 0
fi

major_version="$(grok_major_version "$grok_bin" || true)"
if [[ -z "$major_version" || "$major_version" -lt 2 ]]; then
  log "grok 2.0 or later is required for Remote Control; found: $("$grok_bin" --version 2>/dev/null || printf 'unknown')"
  exit 0
fi

if ! command -v tmux >/dev/null 2>&1; then
  log 'tmux is required to keep the hidden Grok session running'
  exit 0
fi

# Stay alive after login so a later grok login, or a crashed Grok UI, can
# recover without waiting for the next reboot. Missing grok or tmux exits
# above: those need setup to run again, not a tight restart loop.
while true; do
  if ! grok_is_signed_in "$grok_bin"; then
    log 'CLI is not signed in; waiting for grok login'
    sleep "$RETRY_SECONDS"
    continue
  fi

  if session_is_running; then
    sleep "$RETRY_SECONDS"
    continue
  fi

  log "starting hidden session $SESSION_NAME in $WORKDIR"
  if start_session "$grok_bin"; then
    log "session $SESSION_NAME is running"
  else
    log "could not start session $SESSION_NAME"
  fi
  sleep "$RETRY_SECONDS"
done
