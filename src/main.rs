// tsuji (辻, "crossroads"): an http/https handler. macOS hands it every web link (and .html file); it asks its bundled
// route.sh which app takes it, and brings that app forward.
//
// Raising a window is NSRunningApplication.activate, the same call bs-helpers' bs-front makes: no Apple Events, no Automation grant
// (a route through System Events would need one). route.sh prints "front <pid>" on stdout for that; its other output,
// and any failure, goes to ~/Library/Logs/tsuji.log.
//
//   tsuji                 the app (LSUIElement: no Dock icon, no menu); stays running so later links skip a launch
//   tsuji --make-default  asks macOS to make tsuji the http, https and public.html handler. macOS confirms a new default browser
//                         with its own prompt, which only the person at the Mac can answer. Then it prints the handler LaunchServices
//                         reads back for each (waiting up to 60 s for the prompt) and exits 0 only when all three are tsuji.
//   tsuji --route <url>   runs the route once from the command line (what a link would do), then exits

mod route;

#[cfg(target_os = "macos")]
mod mac;

#[cfg(target_os = "macos")]
fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() >= 2 && args[1] == "--make-default" {
        std::process::exit(mac::make_default());
    }
    if args.len() == 3 && args[1] == "--route" {
        std::process::exit(mac::route_once(&args[2]));
    }
    mac::run_app()
}

#[cfg(not(target_os = "macos"))]
fn main() {
    eprintln!("tsuji is a macOS app; only its route table tests run elsewhere");
    std::process::exit(1);
}
