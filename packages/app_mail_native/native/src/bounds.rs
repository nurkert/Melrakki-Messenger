// SPDX-License-Identifier: AGPL-3.0-or-later
//! What is counted before the parser runs. It keeps an entry for every header
//! line and every parameter, so millions of tiny ones would cost much memory.
//! This only counts lines, and rather too many than too few.

/// Lines with a colon. A mail whose text has more of them is shown as source.
const COLON_LINES: usize = 500_000;
/// Parameters of all `Content-…` headers together.
const PARAMETERS: usize = 20_000;

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Bounds {
    pub colon_lines: usize,
    pub parameters: usize,
    pub has_nul: bool,
    /// A CR without LF, or an LF without CR beside whole line ends.
    pub mixed_line_ends: bool,
}

impl Bounds {
    pub fn of(mail: &[u8]) -> Self {
        let mut bounds = Bounds::default();
        let mut in_content = false;
        let (mut whole, mut lf, mut cr) = (false, false, false);
        for line in mail.split_inclusive(|&byte| byte == b'\n') {
            bounds.has_nul |= line.contains(&0);
            let ending = usize::from(line.ends_with(b"\n")) + usize::from(line.ends_with(b"\r\n"));
            let words = &line[..line.len() - ending];
            whole |= ending == 2;
            lf |= ending == 1;
            cr |= words.contains(&b'\r');
            bounds.colon_lines += usize::from(words.contains(&b':'));
            if starts_content(words) {
                in_content = true;
            } else if !matches!(words.first(), Some(b' ' | b'\t' | b'\r' | b'\x0c')) {
                in_content = false;
            }
            if in_content {
                bounds.parameters += words.iter().filter(|&&byte| byte == b';').count();
            }
        }
        bounds.mixed_line_ends = cr || whole && lf;
        bounds
    }

    pub fn are_kept(&self) -> bool {
        self.colon_lines <= COLON_LINES && self.parameters <= PARAMETERS
    }
}

fn starts_content(line: &[u8]) -> bool {
    const NAME: &[u8] = b"content-";
    line.trim_ascii_start()
        .get(..NAME.len())
        .is_some_and(|start| start.eq_ignore_ascii_case(NAME))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_what_the_parser_would_keep() {
        let bounds =
            Bounds::of(b"A: b\r\nContent-Type: a/b; c=d;\r\n e=f\r\nX: ;;;\r\n\r\nx;y\r\n");
        assert_eq!((bounds.colon_lines, bounds.parameters), (3, 2));
        assert!(!bounds.has_nul && !bounds.mixed_line_ends);
    }

    #[test]
    fn sees_nul_and_mixed_line_ends() {
        assert!(Bounds::of(b"A: \0\n").has_nul);
        assert!(!Bounds::of(b"A: b\n\nc\n").mixed_line_ends);
        assert!(Bounds::of(b"A: b\r\n\r\nc\nd\r\n").mixed_line_ends);
        assert!(Bounds::of(b"A: b\rC: d\r\n\r\n").mixed_line_ends);
        assert!(Bounds::of(b"A: b\rC: d\n\n").mixed_line_ends);
    }
}
