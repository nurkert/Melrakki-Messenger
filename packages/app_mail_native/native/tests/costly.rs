// SPDX-License-Identifier: AGPL-3.0-or-later
//! Mails of 25 MB that are made to cost much. Each is read or refused in a
//! bounded time and memory.
//!
//! `cargo test --release --test costly -- --nocapture` prints the numbers.

mod support;

use std::time::{Duration, Instant};

use app_mail_native::{Refusal, ask::answer};
use support::{ALONE, Counting, check, cost, structure};

#[global_allocator]
static COUNTING: Counting = Counting;

const SIZE: usize = 25_000_000;

fn filled(start: &str, again: impl Fn(usize) -> String, end: &str) -> Vec<u8> {
    let mut mail = start.as_bytes().to_vec();
    let mut index = 0;
    while mail.len() < SIZE {
        mail.extend(again(index).bytes());
        index += 1;
    }
    mail.extend(end.bytes());
    mail
}

/// Far more than is needed, also on a busy computer: work that grows with the
/// square of the size would take minutes. In release only.
fn time(limit: Duration, taken: Duration) {
    if !cfg!(debug_assertions) {
        assert!(taken < limit, "{taken:?}");
    }
}

#[test]
fn a_costly_mail_is_bounded() {
    let _alone = ALONE.lock();
    let mixed = "Content-Type: multipart/mixed; boundary=b\r\n\r\n";
    let same = |text: &'static str| move |_: usize| text.to_owned();
    // Each part says it has parts, with a border that has to be looked for.
    let searched = |border: fn(usize) -> String| {
        let parts = (0..490).map(|i| {
            format!(
                "--b\r\nContent-Type: multipart/mixed; boundary={}\r\n\r\n",
                border(i)
            )
        });
        [mixed.to_owned()]
            .into_iter()
            .chain(parts)
            .collect::<String>()
    };
    let deep: String = (0..31)
        .map(|i| format!("Content-Type: multipart/mixed; boundary=b{i}y\r\n\r\n--b{i}y\r\n"))
        .collect();
    let mails: Vec<(&str, Vec<u8>, bool)> = vec![
        (
            "one large text",
            filled("A: b\r\n\r\n", same("a line of an ordinary text\r\n"), ""),
            true,
        ),
        (
            "one large file",
            filled(
                "Content-Transfer-Encoding: base64\r\n\r\n",
                same("QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVphYmNkZWZnaGlqa2xtbm9w\r\n"),
                "",
            ),
            true,
        ),
        ("tiny headers", filled("", same("a:\n"), "\n"), false),
        (
            "tiny headers of parts",
            filled(mixed, same("--b\r\na:\n"), ""),
            false,
        ),
        (
            "one endless header",
            filled("Subject: ", same("word "), "\r\n\r\n"),
            true,
        ),
        (
            "one endless folded header",
            filled("Subject: a", same("\r\n b"), "\r\n\r\n"),
            true,
        ),
        (
            "a folded header of headers",
            filled("A: a", same("\r\n :"), "\r\n\r\n"),
            false,
        ),
        (
            "endless parameters",
            filled("Content-Type: a/b", same(";a=b"), "\r\n\r\n"),
            false,
        ),
        (
            "endless parameters behind blanks",
            filled("junk\r\n  Content-Type: a/b", same(";a=b"), "\r\n\r\n"),
            false,
        ),
        (
            "parameters without a sign",
            filled("Content-Type: a/b;", same(" a=b"), "\r\n\r\n"),
            true,
        ),
        (
            "a parameter in pieces",
            filled(
                "Content-Type: a/b",
                |i| {
                    if i < 9000 {
                        format!(";a*{i}=b")
                    } else {
                        "b".into()
                    }
                },
                "\r\n\r\n",
            ),
            true,
        ),
        (
            "addresses",
            filled("From: ", same("a@b,"), "\r\n\r\n"),
            true,
        ),
        (
            "parts without end",
            filled(mixed, same("--b\r\n\r\n"), ""),
            true,
        ),
        (
            "parts that never come",
            filled(
                "",
                |i| format!("Content-Type: multipart/mixed; boundary=b{i}\r\n\r\n--b{i}\r\n"),
                "",
            ),
            false,
        ),
        (
            "almost borders",
            filled(mixed, same("--a\r\n--c\r\n"), "--b\r\n\r\n"),
            true,
        ),
        (
            "borders within lines",
            filled(mixed, same("x--b "), ""),
            true,
        ),
        (
            "dashes",
            filled(
                "Content-Type: multipart/mixed; boundary=----------\r\n\r\n",
                same("-"),
                "",
            ),
            true,
        ),
        (
            "deep mails",
            filled("", same("Content-Type: message/rfc822\r\n\r\n"), ""),
            false,
        ),
        ("empty lines", filled(mixed, same("\n"), ""), true),
        (
            "borders that are searched to the end",
            filled(
                &searched(|i| format!("absent{i}")),
                same("a line of an ordinary text\r\n"),
                "",
            ),
            true,
        ),
        (
            "borders that are searched and almost there",
            filled(
                &searched(|i| format!("{}{i}", "x".repeat(60))),
                move |_| format!("--{}\r\n", "x".repeat(60)),
                "",
            ),
            true,
        ),
        (
            "deep borders",
            filled(&deep, same("--b\r\n--bx\r\n--b1x\r\n"), ""),
            true,
        ),
        ("nothing but NUL", vec![0; SIZE], false),
        ("nothing but spaces", vec![b' '; SIZE], false),
    ];
    for (name, mail, is_read) in mails {
        let now = Instant::now();
        let (result, memory) = cost(|| structure(&mail));
        let taken = now.elapsed();
        println!(
            "{name}: {} MB, {taken:?}, {:?}",
            memory / 1_000_000,
            result.as_ref().map(Vec::len)
        );
        assert!(memory < 100_000_000, "{name}: {memory}");
        time(Duration::from_secs(20), taken);
        match result {
            Ok(answer) => drop(check(&mail, &answer)),
            Err(refusal) => assert!(
                refusal != Refusal::Crashed && !is_read,
                "{name}: {refusal:?}"
            ),
        }
    }
}

#[test]
fn costly_bodies_and_fields_are_bounded() {
    let _alone = ALONE.lock();
    let numbers = |numbers: [u32; 2], label: &str| {
        [
            &numbers[0].to_le_bytes()[..],
            &numbers[1].to_le_bytes(),
            label.as_bytes(),
        ]
        .concat()
    };
    let bodies: Vec<(&str, Vec<u8>, u32, Vec<u8>)> = vec![
        (
            "letters that become three",
            vec![0x80; SIZE],
            1,
            numbers([0, u32::MAX], "windows-1252"),
        ),
        (
            "letters that nobody knows",
            vec![0xff; SIZE],
            1,
            numbers([0, u32::MAX], "utf-8"),
        ),
        (
            "a text that is cut",
            vec![b'a'; SIZE],
            1,
            numbers([0, 8_000_000], "utf-8"),
        ),
        (
            "not base64",
            vec![b'*'; SIZE],
            1,
            numbers([2, 8_000_000], "utf-8"),
        ),
        (
            "equal signs",
            vec![b'='; SIZE],
            1,
            numbers([1, 8_000_000], "utf-8"),
        ),
        (
            "soft line ends",
            filled("", |_| "=\r\n".into(), ""),
            2,
            1u32.to_le_bytes().to_vec(),
        ),
    ];
    for (name, body, question, extra) in bodies {
        let now = Instant::now();
        let (result, memory) = cost(|| answer(question, &body, &extra));
        println!("{name}: {} MB, {:?}", memory / 1_000_000, now.elapsed());
        assert!(result.is_ok(), "{name}");
        assert!(memory < 300_000_000, "{name}: {memory}");
        time(Duration::from_secs(20), now.elapsed());
    }
    // A field is never longer than what app_mail hands over.
    let fill = |text: &str| text.repeat(256 * 1024 / text.len());
    for text in [
        "(",
        ")",
        "\"",
        "\\",
        "<",
        "a@b,",
        "a:",
        ";",
        "=?utf-8?q?a?= ",
        "=?",
        "=?a?b?",
        "\r\n ",
        "<a>",
        "\u{fc}",
    ] {
        for form in 0..4 {
            let now = Instant::now();
            let field = fill(text);
            let (result, memory) = cost(|| answer(3, field.as_bytes(), &numbers([form, 1000], "")));
            assert!(result.is_ok(), "{text}");
            assert!(memory < 30_000_000, "{text}: {memory}");
            time(Duration::from_secs(5), now.elapsed());
        }
    }
    for name in [
        "a.".repeat(5000),
        "xn--".repeat(5000),
        "\u{fc}".repeat(5000),
        "\u{fdfa}".repeat(5000),
    ] {
        let now = Instant::now();
        assert!(answer(4, name.as_bytes(), &[]).is_ok());
        time(Duration::from_secs(5), now.elapsed());
    }
}

#[test]
fn costly_signatures_are_bounded() {
    let _alone = ALONE.lock();
    let empty = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=";
    let seal = |way: &str, signed: &str| {
        format!(
            "DKIM-Signature: v=1; a=rsa-sha256; c={way}; d=example.org; s=k; \
             h=from{signed}; bh={empty}; b=AAAA\r\n"
        )
    };
    let many: String = (0..240).map(|i| format!(":x{i}")).collect();
    // Two ways to write the text, so it is read twice.
    let both = seal("simple/simple", "") + &seal("relaxed/relaxed", "");
    let same = |text: &'static str| move |_: usize| text.to_owned();
    let mails: Vec<(&str, Vec<u8>)> = vec![
        (
            "one large text",
            filled(&(both.clone() + "\r\n"), same("ab cd\r\n"), ""),
        ),
        (
            "empty lines",
            filled(&(both.clone() + "\r\n"), same("\r\n"), "x"),
        ),
        ("blanks", filled(&(both.clone() + "\r\n"), same(" \t"), "x")),
        ("single CR", filled(&(both + "\r\n"), same("\r"), "x")),
        (
            "signatures",
            filled("", |_| seal("simple/simple", ""), "\r\n"),
        ),
        (
            "names",
            filled("DKIM-Signature: v=1; h=from", same(":x"), "\r\n\r\n"),
        ),
        (
            "tags",
            filled("DKIM-Signature: ", |i| format!("a{i}=b;"), "\r\n\r\n"),
        ),
        (
            "base64",
            filled("DKIM-Signature: b=", same("AAAA"), "\r\n\r\n"),
        ),
        (
            "many names and headers",
            (seal("relaxed/relaxed", &many).repeat(16) + &"X: y\r\n".repeat(1900) + "\r\n")
                .into_bytes(),
        ),
    ];
    for (name, mail) in mails {
        let now = Instant::now();
        let extra = numbers([SIZE as u32 + 100_000, 2000], "\0\0\0\0");
        let (result, memory) = cost(|| answer(5, &mail, &extra));
        println!(
            "{name}: {} MB, {:?}, {}",
            memory / 1_000_000,
            now.elapsed(),
            result.is_ok()
        );
        assert_ne!(result, Err(Refusal::Crashed), "{name}");
        assert!(memory < 300_000_000, "{name}: {memory}");
        time(Duration::from_secs(20), now.elapsed());
    }
    for text in ["a", "\u{430}", "\u{fdfa}", "a\u{308}", "\u{308}", "."] {
        let now = Instant::now();
        assert!(answer(8, text.repeat(100_000).as_bytes(), &[]).is_ok());
        time(Duration::from_secs(5), now.elapsed());
    }
}
