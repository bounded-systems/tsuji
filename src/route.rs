//! The pure half of tsuji: how route.sh's output is read, and how a log line is stamped.
//! Nothing here touches AppKit, so it builds and tests on any host.

/// One line of route.sh's stdout, understood.
#[derive(Debug, PartialEq, Eq)]
pub enum Said<'a> {
    /// `front <pid>` with pid > 1: raise that process.
    Front(i32),
    /// Anything else: logged as "route said: <line>".
    Other(&'a str),
}

/// Reads route.sh's stdout one line at a time. Empty lines are dropped, as Swift's `split` dropped them.
pub fn parse_said(said: &str) -> Vec<Said<'_>> {
    said.split('\n')
        .filter(|l| !l.is_empty())
        .map(|line| {
            let f: Vec<&str> = line.split(' ').filter(|s| !s.is_empty()).collect();
            match f.as_slice() {
                ["front", pid] => match pid.parse::<i32>() {
                    Ok(p) if p > 1 => Said::Front(p),
                    _ => Said::Other(line),
                },
                _ => Said::Other(line),
            }
        })
        .collect()
}

/// `2026-12-20T09:03:07Z`, the shape of Swift's ISO8601DateFormatter.
pub fn iso8601(unix_secs: u64) -> String {
    let days = (unix_secs / 86_400) as i64;
    let rem = unix_secs % 86_400;
    // civil-from-days (Howard Hinnant)
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        rem / 3_600,
        rem % 3_600 / 60,
        rem % 60
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn front_lines_name_pids() {
        assert_eq!(parse_said("front 4242\n"), vec![Said::Front(4242)]);
    }

    #[test]
    fn pids_of_one_or_less_are_not_raised() {
        assert_eq!(parse_said("front 1"), vec![Said::Other("front 1")]);
        assert_eq!(parse_said("front 0"), vec![Said::Other("front 0")]);
        assert_eq!(parse_said("front -5"), vec![Said::Other("front -5")]);
    }

    #[test]
    fn other_output_is_kept_whole() {
        assert_eq!(
            parse_said("opened thing\nfront 7 extra\nfront x\n\nfront 9"),
            vec![
                Said::Other("opened thing"),
                Said::Other("front 7 extra"),
                Said::Other("front x"),
                Said::Front(9),
            ]
        );
    }

    #[test]
    fn iso8601_matches_known_instants() {
        assert_eq!(iso8601(0), "1970-01-01T00:00:00Z");
        assert_eq!(iso8601(951_782_400), "2000-02-29T00:00:00Z");
        assert_eq!(iso8601(1_766_221_387), "2025-12-20T09:03:07Z");
    }
}
