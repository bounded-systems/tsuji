// tsuji (辻, "crossroads"): an http/https handler. macOS hands it every web link (and .html file); it asks the Rust core
// (core/, linked in through uniffi) which browser takes it, has its bundled route.sh open it there, and brings that browser forward.
//
// Raising a window is NSRunningApplication.activate, the same call bs-helpers' bs-front makes: no Apple Events, no Automation grant
// (a route through System Events would need one). route.sh prints "front <pid>" on stdout for that; its other output,
// and any failure, goes to ~/Library/Logs/tsuji-routes.log: a link's scheme and host and the browser that took it, no more of it.
//
//   tsuji                 the app (LSUIElement: no Dock icon, no menu); stays running so later links skip a launch
//   tsuji --make-default  asks macOS to make tsuji the http, https and public.html handler. macOS confirms a new default browser
//                         with its own prompt, which only the person at the Mac can answer. Then it prints the handler LaunchServices
//                         reads back for each (waiting up to 60 s for the prompt) and exits 0 only when all three are tsuji.
//   tsuji --route <url>   runs the route once from the command line (what a link would do), then exits
import AppKit
import CoreServices

let bundleID = "systems.bounded.tsuji"

// A log this size (bytes) becomes the one older log, so the two together stay near twice this.
let logLimit = 1 << 20

// Callers never pass a link, or text that may quote one: route.sh says which host a link was for. Only the owner can read the file.
func logLine(_ s: String) {
    let base = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/tsuji-routes")
    let path = base + ".log"
    var st = stat()
    if stat(path, &st) == 0 && st.st_size >= logLimit { rename(path, base + ".1.log") }
    let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
    guard fd >= 0 else { return }
    fchmod(fd, 0o600)
    let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    h.write(Data("\(ISO8601DateFormatter().string(from: Date())) \(s)\n".utf8))
    h.closeFile()
}

// The word route.sh takes for each of the core's routes.
func routeName(_ r: Route) -> String {
    switch r {
    case .app: return "app"
    case .debug: return "debug"
    case .safari: return "safari"
    case .everyday: return "everyday"
    }
}

// Ask the Rust core where one link goes, then run route.sh to open it there; raise every pid it names. `done` runs on the main
// queue when the route has finished.
func route(_ arg: String, done: @escaping (Int32) -> Void = { _ in }) {
    guard let script = Bundle.main.url(forResource: "route", withExtension: "sh") else {
        logLine("no route.sh in \(Bundle.main.bundlePath)"); done(1); return
    }
    let decided = routeName(routeLink(url: arg))
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = [script.path, arg]
    p.environment = ProcessInfo.processInfo.environment.merging(["TSUJI_ROUTE": decided]) { $1 }
    let out = Pipe(), err = Pipe()
    p.standardOutput = out
    p.standardError = err
    p.terminationHandler = { proc in
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let noise = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        DispatchQueue.main.async {
            for line in said.split(separator: "\n") {
                let f = line.split(separator: " ")
                guard f.count == 2, f[0] == "front", let pid = pid_t(f[1]), pid > 1 else { logLine("route \(decided): a line that is not front <pid>"); continue }
                guard let app = NSRunningApplication(processIdentifier: pid) else { logLine("front \(pid): not running"); continue }
                if !app.activate(options: [.activateAllWindows]) { logLine("front \(pid): activation refused") }
            }
            let trimmed = noise.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { logLine(trimmed) }
            else if proc.terminationStatus != 0 { logLine("route \(decided) exited \(proc.terminationStatus)") }
            done(proc.terminationStatus)
        }
    }
    do { try p.run() } catch {
        let e = error as NSError
        logLine("route \(decided): could not run route.sh: \(e.domain) \(e.code)"); done(1)
    }
}

final class Tsuji: NSObject, NSApplicationDelegate {
    func application(_ sender: NSApplication, open urls: [URL]) {
        for u in urls { route(u.isFileURL ? u.path : u.absoluteString) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        route("--activate")
        return false
    }
}

// The handler LaunchServices holds now for http, https and public.html, by bundle id ("none" when it has none).
func currentHandlers() -> [(String, String)] {
    let ws = NSWorkspace.shared
    func id(_ app: URL?) -> String { app.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "none" }
    return [
        ("http", id(ws.urlForApplication(toOpen: URL(string: "http://example.com/")!))),
        ("https", id(ws.urlForApplication(toOpen: URL(string: "https://example.com/")!))),
        ("public.html", id(ws.urlForApplication(toOpen: .html))),
    ]
}

// Asks LaunchServices for tsuji, then reports what it reads back, not the set calls' status: while macOS shows its "change your
// default web browser?" prompt a set call can return an error (seen: https -54) and still take effect once the prompt is answered.
// So it waits up to 60 s for the prompt to be answered, then prints each handler and exits 0 only when all three are tsuji.
func makeDefault() -> Int32 {
    for scheme in ["http", "https"] {
        let s = LSSetDefaultHandlerForURLScheme(scheme as CFString, bundleID as CFString)
        if s != noErr { logLine("make-default: set \(scheme) returned \(s)") }
    }
    let s = LSSetDefaultRoleHandlerForContentType("public.html" as CFString, .viewer, bundleID as CFString)
    if s != noErr { logLine("make-default: set public.html returned \(s)") }
    var handlers = currentHandlers()
    let deadline = Date().addingTimeInterval(60)
    while handlers.contains(where: { $0.1 != bundleID }) && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        handlers = currentHandlers()
    }
    for (kind, h) in handlers { print("\(kind): \(h)\(h == bundleID ? "" : " (not tsuji)")") }
    if handlers.allSatisfy({ $0.1 == bundleID }) { print("tsuji is the web handler"); return 0 }
    print("not all handlers are tsuji: answer macOS's prompt if it is still up, then run tsuji --make-default again")
    return 1
}

let args = CommandLine.arguments
if args.count >= 2 && args[1] == "--make-default" { exit(makeDefault()) }
if args.count == 3 && args[1] == "--route" {
    route(args[2]) { exit($0) }
    RunLoop.main.run()
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Tsuji()
app.delegate = delegate
app.run()
