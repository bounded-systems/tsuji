// app-reuse.ts <devtools-port> <url> <host>: navigate an already-open page on <host> (an installed Chrome app's window) to <url> and
// bring it to the front, through the debug Chrome's DevTools port. Exit 0 when one was reused, 1 when none is open (the caller then
// launches the app). Interim until the app's manifest says launch_handler navigate-existing.
const [port, url, host] = process.argv.slice(2);
if (!host) process.exit(1);
const base = `http://127.0.0.1:${port}`;
type T = { id: string; type: string; url: string; webSocketDebuggerUrl?: string };
const targets: T[] = await fetch(`${base}/json/list`).then((r) => r.json()).catch(() => []);
const t = targets.find((x) => x.type === "page" && x.webSocketDebuggerUrl && URL.canParse(x.url) && new URL(x.url).host === host);
if (!t) process.exit(1);
await new Promise<void>((done, fail) => {
  const ws = new WebSocket(t.webSocketDebuggerUrl!);
  const timer = setTimeout(() => fail(new Error("timeout")), 4000);
  ws.onopen = () => ws.send(JSON.stringify({ id: 1, method: "Page.navigate", params: { url } }));
  ws.onmessage = (m) => { if (JSON.parse(String(m.data)).id === 1) { clearTimeout(timer); ws.close(); done(); } };
  ws.onerror = () => fail(new Error("ws error"));
}).catch(() => process.exit(1));
await fetch(`${base}/json/activate/${t.id}`).catch(() => {});
process.exit(0);
