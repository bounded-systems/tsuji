#!/bin/sh
# route-table.sh <command...>: every row is a link and the route the Rust core must give it. Runs the command (`tsuji route`,
# which launches nothing) with each url appended and reads the first word it prints; runs anywhere with a POSIX sh (the flake
# runs it on Linux in CI). The hosts are placeholders, read from fixture configs.
set -u
[ $# -gt 0 ] || { echo "usage: route-table.sh <command...>, e.g. route-table.sh tsuji route" >&2; exit 2; }
run="$*"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
none="$tmp/none"   # no such file: every key at its default
cat > "$tmp/config" <<'CONF'
# a fixture: one tailnet as debug hosts, one host as an installed app
debug_hosts=*.example.ts.net *.internal.test
app_host=app.example.ts.net
app_id=abcdefghijklmnopabcdefghijklmnop
everyday=chrome
not_a_key=ignored
CONF
printf 'debug_hosts=*.example.ts.net\napp_host=app.example.ts.net\neveryday=chrome\n' > "$tmp/no-id"
fail=0
check() { # <want> <config> <url> [VAR=value ...]
  want=$1 conf=$2 url=$3; shift 3
  # shellcheck disable=SC2086 # $run is a command and its arguments, split on purpose
  got=$(env -u AX_DEBUG -u AX_PROFILE -u TSUJI_EVERYDAY "$@" TSUJI_CONFIG="$conf" $run "$url" | cut -d' ' -f1)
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
# No config: loopback and *.localhost are debug, everything else Safari (the default), no app route.
check debug     "$none" http://localhost:3000/
check safari    "$none" https://box.example.ts.net/
check safari    "$none" https://app.example.ts.net/now
check everyday  "$none" https://example.com/ TSUJI_EVERYDAY=chrome
# The host is matched exactly as written: upper case and a trailing dot are not loopback, a backslash ends the host, and the
# app host with a port is not the app.
check safari    "$none" http://LOCALHOST/
check safari    "$none" http://localhost./
check safari    "$none" 'https://a.test\@localhost/'
check debug     "$c" https://app.example.ts.net:8443/
# Bytes that are not UTF-8, in the config or in an unrelated variable, change nothing else.
printf '# \377\neveryday=chrome\n' > "$tmp/bytes"
check everyday  "$tmp/bytes" https://example.com/
check safari    "$none" https://example.com/ "OTHER=$(printf '\377')"
exit $fail
