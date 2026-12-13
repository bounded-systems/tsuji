#!/bin/sh
# route-table.sh [route.sh]: every row is a link and the route it must take. Runs route.sh with TSUJI_DRY=1, so nothing launches;
# runs anywhere with a POSIX sh (the flake runs it on Linux in CI). The hosts are placeholders, read from fixture configs.
set -u
route="${1:-$(dirname "$0")/../app/route.sh}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
none="$tmp/none"   # no such file: every key at its default
cat > "$tmp/config" <<'CONF'
# a fixture: one tailnet as debug hosts, one host as an installed app
debug_hosts=*.example.ts.net *.internal.test
app_host=app.example.ts.net
app_id=abcdefghijklmnopabcdefghijklmnop
not_a_key=ignored
CONF
printf 'debug_hosts=*.example.ts.net\napp_host=app.example.ts.net\n' > "$tmp/no-id"
fail=0
check() { # <want> <config> <url> [VAR=value ...]
  want=$1 conf=$2 url=$3; shift 3
  got=$(env -u AX_DEBUG -u AX_PROFILE -u TSUJI_EVERYDAY "$@" TSUJI_CONFIG="$conf" TSUJI_DRY=1 sh "$route" "$url" | cut -d' ' -f1)
  if [ "$got" = "$want" ]; then echo "ok   $want  $url ${conf##*/} $*"; else echo "FAIL $url ${conf##*/} $*: want $want, got $got"; fail=1; fi
}
c="$tmp/config"
check everyday  "$c" https://example.com/
check everyday  "$c" http://localhost.example.com/
check everyday  "$c" http://localhost@example.com/
check everyday  "$c" https://evil.com/?u=127.0.0.1
check everyday  "$c" https://example.ts.net.evil.com/
check everyday  "$c" https://other.ts.net/
check everyday  "$c" chrome://newtab/
check everyday  "$c" --activate
check debug     "$c" http://localhost:3000/x
check debug     "$c" http://localhost
check debug     "$c" http://127.0.0.1:8080/
check debug     "$c" 'http://[::1]:5173/'
check debug     "$c" https://clax.localhost/
check debug     "$c" https://user@git.example.ts.net/pr/1
check debug     "$c" https://box.example.ts.net:8443/
check debug     "$c" http://svc.internal.test/
check app       "$c" https://app.example.ts.net/now
check app       "$c" https://app.example.ts.net
check debug     "$tmp/no-id" https://app.example.ts.net/now
check everyday  "$c" http://localhost:3000/ AX_DEBUG=0
check debug     "$c" https://example.com/ AX_DEBUG=1
# everyday=safari: public links and --activate go to Safari; chrome://, debug and app stay Chrome.
printf 'debug_hosts=*.example.ts.net\napp_host=app.example.ts.net\napp_id=x\neveryday=safari\n' > "$tmp/safari"
s="$tmp/safari"
check safari    "$s" https://example.com/
check safari    "$s" http://localhost.example.com/
check safari    "$s" --activate
check everyday  "$s" chrome://newtab/
check debug     "$s" http://localhost:3000/
check debug     "$s" https://box.example.ts.net/
check app       "$s" https://app.example.ts.net/now
check safari    "$s" http://localhost:3000/ AX_DEBUG=0
check everyday  "$s" https://example.com/ AX_PROFILE=/tmp/p
check everyday  "$s" https://example.com/ TSUJI_EVERYDAY=chrome
check safari    "$c" https://example.com/ TSUJI_EVERYDAY=safari
# chrome_hosts: those hosts go to the person's own Chrome, work_hosts in the work profile, the rest personal; Safari keeps the rest.
cat > "$tmp/chrome" <<'CONF'
debug_hosts=*.example.ts.net
app_host=app.example.ts.net
app_id=x
everyday=safari
chrome_hosts=ext.example.com *.example.dev docs.example.org
work_hosts=*.example.dev
chrome_work_profile=Default
chrome_personal_profile=Profile 2
CONF
h="$tmp/chrome"
check chrome-personal "$h" https://ext.example.com/a
check chrome-personal "$h" https://docs.example.org:8443/
check chrome-work     "$h" https://mail.example.dev/inbox
check chrome-work     "$h" https://user@mail.example.dev/
check safari          "$h" https://example.dev.evil.com/
check safari          "$h" https://other.example.com/
check safari          "$h" --activate
check debug           "$h" https://box.example.ts.net/
check app             "$h" https://app.example.ts.net/now
check everyday        "$h" https://ext.example.com/a AX_PROFILE=/tmp/p
check debug           "$h" https://ext.example.com/a AX_DEBUG=1
check safari          "$s" https://mail.example.dev/
# No config: loopback and *.localhost are debug, everything else everyday, no app route.
check debug     "$none" http://localhost:3000/
check everyday  "$none" https://box.example.ts.net/
check everyday  "$none" https://app.example.ts.net/now
exit $fail
