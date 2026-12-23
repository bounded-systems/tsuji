//! tsuji's router: given a link, the config file and the environment, which browser takes it.
//!
//! It decides and never launches: the shells (the macOS app, later iOS) call [`route_link`] through uniffi and do the opening;
//! app/route.sh opens what it is told. tests/route-table.sh holds the table the decision must keep.

use std::collections::HashMap;

uniffi::setup_scaffolding!();

/// What a link with no argument opens.
pub const DEFAULT_URL: &str = "chrome://newtab/";

/// The shells' one entry point: where `url` goes, under the config file and this process's environment.
#[uniffi::export]
pub fn route_link(url: String) -> Route {
    let env = Env::from_process();
    decide(&url, &Config::load(&env), &env)
}

/// Where a link goes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Route {
    /// An installed Chrome app's window in the debug Chrome (`app_host`, `app_id`).
    App,
    /// The debug Chrome: loopback, `*.localhost`, and each `debug_hosts` pattern.
    Debug,
    /// Safari, which picks its own profile.
    Safari,
    /// The everyday Chrome.
    Everyday,
}

impl Route {
    /// Its name, as `tsuji route` prints it and route.sh takes it in `TSUJI_ROUTE`.
    pub fn as_str(self) -> &'static str {
        match self {
            Route::App => "app",
            Route::Debug => "debug",
            Route::Safari => "safari",
            Route::Everyday => "everyday",
        }
    }
}

/// The settings in tsuji's key=value config file, each with its default.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    pub state_dir: String,
    pub debug_profile: String,
    pub everyday_profile: String,
    /// Space-separated shell globs, as written.
    pub debug_hosts: String,
    pub app_host: String,
    pub app_id: String,
    /// `chrome` or `safari`: who takes public links.
    pub everyday: String,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            state_dir: "~/.local/state/tsuji".into(),
            debug_profile: "chrome-profile-debug".into(),
            everyday_profile: "chrome-profile".into(),
            debug_hosts: String::new(),
            app_host: String::new(),
            app_id: String::new(),
            everyday: "safari".into(),
        }
    }
}

impl Config {
    /// Reads key=value lines as route.sh always has: split at the first `=`, the value kept raw, the last one winning.
    /// Lines with no `=`, `#` comments and unknown keys change nothing.
    pub fn parse(text: &str) -> Config {
        let mut c = Config::default();
        for line in text.lines() {
            let Some((k, v)) = line.split_once('=') else { continue };
            let slot = match k {
                "state_dir" => &mut c.state_dir,
                "debug_profile" => &mut c.debug_profile,
                "everyday_profile" => &mut c.everyday_profile,
                "debug_hosts" => &mut c.debug_hosts,
                "app_host" => &mut c.app_host,
                "app_id" => &mut c.app_id,
                "everyday" => &mut c.everyday,
                _ => continue,
            };
            *slot = v.to_string();
        }
        c
    }

    /// `$TSUJI_CONFIG`, else `$XDG_CONFIG_HOME/tsuji/config`, else `$HOME/.config/tsuji/config`.
    pub fn path(env: &Env) -> String {
        if let Some(p) = env.get("TSUJI_CONFIG") {
            return p.to_string();
        }
        let base = env
            .get("XDG_CONFIG_HOME")
            .map(str::to_string)
            .unwrap_or_else(|| format!("{}/.config", env.get("HOME").unwrap_or_default()));
        format!("{base}/tsuji/config")
    }

    /// The file at [`Config::path`], or every default when it cannot be read. A byte that is not UTF-8 spoils only its own line.
    pub fn load(env: &Env) -> Config {
        std::fs::read(Config::path(env))
            .map(|b| Config::parse(&String::from_utf8_lossy(&b)))
            .unwrap_or_default()
    }
}

/// The environment variables the route reads. An empty value counts as unset, as `${X:-}` does in sh.
#[derive(Debug, Clone, Default)]
pub struct Env(HashMap<String, String>);

impl Env {
    /// This process's environment. A variable that is not UTF-8 is left out: `std::env::vars` would panic on it.
    pub fn from_process() -> Env {
        Env(std::env::vars_os()
            .filter_map(|(k, v)| Some((k.into_string().ok()?, v.into_string().ok()?)))
            .collect())
    }

    pub fn from_pairs<'a>(pairs: impl IntoIterator<Item = (&'a str, &'a str)>) -> Env {
        Env(pairs.into_iter().map(|(k, v)| (k.to_string(), v.to_string())).collect())
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.0.get(key).map(String::as_str).filter(|v| !v.is_empty())
    }
}

/// The link's real host, for http and https only: after `://`, up to the first `/ ? # \`, after the last `@`.
/// So `http://localhost.example.com` and `http://localhost@example.com` both have a public host.
pub fn host_of(url: &str) -> Option<&str> {
    let rest = url.strip_prefix("http://").or_else(|| url.strip_prefix("https://"))?;
    let end = rest.find(['/', '?', '#', '\\']).unwrap_or(rest.len());
    let authority = &rest[..end];
    Some(authority.rsplit_once('@').map_or(authority, |(_, h)| h))
}

/// Loopback, `*.localhost`, or a `debug_hosts` pattern (each matched alone and with any `:port`).
pub fn is_debug_host(host: &str, debug_hosts: &str) -> bool {
    const LOOPBACK: [&str; 8] = [
        "127.0.0.1", "127.0.0.1:*", "localhost", "localhost:*", "\\[::1\\]", "\\[::1\\]:*", "*.localhost", "*.localhost:*",
    ];
    LOOPBACK.iter().any(|p| glob(p, host))
        || debug_hosts
            .split_whitespace()
            .any(|p| glob(p, host) || glob(&format!("{p}:*"), host))
}

/// The decision. In order: the app host (with both `app_host` and `app_id` set), then the debug Chrome (a debug host, or
/// `AX_DEBUG` set and not `0`; `AX_DEBUG=0` sends a debug host public), then the everyday Chrome (`everyday` is not `safari`, or
/// `AX_PROFILE` is set), then Safari for http/https links and `--activate`. Anything else (`chrome://`) is the everyday Chrome.
pub fn decide(url: &str, config: &Config, env: &Env) -> Route {
    let host = host_of(url);
    let mut ax_debug = env.get("AX_DEBUG");
    if host.is_some_and(|h| is_debug_host(h, &config.debug_hosts)) && ax_debug != Some("0") {
        ax_debug = Some("1");
    }
    let debug = ax_debug.is_some_and(|v| v != "0");
    let everyday = env.get("TSUJI_EVERYDAY").unwrap_or(&config.everyday);
    if !config.app_id.is_empty() && !config.app_host.is_empty() && host.unwrap_or_default() == config.app_host {
        Route::App
    } else if debug {
        Route::Debug
    } else if everyday != "safari" || env.get("AX_PROFILE").is_some() {
        Route::Everyday
    } else if host.is_some() || url == "--activate" {
        Route::Safari
    } else {
        Route::Everyday
    }
}

/// A sh `case` pattern: `*`, `?`, `[...]` with ranges and `!`/`^` negation, and `\` escapes. Matches the whole text.
pub fn glob(pattern: &str, text: &str) -> bool {
    let p: Vec<char> = pattern.chars().collect();
    let t: Vec<char> = text.chars().collect();
    glob_at(&p, &t)
}

fn glob_at(p: &[char], t: &[char]) -> bool {
    match p.first() {
        None => t.is_empty(),
        Some('*') => (0..=t.len()).any(|i| glob_at(&p[1..], &t[i..])),
        Some('?') => !t.is_empty() && glob_at(&p[1..], &t[1..]),
        Some('[') => match t.first() {
            None => false,
            Some(&c) => match bracket(&p[1..], c) {
                Some((set_len, hit)) => hit && glob_at(&p[1 + set_len..], &t[1..]),
                None => c == '[' && glob_at(&p[1..], &t[1..]), // an unclosed `[` is a literal
            },
        },
        Some('\\') if p.len() > 1 => t.first() == Some(&p[1]) && glob_at(&p[2..], &t[1..]),
        Some(&c) => t.first() == Some(&c) && glob_at(&p[1..], &t[1..]),
    }
}

/// Reads a bracket set after its `[`: how many pattern chars it spans (with its `]`) and whether `c` is in it,
/// or None when it never closes. The first member may be `]` itself, as in sh.
fn bracket(p: &[char], c: char) -> Option<(usize, bool)> {
    let negate = matches!(p.first(), Some('!' | '^'));
    let start = usize::from(negate);
    let close = start + 1 + p.get(start + 1..)?.iter().position(|&x| x == ']')?;
    let set = &p[start..close];
    let mut hit = false;
    let mut i = 0;
    while i < set.len() {
        if i + 2 < set.len() && set[i + 1] == '-' {
            hit |= set[i] <= c && c <= set[i + 2];
            i += 3;
        } else {
            hit |= set[i] == c;
            i += 1;
        }
    }
    Some((close + 1, hit != negate))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn host_is_the_real_one() {
        assert_eq!(host_of("http://localhost@example.com/"), Some("example.com"));
        assert_eq!(host_of("https://user@git.example.ts.net/pr/1"), Some("git.example.ts.net"));
        assert_eq!(host_of("http://[::1]:5173/"), Some("[::1]:5173"));
        assert_eq!(host_of("https://a.test?x=1"), Some("a.test"));
        assert_eq!(host_of("https://a.test\\@b.test/"), Some("a.test"));
        assert_eq!(host_of("chrome://newtab/"), None);
        assert_eq!(host_of("--activate"), None);
    }

    #[test]
    fn debug_hosts_match_with_and_without_a_port() {
        assert!(is_debug_host("[::1]:5173", ""));
        assert!(is_debug_host("clax.localhost", ""));
        assert!(!is_debug_host("localhost.example.com", ""));
        assert!(is_debug_host("box.example.ts.net:8443", "*.example.ts.net"));
        assert!(!is_debug_host("example.ts.net.evil.com", "*.example.ts.net"));
    }

    #[test]
    fn globs_follow_sh_case() {
        assert!(glob("*.x", "a.b.x"));
        assert!(glob("h?st", "host"));
        assert!(glob("[a-c]1", "b1"));
        assert!(!glob("[!a-c]1", "b1"));
        assert!(glob("[]x]", "]"));
        assert!(glob("a\\*", "a*"));
        assert!(!glob("a\\*", "ab"));
        assert!(glob("[x", "[x"));
    }

    #[test]
    fn config_reads_like_route_sh() {
        let c = Config::parse("# c=1\neveryday=chrome\nnope\napp_id=a=b\nnot_a_key=1\neveryday=safari\n");
        assert_eq!(c.everyday, "safari");
        assert_eq!(c.app_id, "a=b");
        assert_eq!(c.debug_profile, "chrome-profile-debug");
    }

    #[test]
    fn config_path_falls_back_in_order() {
        assert_eq!(Config::path(&Env::from_pairs([("TSUJI_CONFIG", "/c"), ("HOME", "/h")])), "/c");
        assert_eq!(Config::path(&Env::from_pairs([("XDG_CONFIG_HOME", "/x"), ("HOME", "/h")])), "/x/tsuji/config");
        assert_eq!(Config::path(&Env::from_pairs([("TSUJI_CONFIG", ""), ("HOME", "/h")])), "/h/.config/tsuji/config");
    }

    #[test]
    fn app_route_wins_even_when_forced_debug() {
        let c = Config { app_host: "a.test".into(), app_id: "x".into(), ..Config::default() };
        assert_eq!(decide("https://a.test/", &c, &Env::from_pairs([("AX_DEBUG", "1")])), Route::App);
    }
}
