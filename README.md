# tsuji (`systems.bounded.tsuji`)

辻 (tsuji, /tsɯdʑi/, two morae tsu-ji, "crossroads"): a macOS http/https handler. macOS hands it every web link and `.html` file;
it sends each to the right Chrome and brings that Chrome forward.

- **Route** (`app/route.sh`, bundled in `Contents/Resources`): picks the Chrome by the link's real host.
  - `app_host` → an installed Chrome app's window (`app_id`) in the debug Chrome; an open one is reused through DevTools by `app-reuse.ts`.
  - loopback, `*.localhost`, and each `debug_hosts` pattern → the debug Chrome (DevTools on a random localhost port).
  - everything else → the everyday Chrome, full accessibility on, no DevTools port; or, with `everyday=safari`, every public
    link goes to Safari (which picks its own profile) and only `chrome://` urls stay in Chrome.
- **App** (`src/`, Rust on objc2): no Dock icon, stays running. It runs the route and raises whatever pid the route prints as
  `front <pid>`, with `NSRunningApplication.activate`. No Apple Events, no Automation grant. Logs go to `~/Library/Logs/tsuji.log`.

**It holds no TCC grant.** It needs none.

## Config

Your hosts and profiles live outside the bundle, in `~/.config/tsuji/config` (or `$XDG_CONFIG_HOME/tsuji/config`, or
`$TSUJI_CONFIG`). It is read on every link, so changing it needs no rebuild. It holds `key=value` lines, read and never sourced;
`#` comments and unknown keys are ignored. With no file, loopback and `*.localhost` go to the debug Chrome and everything else to
the everyday one.

    state_dir=~/.local/state/tsuji
    debug_profile=chrome-profile-debug
    everyday_profile=chrome-profile
    debug_hosts=*.example.ts.net *.internal.test
    app_host=app.example.ts.net
    app_id=abcdefghijklmnopabcdefghijklmnop
    everyday=chrome

`state_dir` holds the Chrome profiles. The app route is off unless `app_host` and `app_id` are both set. `AX_DEBUG=1` or
`AX_DEBUG=0` forces the debug or everyday Chrome, `AX_PROFILE` picks another profile dir, and `TSUJI_DRY=1` prints the route
without launching anything.

## Build, test

    nix flake check                       # route table + shellcheck (Linux too); the app bundle on macOS
    sh tests/route-table.sh               # the route table alone, nothing launched
    sh app/build-app.sh                   # dry run: what --apply would do
    sh app/build-app.sh --apply           # ~/Applications/Tsuji.app, ad hoc signed, registered

Making it the default browser is one more step, and macOS confirms it with its own prompt:

    ~/Applications/Tsuji.app/Contents/MacOS/tsuji --make-default

`tsuji --route <url>` runs the route once from a shell, as a click would.

CI runs `nix flake check` on a self-hosted Linux runner and evaluates the macOS package.
