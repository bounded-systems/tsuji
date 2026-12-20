//! The macOS half of tsuji: the app delegate, route.sh, and the LaunchServices default-handler calls.

use std::ffi::c_void;
use std::fs::OpenOptions;
use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Output};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use dispatch2::DispatchQueue;
use objc2::rc::Retained;
use objc2::runtime::ProtocolObject;
use objc2::{define_class, msg_send, MainThreadMarker, MainThreadOnly};
use objc2_app_kit::{
    NSApplication, NSApplicationActivationOptions, NSApplicationActivationPolicy,
    NSApplicationDelegate, NSRunningApplication,
};
use objc2_foundation::{NSArray, NSObject, NSObjectProtocol, NSString, NSURL};

use crate::route::{iso8601, parse_said, Said};

const BUNDLE_ID: &str = "systems.bounded.tsuji";

// ---- the log ----

pub fn log_line(s: &str) {
    let Some(home) = std::env::var_os("HOME") else {
        return;
    };
    let path = PathBuf::from(home).join("Library/Logs/tsuji.log");
    let Ok(mut f) = OpenOptions::new().create(true).append(true).open(path) else {
        return;
    };
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs());
    let _ = writeln!(f, "{} {s}", iso8601(now));
}

// ---- route.sh ----

/// What route.sh did, before any of it is acted on.
struct Ran {
    arg: String,
    result: Result<Output, String>,
}

/// The bundle's Resources/route.sh, found from the running binary: Contents/MacOS/tsuji -> Contents/Resources.
fn find_script() -> Result<PathBuf, String> {
    let exe = std::env::current_exe()
        .and_then(|p| p.canonicalize())
        .map_err(|e| e.to_string())?;
    let contents = exe
        .parent()
        .and_then(|p| p.parent())
        .ok_or_else(|| "no bundle".to_string())?;
    let script = contents.join("Resources/route.sh");
    if script.is_file() {
        Ok(script)
    } else {
        Err(format!("no route.sh in {}", contents.parent().unwrap_or(contents).display()))
    }
}

/// Runs route.sh for one link (any thread). Nothing is raised or logged yet.
fn run_script(arg: String) -> Ran {
    let result = find_script().and_then(|script| {
        Command::new("/bin/sh")
            .arg(&script)
            .arg(&arg)
            .output()
            .map_err(|e| format!("{arg}: could not run route.sh: {e}"))
    });
    Ran { arg, result }
}

/// Raises every pid route.sh named, logs the rest, and returns the exit status (main thread).
fn finish(ran: Ran) -> i32 {
    let out = match ran.result {
        Ok(out) => out,
        Err(e) => {
            log_line(&e);
            return 1;
        }
    };
    let said = String::from_utf8_lossy(&out.stdout);
    for s in parse_said(&said) {
        match s {
            Said::Other(line) => log_line(&format!("route said: {line}")),
            Said::Front(pid) => {
                match NSRunningApplication::runningApplicationWithProcessIdentifier(pid) {
                    None => log_line(&format!("front {pid}: not running")),
                    Some(app) => {
                        if !app.activateWithOptions(
                            NSApplicationActivationOptions::ActivateAllWindows,
                        ) {
                            log_line(&format!("front {pid}: activation refused"));
                        }
                    }
                }
            }
        }
    }
    let noise = String::from_utf8_lossy(&out.stderr);
    let noise = noise.trim();
    if !noise.is_empty() {
        log_line(&format!("{}: {noise}", ran.arg));
    }
    let code = out.status.code().unwrap_or(1);
    if code != 0 {
        log_line(&format!("{}: route exited {code}", ran.arg));
    }
    code
}

/// `tsuji --route <url>`: the route once, on this thread.
pub fn route_once(arg: &str) -> i32 {
    finish(run_script(arg.to_string()))
}

/// A link arrived in the running app: route.sh runs off the main thread, and its result comes back to it to raise windows.
fn route_async(arg: String) {
    std::thread::spawn(move || {
        let ran = run_script(arg);
        DispatchQueue::main().exec_async(move || {
            finish(ran);
        });
    });
}

// ---- the app ----

define_class!(
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "TsujiDelegate"]
    struct Delegate;

    unsafe impl NSObjectProtocol for Delegate {}

    unsafe impl NSApplicationDelegate for Delegate {
        #[unsafe(method(application:openURLs:))]
        fn application_open_urls(&self, _app: &NSApplication, urls: &NSArray<NSURL>) {
            for u in urls.iter() {
                let arg = if u.isFileURL() {
                    u.path()
                } else {
                    u.absoluteString()
                };
                if let Some(arg) = arg {
                    route_async(arg.to_string());
                }
            }
        }

        #[unsafe(method(applicationShouldHandleReopen:hasVisibleWindows:))]
        fn application_should_handle_reopen(&self, _app: &NSApplication, _visible: bool) -> bool {
            route_async("--activate".to_string());
            false
        }
    }
);

impl Delegate {
    fn new(mtm: MainThreadMarker) -> Retained<Self> {
        let this = mtm.alloc::<Self>().set_ivars(());
        unsafe { msg_send![super(this), init] }
    }
}

/// `tsuji`: the app. Never returns.
pub fn run_app() -> ! {
    let mtm = MainThreadMarker::new().expect("tsuji runs on the main thread");
    let app = NSApplication::sharedApplication(mtm);
    app.setActivationPolicy(NSApplicationActivationPolicy::Accessory);
    let delegate = Delegate::new(mtm);
    app.setDelegate(Some(ProtocolObject::from_ref(&*delegate)));
    app.run();
    std::process::exit(0)
}

// ---- --make-default ----

const LS_ROLES_VIEWER: u32 = 0x2;

#[link(name = "CoreServices", kind = "framework")]
extern "C" {
    fn LSSetDefaultHandlerForURLScheme(scheme: *const c_void, handler: *const c_void) -> i32;
    fn LSSetDefaultRoleHandlerForContentType(
        content_type: *const c_void,
        role: u32,
        handler: *const c_void,
    ) -> i32;
    // Both Copy functions return a retained CFString (a toll-free NSString), or null.
    fn LSCopyDefaultHandlerForURLScheme(scheme: *const c_void) -> *mut NSString;
    fn LSCopyDefaultRoleHandlerForContentType(content_type: *const c_void, role: u32) -> *mut NSString;
}

fn cf(s: &NSString) -> *const c_void {
    std::ptr::from_ref(s).cast()
}

fn owned(p: *mut NSString) -> String {
    // SAFETY: a Copy function returns +1, which Retained takes over.
    match unsafe { Retained::from_raw(p) } {
        Some(s) => s.to_string(),
        None => "none".to_string(),
    }
}

/// The handler LaunchServices holds now for http, https and public.html, by bundle id ("none" when it has none).
fn current_handlers() -> Vec<(&'static str, String)> {
    let http = NSString::from_str("http");
    let https = NSString::from_str("https");
    let html = NSString::from_str("public.html");
    unsafe {
        vec![
            ("http", owned(LSCopyDefaultHandlerForURLScheme(cf(&http)))),
            ("https", owned(LSCopyDefaultHandlerForURLScheme(cf(&https)))),
            (
                "public.html",
                owned(LSCopyDefaultRoleHandlerForContentType(cf(&html), LS_ROLES_VIEWER)),
            ),
        ]
    }
}

/// Asks LaunchServices for tsuji, then reports what it reads back, not the set calls' status: while macOS shows its
/// "change your default web browser?" prompt a set call can return an error (seen: https -54) and still take effect
/// once the prompt is answered. So it waits up to 60 s for the prompt to be answered, then prints each handler and
/// returns 0 only when all three are tsuji.
pub fn make_default() -> i32 {
    let id = NSString::from_str(BUNDLE_ID);
    for scheme in ["http", "https"] {
        let s = unsafe { LSSetDefaultHandlerForURLScheme(cf(&NSString::from_str(scheme)), cf(&id)) };
        if s != 0 {
            log_line(&format!("make-default: set {scheme} returned {s}"));
        }
    }
    let s = unsafe {
        LSSetDefaultRoleHandlerForContentType(cf(&NSString::from_str("public.html")), LS_ROLES_VIEWER, cf(&id))
    };
    if s != 0 {
        log_line(&format!("make-default: set public.html returned {s}"));
    }
    let mut handlers = current_handlers();
    let deadline = Instant::now() + Duration::from_secs(60);
    while handlers.iter().any(|(_, h)| h != BUNDLE_ID) && Instant::now() < deadline {
        std::thread::sleep(Duration::from_secs(1));
        handlers = current_handlers();
    }
    for (kind, h) in &handlers {
        println!("{kind}: {h}{}", if h == BUNDLE_ID { "" } else { " (not tsuji)" });
    }
    if handlers.iter().all(|(_, h)| h == BUNDLE_ID) {
        println!("tsuji is the web handler");
        return 0;
    }
    println!("not all handlers are tsuji: answer macOS's prompt if it is still up, then run tsuji --make-default again");
    1
}
