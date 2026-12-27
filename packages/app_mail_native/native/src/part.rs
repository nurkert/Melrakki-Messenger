// SPDX-License-Identifier: AGPL-3.0-or-later
use encoding_rs::{Encoding as Charset, UTF_8, WINDOWS_1252};
use mail_parser::Encoding;

use crate::Answer;

/// The body of a part without its base64 or quoted-printable.
pub fn bytes(body: &[u8], encoding: u32) -> Vec<u8> {
    transfer(encoding).decode(body).into_owned()
}

fn transfer(encoding: u32) -> Encoding {
    Encoding::from(u8::try_from(encoding).unwrap_or(0))
}

/// The body as text, at most `longest` bytes of it.
///
/// Without a character set, or with one that nobody knows, it is UTF-8 if it
/// can be, and otherwise Windows-1252. Those that the web standard replaces with
/// a single sign, such as ISO-2022-KR, count as unknown: their ASCII stays. US-ASCII counts as none: programs write
/// it where they have not looked.
pub fn text(body: &[u8], encoding: u32, longest: usize, label: &[u8]) -> Answer {
    let (body, bad_encoding) = transfer(encoding).decode_checked(body);
    let known = Charset::for_label_no_replacement(label);
    let is_ascii = [&b"us-ascii"[..], b"ascii", b"ansi_x3.4-1968"]
        .iter()
        .any(|name| label.trim_ascii().eq_ignore_ascii_case(name));
    let charset = match known {
        Some(charset) if !is_ascii => charset,
        _ => guessed(&body),
    };

    // A mark at the front of the text decides against the label, as on the web.
    let mut decoder = charset.new_decoder();
    let room = decoder
        .max_utf8_buffer_length(body.len())
        .unwrap_or(usize::MAX)
        .min(longest.max(16));
    let mut out = vec![0; room];
    let (result, _, written, bad_text) = decoder.decode_to_utf8(&body, &mut out, true);
    let used = decoder.encoding().name();
    out.truncate(written);
    // The decoder writes whole letters only.
    let text = String::from_utf8(out).unwrap_or_default();

    let mut answer = Answer::default();
    answer.number(
        u32::from(bad_encoding)
            | u32::from(bad_text) << 1
            | u32::from(known.is_none() && !label.trim_ascii().is_empty()) << 2
            | u32::from(result == encoding_rs::CoderResult::OutputFull) << 3,
    );
    answer.text(used);
    answer.text(&text);
    answer
}

pub fn guessed(bytes: &[u8]) -> &'static Charset {
    match std::str::from_utf8(bytes) {
        Ok(_) => UTF_8,
        // Cut in the middle of a letter at its very end.
        Err(error) if error.error_len().is_none() && error.valid_up_to() > 0 => UTF_8,
        Err(_) => WINDOWS_1252,
    }
}
