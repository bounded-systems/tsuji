# tsuji (`systems.bounded.tsuji`)

辻 (tsuji, /tsɯdʑi/, two morae tsu-ji, "crossroads"): a macOS http/https handler. macOS hands it every web link and `.html` file;
it sends each to the right browser and brings that browser forward.

- **Core** (`core/`, Rust): decides where a link goes, by its real host, and launches nothing. `tsuji route <url>` prints
  `<route> <url>`; `tests/route-table.sh` holds the table it must keep. The app links it in through uniffi.
  - `app_host` → an installed Chrome app's window (`app_id`) in the debug Chrome.
  - loopback, `*.localhost`, and each `debug_hosts` pattern → the debug Chrome (DevTools on a random localhost port).
  - everything else → Safari (which picks its own profile); only `chrome://` urls and `.html` files go to the everyday
    Chrome. With `everyday=chrome`, every public link goes to the everyday Chrome instead, full accessibility on, no DevTools port.
- **Opener** (`app/route.sh`, bundled in `Contents/Resources`): opens the link where the core said (`TSUJI_ROUTE`); an open app
  window is reused through DevTools by `app-reuse.ts`.
- **App** (`app/tsuji.swift`): no Dock icon, stays running. It asks the core, runs the opener and raises whatever pid it prints as
  `front <pid>`, with `NSRunningApplication.activate`. No Apple Events, no Automation grant.
- **Log**: `~/Library/Logs/tsuji-routes.log`, readable by its owner only. A line holds a link's scheme and host and the browser that
  took it, never its user, port, path, query or fragment. The host is kept as it is and can itself be private: an internal name, or
  a customer's name in a subdomain. At 1 MiB the file becomes `tsuji-routes.1.log`, replacing the one before.
  Earlier versions wrote `tsuji.log`; tsuji no longer writes or changes that file.

**It holds no TCC grant.** It needs none.

## Config

Your hosts and profiles live outside the bundle, in `~/.config/tsuji/config` (or `$XDG_CONFIG_HOME/tsuji/config`, or
`$TSUJI_CONFIG`). It is read on every link, so changing it needs no rebuild. It holds `key=value` lines, read and never sourced;
`#` comments and unknown keys are ignored. With no file, loopback and `*.localhost` go to the debug Chrome and everything else to
Safari.

    state_dir=~/.local/state/tsuji
    debug_profile=chrome-profile-debug
    everyday_profile=chrome-profile
    debug_hosts=*.example.ts.net *.internal.test
    app_host=app.example.ts.net
    app_id=abcdefghijklmnopabcdefghijklmnop
    everyday=safari

`state_dir` holds the Chrome profiles. The app route is off unless `app_host` and `app_id` are both set. `AX_DEBUG=1` forces
the debug Chrome. `AX_DEBUG=0` sends debug hosts where public links go. `AX_PROFILE` picks another Chrome profile dir, and public
links then go to Chrome. The app host ignores both variables. `tsuji route <url>` prints the route without launching anything.

## Build, test

    nix flake check                       # route table, core tests, clippy, shellcheck (Linux too); the app bundle on macOS
    nix run .#tsuji-core -- route <url>   # where the core sends a link, nothing launched
    sh app/build-app.sh                   # dry run: what --apply would do
    sh app/build-app.sh --apply           # ~/Applications/Tsuji.app, ad hoc signed, registered

Merging a change installs nothing. Tsuji stays running, so quit and reopen Tsuji after installing: until then the old version runs.

Making it the default browser is one more step, and macOS confirms it with its own prompt:

    ~/Applications/Tsuji.app/Contents/MacOS/tsuji --make-default

`tsuji --route <url>` runs the route once from a shell, as a click would.

CI runs `nix flake check` on a self-hosted Linux runner and evaluates the macOS package.
