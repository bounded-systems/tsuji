#!/bin/sh
# TSUJI_ROUTE=<route> route.sh <url> | --activate: opens one link where tsuji decided. tsuji runs this from its bundle
# (Contents/Resources) for every http/https link and .html file handed to it, and once with --activate when it is reopened with no
# link. Where a link goes is decided by the Rust core (core/, `tsuji route <url>` prints it); this script only opens it:
#   app       an installed Chrome app (app_id) window in the debug Chrome (reuse an open one, else launch the app)
#   debug     the debug Chrome (DevTools on a random localhost port)
#   safari    Safari (it picks its own profile)
#   everyday  the everyday Chrome, full accessibility on, no DevTools port
#
# It never brings a window forward itself (that would need Apple Events and an Automation grant). Instead it prints
#   front <pid>
# on stdout, and tsuji raises that process in-process with NSRunningApplication.activate. Every other line goes to stderr.
#
# It reads these keys of the config file the core reads, ${TSUJI_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/tsuji/config} (read,
# never sourced; other keys and # comments are ignored):
#   state_dir         where the Chrome profiles live                  (default ~/.local/state/tsuji)
#   debug_profile     the debug Chrome's profile dir in state_dir     (default chrome-profile-debug)
#   everyday_profile  the everyday Chrome's profile dir in state_dir  (default chrome-profile)
#   app_host, app_id  the host opened as an installed Chrome app
# AX_PROFILE picks another Chrome profile dir.
set -e
url="${1:-chrome://newtab/}"
here=$(cd "$(dirname "$0")" && pwd)

state_dir="$HOME/.local/state/tsuji" debug_profile=chrome-profile-debug everyday_profile=chrome-profile
app_host="" app_id=""
front() { echo "front $1"; }
conf="${TSUJI_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/tsuji/config}"
if [ -r "$conf" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in '#'*|*=*) ;; *) continue ;; esac
    k="${line%%=*}" v="${line#*=}"
    case "$k" in
      state_dir) state_dir="$v" ;;
      debug_profile) debug_profile="$v" ;;
      everyday_profile) everyday_profile="$v" ;;
      app_host) app_host="$v" ;;
      app_id) app_id="$v" ;;
    esac
  done < "$conf"
fi
case "$state_dir" in \~/*) state_dir="$HOME/${state_dir#\~/}" ;; esac

route="${TSUJI_ROUTE:-}"
case "$route" in
  app|debug|safari|everyday) ;;
  *) echo "route.sh opens what tsuji decided (TSUJI_ROUTE=app|debug|safari|everyday); run tsuji --route <url>" >&2; exit 2 ;;
esac

if [ "$route" = safari ]; then
  # Which Safari profile gets it is Safari's own choice: nothing outside Apple Events names a profile.
  if [ "$url" = --activate ]; then open -a Safari; else open -a Safari "$url"; fi
  pid=$(pgrep -x Safari | head -1 || true)
  [ -z "$pid" ] || front "$pid"
  echo "Safari has it (Safari picks the profile)" >&2; exit 0
fi

dprof="$state_dir/$debug_profile"
# The browser process only: its helpers (renderer, GPU, …) carry the same --user-data-dir, and the lowest pid is often a helper.
browser_pid() { pgrep -f -- "MacOS/Google Chrome --user-data-dir=$1( |$)" | head -1 || true; }
devtools_port() { lsof -nP -a -p "$1" -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1{split($9,a,":"); print a[2]; exit}'; }

if [ "$route" = app ]; then
  # Reuse an open app window first (navigate it, bring it forward) so links don't stack windows; launch only when none is open.
  # `open -a <App>.app <url>` opens a tab; --app-id with --app-launch-url-for-shortcuts-menu-item opens the app window.
  dpid=$(browser_pid "$dprof")
  dport=""; [ -z "$dpid" ] || dport=$(devtools_port "$dpid")
  bun="${TSUJI_BUN:-$HOME/.nix-profile/bin/bun}"
  if [ -n "$dport" ] && [ -x "$bun" ] && "$bun" "$here/app-reuse.ts" "$dport" "$url" "$app_host"; then front "$dpid"; exit 0; fi
  exec open -na "Google Chrome" --args --user-data-dir="$dprof" --app-id="$app_id" --app-launch-url-for-shortcuts-menu-item="$url"
fi

if [ "$route" = debug ]; then profile="${AX_PROFILE:-$dprof}"; else profile="${AX_PROFILE:-$state_dir/$everyday_profile}"; fi
mkdir -p "$profile"
pid=$(browser_pid "$profile")
if [ "$url" = "--activate" ] && [ -n "$pid" ]; then front "$pid"; exit 0; fi
[ "$url" = "--activate" ] && url="chrome://newtab/"

if [ "$route" = everyday ]; then
  # Running: a launch naming this profile hands the url to that Chrome and exits (`open -a` could pick the debug one).
  if [ -n "$pid" ]; then
    open -na "Google Chrome" --args --user-data-dir="$profile" "$url"
    front "$pid"; echo "everyday Chrome (pid $pid) has it" >&2; exit 0
  fi
  # The most permissive accessibility mode from launch: every AXMode bit on, so the real tree is complete at once.
  open -na "Google Chrome" --args --user-data-dir="$profile" --force-renderer-accessibility=complete \
    --no-first-run --no-default-browser-check "$url"
  echo "everyday Chrome started" >&2; exit 0
fi

# Debug Chrome. Already running: open the url as a new tab through its DevTools port (a second `open -na` would hand off to the
# running one, which does not rewrite DevToolsActivePort). The port is re-derived from the process if the file is gone.
if [ -n "$pid" ]; then
  port=$(devtools_port "$pid")
  if [ -n "$port" ]; then
    [ -s "$profile/DevToolsActivePort" ] || printf '%s\n/devtools/browser\n' "$port" > "$profile/DevToolsActivePort"
    if curl -s -m 5 -X PUT "http://127.0.0.1:$port/json/new?$url" >/dev/null; then
      front "$pid"; echo "debug Chrome on port $port has it" >&2; exit 0
    fi
  fi
fi
rm -f "$profile/DevToolsActivePort"   # a stale one would point at a dead port
open -na "Google Chrome" --args --user-data-dir="$profile" --remote-debugging-port=0 \
  --force-renderer-accessibility=complete --no-first-run --no-default-browser-check "$url"
i=0; while [ ! -s "$profile/DevToolsActivePort" ] && [ $i -lt 100 ]; do i=$((i+1)); sleep 0.1; done
if [ -s "$profile/DevToolsActivePort" ]; then
  echo "debug Chrome up on port $(head -1 "$profile/DevToolsActivePort")" >&2
else
  echo "debug Chrome did not report a port" >&2; exit 1
fi
