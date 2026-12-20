# Tsuji design

Tsuji decides where a link opens. This note records the decisions made on 2026-12-20 and the order of the PRs that build them. It changes no code.

## Decision: Rust core, native Swift shell on each platform

- The routing rules and everything "smart" live in one Rust core crate (`tsuji-core`), with a small CLI: `tsuji route <url>` prints the decision, so the router is testable without an app.
- Each platform gets a thin native shell in Swift that only receives a URL (macOS: the get-URL Apple Event; iOS: see below) and hands it to the core.
- The core is exposed to Swift with uniffi, built as an XCFramework for macOS and iOS. Reason: Bobby wants the router smart and on iOS too, and Swift is the only first-class way to ship an iOS target.
- This supersedes the Rust-only objc2 handler in PR #5. That PR's `route.rs` and nix/crane build carry over into the core crate. The spike on objc2 Apple Event reliability is no longer needed to choose.

## What "smart" means in the first cut (kept small)

Route by context, not only by host. Inputs, in order of cost:

1. Host rules (today's `route.sh` table).
2. Identity: which of work or personal the link belongs to, so it opens in the matching browser profile.
3. Installed app: open as a universal link when an app claims the URL.
4. Learned overrides: a correction ("that should have opened in X") is stored and wins next time.

Deferred to later: Focus mode as an input.

The first cut ships 1 and 4 in the core; 2 and 3 come with facto and the macOS shell.

## facto

Concerns: who (which identity), did (each open is recorded).

- Context: the core asks facto what a URL is (PR, repo, person, service), which identity owns it, and whether a facto page exists (idem.is ids). The answers feed the route.
- Capture of the link: each URL is an Entity whose id is derived from the normalized URL (never minted), so one link is one node.
- Capture of the open: each open is an Activity, performedBy Bobby, used the URL Entity, with the routing decision as its outcome (PROV). Corrections become the learned overrides.
- Never block: a local cache and a short timeout. If facto is slow or down, local rules decide, so a link never waits.
- Graph: personal browsing goes only to Bobby's personal facto graph. Write access to a graph that needs a new grant is Bobby's step, one row.
- iOS reaches facto over the tailnet HTTPS endpoint and skips it quietly when off the tailnet.

### Redaction (applies before anything is stored)

- Strip tracking parameters (`utm_*`, `fbclid`, `gclid`, and similar).
- Never capture a query string or fragment that carries a credential: `token`, `access_token`, `code`, `state`, `key`, `secret`, `password`, `sig`, `session`, OAuth callbacks.
- Auth hosts are on a denylist and are routed but not captured at all (identity providers, password managers, sign-in and magic-link pages).
- Capture the path only for hosts on an allowlist when in doubt; the default for an unknown host is host and path without query.

## iOS

An iOS app becomes the default browser only with Apple's `com.apple.developer.web-browser` entitlement, which requires being a real browser. Tsuji is a router, so it probably does not qualify. To check before building:

- Does Apple grant the entitlement to a router with no rendering engine? Likely not.
- Fallbacks that need no entitlement: a Share extension, a Safari web extension, a Shortcuts action. A Share extension doubles as the iOS route.

Applying for the entitlement or setting up App Store or TestFlight is Bobby's step: one row on his page.

## Share sheet and clipboard

Asked for as "a clipboard and share sheet equivalent":

- Share sheet: a share target routed by the same core. macOS: a Share extension or `NSSharingService`. iOS: a Share extension.
- Clipboard on macOS: poll `NSPasteboard.changeCount` (there is no change notification). Newer macOS prompts when an app reads the pasteboard programmatically.
- Clipboard on iOS: no background reads. It runs only when invoked.
- Capture: the redaction and personal-graph-only rules above apply. Copied text can be a secret, so nothing is captured unless the item is a URL.

## PR order

Each is small and separate, through cake, no force pushes.

1. This note.
2. `tsuji-core`: routing rules, config, tests, `tsuji route <url>` CLI, nix/crane build, reusing PR #5's `route.rs`. Replaces `tests/route-table.sh` with core tests.
3. macOS shell in Swift moved onto the core via uniffi (replaces the handler in PR #5).
4. facto: context lookup, capture, redaction, cache and timeout.
5. Share sheet and clipboard on macOS.
6. iOS: entitlement check, then Share extension, after the facto piece.

Signing goes through hanko.

## Open

- `route.sh` stays shell until PR 2 replaces it; PR #3 (Safari as the everyday default) is independent and merges first.
- Which facto graph and edge types hold URL Entities: to be read from the facto MCP before PR 4.
