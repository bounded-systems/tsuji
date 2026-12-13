#!/bin/sh
# route.sh <url> | --activate: where one link goes. tsuji runs this from its bundle (Contents/Resources) for every http/https link
# and .html file handed to it, and once with --activate when it is reopened with no link.
#
# It never brings a window forward itself (that would need Apple Events and an Automation grant). Instead it prints
#   front <pid>
# on stdout, and tsuji raises that process in-process with NSRunningApplication.activate. Every other line goes to stderr. Run by
# hand, nothing raises the window; the link still opens.
#
# Chosen on the link's actual host (so http://localhost.example.com or http://localhost@example.com stay public):
#   app       app_host: an installed Chrome app (app_id) window in the debug Chrome (reuse an open one, else launch the app)
#   debug     loopback, *.localhost, and every debug_hosts pattern: the debug Chrome (DevTools on a random localhost port)
#   chrome-work, chrome-personal
#             every chrome_hosts pattern (sites an extension ties to Chrome): the person's own Chrome (its default user data dir),
#             in the profile named by chrome_work_profile when the host also matches a work_hosts pattern, else chrome_personal_profile
#   safari    with everyday=safari, every other http/https link and --activate: Safari (it picks its own profile)
#   everyday  everything else (and chrome:// urls): the everyday Chrome, full accessibility on, no DevTools port
#
# Settings come from a key=value file, ${TSUJI_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/tsuji/config}. It is read, never sourced;
# unknown keys and # comments are ignored, and with no file every key has its default:
#   state_dir         where the Chrome profiles live                  (default ~/.local/state/tsuji)
#   debug_profile     the debug Chrome's profile dir in state_dir     (default chrome-profile-debug)
#   everyday_profile  the everyday Chrome's profile dir in state_dir  (default chrome-profile)
#   debug_hosts       more host patterns for the debug Chrome, space-separated shell globs, e.g. *.example.ts.net (default none)
#   app_host, app_id  one host opened as an installed Chrome app; the app route is off unless both are set
#   everyday          chrome or safari: who takes public links                     (default chrome; TSUJI_EVERYDAY overrides)
#   chrome_hosts      host patterns for the person's own Chrome, space-separated shell globs                  (default none)
#   work_hosts        host patterns that are work: in Chrome they get chrome_work_profile                    (default none)
#   chrome_work_profile, chrome_personal_profile
#                     Chrome profile directory names, as in Local State's profile.info_cache, e.g. Default, Profile 2
#                     (default Default for both; set both to split work from personal)
# AX_DEBUG=1 forces debug, AX_DEBUG=0 forces the public route, AX_PROFILE picks another Chrome profile dir (and so Chrome).
# TSUJI_DRY=1 prints "<route> <url>" and touches nothing (the tests use it).
set -e
url="${1:-chrome://newtab/}"
here=$(cd "$(dirname "$0")" && pwd)

state_dir="$HOME/.local/state/tsuji" debug_profile=chrome-profile-debug everyday_profile=chrome-profile
debug_hosts="" app_host="" app_id="" everyday=chrome
chrome_hosts="" work_hosts="" chrome_work_profile=Default chrome_personal_profile=Default
front() { echo "front $1"; }
# host_in PATTERNS: is $host (with or without a port) one of the space-separated shell globs?
host_in() {
  set -f
  for p in $1; do
    # shellcheck disable=SC2254 # the pattern is meant to glob
    case "$host" in $p|$p:*) set +f; return 0 ;; esac
  done
  set +f; return 1
}
conf="${TSUJI_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/tsuji/config}"
if [ -r "$conf" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in '#'*|*=*) ;; *) continue ;; esac
    k="${line%%=*}" v="${line#*=}"
    case "$k" in
      state_dir) state_dir="$v" ;;
      debug_profile) debug_profile="$v" ;;
      everyday_profile) everyday_profile="$v" ;;
      debug_hosts) debug_hosts="$v" ;;
      app_host) app_host="$v" ;;
      app_id) app_id="$v" ;;
      everyday) everyday="$v" ;;
      chrome_hosts) chrome_hosts="$v" ;;
      work_hosts) work_hosts="$v" ;;
      chrome_work_profile) chrome_work_profile="$v" ;;
      chrome_personal_profile) chrome_personal_profile="$v" ;;
    esac
  done < "$conf"
fi
case "$state_dir" in \~/*) state_dir="$HOME/${state_dir#\~/}" ;; esac

host=""
case "$url" in
  http://*|https://*)
    host="${url#*://}"; host="${host%%[/?#\\]*}"; host="${host##*@}"
    debug_host=""
    case "$host" in
      127.0.0.1|127.0.0.1:*|localhost|localhost:*|\[::1\]|\[::1\]:*|*.localhost|*.localhost:*) debug_host=1 ;;
      *) if host_in "$debug_hosts"; then debug_host=1; fi ;;
    esac
    [ -z "$debug_host" ] || [ "${AX_DEBUG:-}" = 0 ] || AX_DEBUG=1 ;;
esac
[ "${AX_DEBUG:-}" = 0 ] && AX_DEBUG=
everyday="${TSUJI_EVERYDAY:-$everyday}"
if [ -n "$app_id" ] && [ -n "$app_host" ] && [ "$host" = "$app_host" ]; then route=app
elif [ -n "${AX_DEBUG:-}" ]; then route=debug
elif [ -n "$host" ] && [ -z "${AX_PROFILE:-}" ] && host_in "$chrome_hosts"; then
  if host_in "$work_hosts"; then route=chrome-work; else route=chrome-personal; fi
elif [ "$everyday" != safari ] || [ -n "${AX_PROFILE:-}" ]; then route=everyday
else
  case "$url" in http://*|https://*|--activate) route=safari ;; *) route=everyday ;; esac
fi
if [ -n "${TSUJI_DRY:-}" ]; then echo "$route $url"; exit 0; fi

if [ "$route" = safari ]; then
  # Which Safari profile gets it is Safari's own choice: nothing outside Apple Events names a profile.
  if [ "$url" = --activate ]; then open -a Safari; else open -a Safari "$url"; fi
  pid=$(pgrep -x Safari | head -1 || true)
  [ -z "$pid" ] || front "$pid"
  echo "Safari has it (Safari picks the profile)" >&2; exit 0
fi

if [ "$route" = chrome-work ] || [ "$route" = chrome-personal ]; then
  # The person's own Chrome: no --user-data-dir, so its default one. Running, it takes the url in the named profile's window
  # (opening one if that profile has none); not running, it starts in that profile. Signing in and sync stay the person's.
  if [ "$route" = chrome-work ]; then prof="$chrome_work_profile"; else prof="$chrome_personal_profile"; fi
  open -na "Google Chrome" --args --profile-directory="$prof" "$url"
  echo "Chrome profile $prof has it" >&2; exit 0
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
