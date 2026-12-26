#!/bin/sh
# route-log.sh: every row is a link, a route and the one line route.sh must give tsuji to log. The links are made up and carry
# FAKETOKEN wherever a secret could be. The programs route.sh runs are stand-ins that repeat all their arguments on stdout and
# stderr, as a failing one may. Launches nothing; runs anywhere with a POSIX sh (the flake runs it on Linux in CI).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/open" <<'SH'
#!/bin/sh
echo "$*"; echo "Unable to open $*" >&2
[ -z "${OPEN_FAILS:-}" ] || exit 1
for a in "$@"; do
  case "$a" in --user-data-dir=*/debug) [ -n "${NO_PORT:-}" ] || echo 9222 > "${a#*=}/DevToolsActivePort" ;; esac
done
SH
cat > "$tmp/bin/pgrep" <<'SH'
#!/bin/sh
echo "pgrep $*" >&2
[ -z "${RUNNING:-}" ] || echo 4242
SH
cat > "$tmp/bin/lsof" <<'SH'
#!/bin/sh
printf 'COMMAND PID USER FD TYPE DEVICE SIZE NODE NAME\nc 4242 u 1u IPv4 0 0 TCP 127.0.0.1:9333\n'
SH
cat > "$tmp/bin/curl" <<'SH'
#!/bin/sh
echo "$*"; echo "curl: $*" >&2
SH
cp "$tmp/bin/curl" "$tmp/bin/bun"
printf '#!/bin/sh\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin/open" "$tmp/bin/pgrep" "$tmp/bin/lsof" "$tmp/bin/curl" "$tmp/bin/bun" "$tmp/bin/sleep"
printf 'state_dir=%s/state\ndebug_profile=debug\neveryday_profile=everyday\napp_host=app.test\napp_id=x\n' "$tmp" > "$tmp/config"

fail=0
check() { # <route> <url> <wanted log> <wanted stdout> [VAR=value ...]
  route=$1 url=$2 want=$3 front=$4; shift 4
  env -u AX_PROFILE PATH="$tmp/bin:$PATH" TSUJI_BUN="$tmp/bin/bun" TSUJI_CONFIG="$tmp/config" TSUJI_ROUTE="$route" "$@" \
    sh "$root/app/route.sh" "$url" > "$tmp/out" 2> "$tmp/err"
  if [ "$(cat "$tmp/err")" = "$want" ] && [ "$(cat "$tmp/out")" = "$front" ]; then echo "ok   $route $url $*"
  else echo "FAIL $route $url $*: want [$want] [$front], got [$(cat "$tmp/err")] [$(cat "$tmp/out")]"; fail=1; fi
}
saf="Safari has it (Safari picks the profile)"
# Every route, opened and failed.
u='https://me:FAKETOKEN@a.example.test:8443/FAKETOKEN?t=FAKETOKEN#FAKETOKEN' w=https://a.example.test
check safari   "$u" "$w: $saf" ""
check safari   "$u" "$w: $saf" "front 4242" RUNNING=1
check safari   "$u" "$w: route safari failed, status 1" "" OPEN_FAILS=1
check everyday "$u" "$w: everyday Chrome started" ""
check everyday "$u" "$w: everyday Chrome (pid 4242) has it" "front 4242" RUNNING=1
check everyday "$u" "$w: route everyday failed, status 1" "" OPEN_FAILS=1
check debug    "$u" "$w: debug Chrome up on port 9222" ""
check debug    "$u" "$w: debug Chrome on port 9333 has it" "front 4242" RUNNING=1
check debug    "$u" "$w: route debug failed, status 1" "" OPEN_FAILS=1
check debug    "$u" "$w: debug Chrome did not report a port
$w: route debug failed, status 1" "" NO_PORT=1
check app      "$u" "$w: app window started in debug Chrome" ""
check app      "$u" "$w: app window in debug Chrome (pid 4242) has it" "front 4242" RUNNING=1
check app      "$u" "$w: route app failed, status 1" "" OPEN_FAILS=1
# Every form of link.
check safari 'http://a.test' "http://a.test: $saf" ""
check safari 'https://a.test?next=https://b.test/FAKETOKEN' "https://a.test: $saf" ""
check safari 'https://a.test#FAKETOKEN@b.test' "https://a.test: $saf" ""
check safari 'https://FAKETOKEN@x@a.test/' "https://a.test: $saf" ""
check safari 'https://a.test\FAKETOKEN@b.test/' "https://a.test: $saf" ""
check safari 'http://[::1]:5173/FAKETOKEN' "http://[::1]: $saf" ""
check safari 'http://[FAKETOKEN]/' "http link, no plain host: $saf" ""
check safari 'https:///FAKETOKEN' "https link, no plain host: $saf" ""
check safari 'https://?t=FAKETOKEN' "https link, no plain host: $saf" ""
check safari 'https://me:FAKETOKEN@/' "https link, no plain host: $saf" ""
check safari 'https://a.test%2FFAKETOKEN/' "https link, no plain host: $saf" ""
check safari 'https://a.test FAKETOKEN' "https link, no plain host: $saf" ""
check safari 'https://a.test
FAKETOKEN' "https link, no plain host: $saf" ""
check safari 'myapp://FAKETOKEN/x?code=FAKETOKEN' "other link: $saf" ""
check safari 'mailto:FAKETOKEN@a.test' "other link: $saf" ""
check safari 'FAKETOKEN' "other link: $saf" ""
check everyday 'chrome://settings/?q=FAKETOKEN' "chrome link: everyday Chrome started" ""
check everyday '/Users/me/FAKETOKEN.html' "file: everyday Chrome started" ""
check everyday 'file:///Users/me/FAKETOKEN.html' "file: everyday Chrome started" ""
check safari --activate "no link: $saf" ""
check nowhere "$u" "$w: route.sh opens what tsuji decided (TSUJI_ROUTE=app|debug|safari|everyday); run tsuji --route <url>
$w: route none failed, status 2" ""

# The app's own lines are read, not run: none may name the link, an unknown output line or a whole error.
# shellcheck disable=SC1003,SC2016 # Swift's \( ), literally
if grep -n 'logLine(.*\\(\(arg\|line\|error\|said\|noise\))' "$root/app/tsuji.swift"; then
  echo "FAIL tsuji.swift logs text that can hold a link"; fail=1
else echo "ok   tsuji.swift logs no link"; fi
exit $fail
