//! `tsuji route [url]`: print where a link goes, as `<route> <url>`, and launch nothing.
//! The output is the same line `TSUJI_DRY=1 app/route.sh <url>` prints, so tests/route-table.sh checks both.

use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("route") if args.len() <= 2 => {
            let url = args.get(1).map_or(tsuji_core::DEFAULT_URL, String::as_str);
            let env = tsuji_core::Env::from_process();
            let config = tsuji_core::Config::load(&env);
            let route = tsuji_core::decide(url, &config, &env);
            println!("{} {url}", route.as_str());
            ExitCode::SUCCESS
        }
        _ => {
            eprintln!("usage: tsuji route [url]");
            ExitCode::from(2)
        }
    }
}
