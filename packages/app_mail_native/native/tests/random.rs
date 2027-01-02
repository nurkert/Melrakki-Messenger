// SPDX-License-Identifier: AGPL-3.0-or-later
//! Mails at random, from pieces that mean something, then damaged. A seed gives
//! the same mails again:
//!
//! ```sh
//! SEED=17 ROUNDS=1 cargo test --release --test random
//! SECONDS=300 cargo test --release --test random
//! ```

mod support;

use std::time::{Duration, Instant};

use app_mail_native::{Refusal, ask::answer};
use support::{Counting, check, cost, structure};

#[global_allocator]
static COUNTING: Counting = Counting;

/// A plain sequence of numbers. It only has to be the same again.
struct Random(u64);

impl Random {
    fn next(&mut self) -> usize {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        (z ^ (z >> 31)) as usize
    }
    fn below(&mut self, end: usize) -> usize {
        self.next() % end
    }
    fn of<'a, T: ?Sized>(&mut self, all: &[&'a T]) -> &'a T {
        all[self.below(all.len())]
    }
}

const NAMES: &[&str] = &[
    "From",
    "To",
    "Cc",
    "Subject",
    "Date",
    "Message-ID",
    "References",
    "Content-Type",
    "content-type ",
    "Content-Transfer-Encoding",
    "Content-Disposition",
    "Content-ID",
    "List-Id",
    "DKIM-Signature",
    "dkim-signature ",
    "X-\u{fc}",
    "",
    ":",
    " From",
];
const VALUES: &[&str] = &[
    "a@example.org",
    "\"a, b\" <a@example.org>, c: d@example.net;",
    "(((((",
    "<<<>>>",
    "=?utf-8?q?=C3?= =?utf-8?b?vA==?=",
    "=?iso-2022-jp?b?GyRC?= =?iso-2022-jp?b?GyhC?=",
    "=?utf-7?q?+AGE-?=",
    "=?x?q?",
    "\"\\",
    "text/plain; charset=utf-16",
    "text/html; charset=\"gb18030\"",
    "message/rfc822",
    "multipart/mixed; boundary=b",
    "multipart/alternative; boundary=\"b\"",
    "multipart/related; boundary=bb; start=\"<x>\"",
    "multipart/digest; boundary*0=b; boundary*1=c",
    "attachment; filename*=utf-8''%C3%BC%00; filename=x",
    "attachment; filename*0*=''%; filename*1=%ff; filename*99999999999=a",
    "base64",
    "quoted-printable",
    "8bit",
    "Tue, 32 Dec 99999 99:99:99 +9999",
    "Tue, 1 Dec 2026 10:00:00 +0100",
    "<a@b> <c@d>",
    "v=1; a=rsa-sha256; d=example.org; s=k; h=from; bh=47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=; b=AAAA",
    "v=1; a=ed25519-sha256; c=relaxed/relaxed; d=example.org; s=k; h=from:x; bh=47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=; b=AAAA",
    "v=1; a=rsa-sha256; d=; s=; h=::; bh==; b=; l=99999999999999999999; x=1; t=-1; r=y",
    ";;;=;=\"",
    "\u{202e}\u{0}\u{1f600}",
    "",
];
const LINES: &[&str] = &[
    "\r\n",
    "\n",
    "\r",
    "--b\r\n",
    "--b--\r\n",
    "--bb\n",
    "--bb--",
    "--bc\r\n",
    " --b\r\n",
    "text--b--more\r\n",
    "=C3=BC=\r\n",
    "SGVsbG8=\r\n",
    "SGVs*bG8\r\n",
    "\u{0}\r\n",
    "-- \r\n",
    "+ADw-\r\n",
    "=1B$B=\r\n",
];
const LABELS: &[&str] = &[
    "",
    "utf-8",
    "us-ascii",
    "utf-16le",
    "gb18030",
    "iso-2022-jp",
    "big5",
    "x-user-defined",
    "nobody",
    "windows-1258",
];

fn mail(random: &mut Random) -> Vec<u8> {
    let mut mail = Vec::new();
    for _ in 0..1 + random.below(6) {
        for _ in 0..random.below(7) {
            let end = random.of(&["\r\n", "\r\n", "\r\n", "\n", "\r", "\r\n "]);
            mail.extend(format!("{}: {}{end}", random.of(NAMES), random.of(VALUES)).bytes());
        }
        for _ in 0..random.below(9) {
            mail.extend(random.of(LINES).bytes());
        }
    }
    for _ in 0..random.below(5) {
        let at = random.below(mail.len() + 1);
        match random.below(4) {
            0 => mail.insert(at, random.next() as u8),
            1 => mail.truncate(at),
            2 if at < mail.len() => mail[at] = random.next() as u8,
            _ => {
                let to = (at + random.below(200)).min(mail.len());
                let again = mail[at..to].to_vec();
                mail.splice(at..at, again);
            }
        }
    }
    mail
}

/// Limits, and one record for the only key that the values above name.
fn keys(random: &mut Random) -> Vec<u8> {
    let record = random.of(&[
        "v=DKIM1; k=rsa; p=AAAA",
        "k=ed25519; p=11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo=",
        "p=",
        ";;;=",
        "",
    ]);
    let name = "k._domainkey.example.org.";
    let mut keys = Vec::new();
    for number in [1_000_000, 2000, 1, name.len()] {
        keys.extend((number as u32).to_le_bytes());
    }
    keys.extend(name.bytes());
    keys.extend(1u32.to_le_bytes());
    keys.extend((record.len() as u32).to_le_bytes());
    keys.extend(record.bytes());
    keys
}

fn number(name: &str) -> Option<u64> {
    std::env::var(name).ok()?.parse().ok()
}

#[test]
fn no_mail_breaks_it() {
    let first = number("SEED").unwrap_or(1);
    let rounds = number("ROUNDS").unwrap_or(30_000);
    let time = number("SECONDS").map(Duration::from_secs);
    let start = Instant::now();
    let (mut seed, mut read, mut slowest) = (first, 0, Duration::ZERO);
    while time.map_or(seed < first + rounds, |time| start.elapsed() < time) {
        let mut random = Random(seed);
        let mail = mail(&mut random);
        let now = Instant::now();
        let (result, memory) = cost(|| structure(&mail));
        assert!(
            memory < 100_000 + 100 * mail.len(),
            "seed {seed}: {memory} bytes"
        );
        match result {
            Ok(answer) => {
                read += 1;
                for part in check(&mail, &answer) {
                    ask_for_body(
                        &mut random,
                        seed,
                        &mail[part.body..part.end],
                        part.encoding,
                        &part.charset,
                    );
                }
            }
            Err(refusal) => assert_eq!(refusal, Refusal::Unreadable, "seed {seed}"),
        }
        for form in 0..4u32 {
            let extra = [
                &form.to_le_bytes()[..],
                &100u32.to_le_bytes(),
                random.of(LABELS).as_bytes(),
            ]
            .concat();
            assert!(answer(3, &mail, &extra).is_ok(), "seed {seed}");
        }
        assert_ne!(answer(4, &mail, &[]), Err(Refusal::Crashed), "seed {seed}");
        assert_ne!(
            answer(5, &mail, &keys(&mut random)),
            Err(Refusal::Crashed),
            "seed {seed}"
        );
        let text = String::from_utf8_lossy(&mail);
        assert!(answer(8, text.as_bytes(), &[]).is_ok(), "seed {seed}");
        assert_ne!(
            answer(random.below(12) as u32, &mail, &mail),
            Err(Refusal::Crashed),
            "seed {seed}"
        );
        slowest = slowest.max(now.elapsed());
        seed += 1;
    }
    println!(
        "{} mails, {read} of them read, slowest {slowest:?}, last seed {}",
        seed - first,
        seed - 1
    );
    assert!(slowest < Duration::from_secs(20), "{slowest:?}");
    if seed - first > 100 {
        assert!(
            read > (seed - first) / 2,
            "only {read} mails were read at all"
        );
    }
}

fn ask_for_body(random: &mut Random, seed: u64, body: &[u8], encoding: u32, charset: &str) {
    let label = if random.below(2) == 0 {
        charset
    } else {
        random.of(LABELS)
    };
    let longest = [16u32, 100, 1 << 20][random.below(3)];
    let extra = [
        &encoding.to_le_bytes()[..],
        &longest.to_le_bytes(),
        label.as_bytes(),
    ]
    .concat();
    let text = answer(1, body, &extra).unwrap_or_else(|refusal| panic!("seed {seed}: {refusal:?}"));
    let mut reader = support::Reader(&text);
    reader.number();
    reader.text();
    assert!(reader.text().len() <= longest as usize, "seed {seed}");
    assert!(
        answer(2, body, &encoding.to_le_bytes()).is_ok(),
        "seed {seed}"
    );
}
