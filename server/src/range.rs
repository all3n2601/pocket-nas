//! `Range` request header parsing for file downloads (RFC 9110, single `bytes` range only).

/// What a download should answer for a given `Range` header.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RangeOutcome {
    /// Serve the whole file (`200`): no header, or one we choose to ignore.
    Full,
    /// Serve bytes `start..=end` (`206`). `end` is inclusive and always `< total`.
    Partial { start: u64, end: u64 },
    /// Nothing in the file matches (`416`).
    Unsatisfiable,
}

pub fn parse_range(header: Option<&str>, total: u64) -> RangeOutcome {
    let Some(header) = header else {
        return RangeOutcome::Full;
    };
    let Some((unit, spec)) = header.trim().split_once('=') else {
        return RangeOutcome::Full;
    };
    if !unit.trim().eq_ignore_ascii_case("bytes") || spec.contains(',') {
        return RangeOutcome::Full;
    }
    let Some((first, last)) = spec.trim().split_once('-') else {
        return RangeOutcome::Full;
    };
    let (first, last) = (first.trim(), last.trim());

    match (first.is_empty(), last.is_empty()) {
        // "-N": the last N bytes.
        (true, false) => {
            let Ok(n) = last.parse::<u64>() else {
                return RangeOutcome::Full;
            };
            if n == 0 || total == 0 {
                return RangeOutcome::Unsatisfiable;
            }
            RangeOutcome::Partial {
                start: total.saturating_sub(n),
                end: total - 1,
            }
        }
        // "A-" or "A-B".
        (false, _) => {
            let Ok(start) = first.parse::<u64>() else {
                return RangeOutcome::Full;
            };
            let end = if last.is_empty() {
                None
            } else {
                match last.parse::<u64>() {
                    Ok(end) if end >= start => Some(end),
                    _ => return RangeOutcome::Full,
                }
            };
            if start >= total {
                return RangeOutcome::Unsatisfiable;
            }
            let end = end.map_or(total - 1, |end| end.min(total - 1));
            RangeOutcome::Partial { start, end }
        }
        // "-": nothing to go on.
        (true, true) => RangeOutcome::Full,
    }
}

#[cfg(test)]
mod tests {
    use super::RangeOutcome::{Full, Partial, Unsatisfiable};
    use super::*;

    fn p(start: u64, end: u64) -> RangeOutcome {
        Partial { start, end }
    }

    #[test]
    fn no_header_is_full() {
        assert_eq!(parse_range(None, 10), Full);
    }

    #[test]
    fn closed_range() {
        assert_eq!(parse_range(Some("bytes=2-5"), 10), p(2, 5));
    }

    #[test]
    fn end_is_clamped() {
        assert_eq!(parse_range(Some("bytes=2-99"), 10), p(2, 9));
    }

    #[test]
    fn open_ended() {
        assert_eq!(parse_range(Some("bytes=4-"), 10), p(4, 9));
    }

    #[test]
    fn suffix() {
        assert_eq!(parse_range(Some("bytes=-3"), 10), p(7, 9));
        assert_eq!(parse_range(Some("bytes=-99"), 10), p(0, 9));
    }

    #[test]
    fn probe_range() {
        assert_eq!(parse_range(Some("bytes=0-1"), 10), p(0, 1));
    }

    #[test]
    fn start_past_end_is_unsatisfiable() {
        assert_eq!(parse_range(Some("bytes=10-"), 10), Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=10-12"), 10), Unsatisfiable);
    }

    #[test]
    fn zero_suffix_is_unsatisfiable() {
        assert_eq!(parse_range(Some("bytes=-0"), 10), Unsatisfiable);
    }

    #[test]
    fn empty_file_is_unsatisfiable() {
        assert_eq!(parse_range(Some("bytes=0-"), 0), Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=-5"), 0), Unsatisfiable);
    }

    #[test]
    fn reversed_is_ignored() {
        assert_eq!(parse_range(Some("bytes=9-5"), 10), Full);
    }

    #[test]
    fn multi_range_is_ignored() {
        assert_eq!(parse_range(Some("bytes=0-1,4-5"), 10), Full);
    }

    #[test]
    fn other_unit_or_garbage_is_ignored() {
        for header in ["items=0-1", "bytes=", "bytes=a-b", "bytes=-", ""] {
            assert_eq!(parse_range(Some(header), 10), Full, "{header:?}");
        }
    }

    #[test]
    fn unit_is_case_insensitive_and_trimmed() {
        assert_eq!(parse_range(Some(" Bytes=0-3 "), 10), p(0, 3));
    }

    #[test]
    fn huge_numbers_do_not_overflow() {
        assert_eq!(
            parse_range(Some("bytes=0-99999999999999999999999"), 10),
            Full
        );
        assert_eq!(
            parse_range(Some("bytes=18446744073709551615-"), 10),
            Unsatisfiable
        );
    }
}
