// SPDX-License-Identifier: AGPL-3.0-or-later
//! Three questions from Dart: bytes in, JSON out. Established libraries do the work.
//! Nothing here can reach the network: a key that was not handed in is only named.
use std::{
    borrow::Borrow,
    collections::BTreeMap,
    ffi::{CString, c_char},
    hash::Hash,
    sync::Mutex,
    time::Instant,
};

use mail_auth::{
    AuthenticatedMessage, DkimResult, DnsError, Error, MessageAuthenticator, Parameters,
    crypto::Algorithm,
    dkim::{Canonicalization, DkimError, DomainKey},
    dns::{DnsCache, NoCache, ResolverCache, TxtRecord, TxtRecordParser},
};
use serde_json::{Value, json};

/// The keys that were handed in, and the names that were asked for without one.
struct Keys {
    known: BTreeMap<String, Vec<Vec<u8>>>,
    missing: Mutex<Vec<String>>,
}

impl ResolverCache<Box<str>, TxtRecord> for Keys {
    fn get<Q>(&self, name: &Q) -> Option<TxtRecord>
    where
        Box<str>: Borrow<Q>,
        Q: Hash + Eq + ?Sized,
    {
        // The name itself cannot be read from Q, but it can be compared.
        for (known, records) in &self.known {
            let boxed: Box<str> = known.as_str().into();
            if boxed.borrow() == name {
                return Some(match DomainKey::parse_records(records) {
                    Ok(key) => key.into(),
                    Err(error) => TxtRecord::Error(error),
                });
            }
        }
        // Without this answer the library would go and ask.
        Some(TxtRecord::Error(Error::Dns(DnsError::Resolver(
            "not handed in".into(),
        ))))
    }
    fn remove<Q>(&self, _: &Q) -> Option<TxtRecord>
    where
        Box<str>: Borrow<Q>,
        Q: Hash + Eq + ?Sized,
    {
        None
    }
    fn insert(&self, _: Box<str>, _: TxtRecord, _: Instant) {}
}

impl DnsCache for Keys {
    type Txt = Keys;
    type Mx = NoCache;
    type Ipv4 = NoCache;
    type Ipv6 = NoCache;
    type Ptr = NoCache;
    fn txt(&self) -> Option<&Keys> {
        Some(self)
    }
    fn mx(&self) -> Option<&NoCache> {
        None
    }
    fn ipv4(&self) -> Option<&NoCache> {
        None
    }
    fn ipv6(&self) -> Option<&NoCache> {
        None
    }
    fn ptr(&self) -> Option<&NoCache> {
        None
    }
}

/// The headers that a reader sees or that decide how the body is read.
const SHOWN: [&str; 14] = [
    "from",
    "sender",
    "reply-to",
    "to",
    "cc",
    "subject",
    "date",
    "message-id",
    "in-reply-to",
    "references",
    "mime-version",
    "content-type",
    "content-transfer-encoding",
    "list-unsubscribe",
];

/// Those of them that stand in the mail more often than the signature names them. Whoever
/// passed the mail on can have written them, and the signature is good all the same.
fn uncovered(message: &AuthenticatedMessage, signed: &[String]) -> Vec<&'static str> {
    SHOWN
        .into_iter()
        .filter(|name| {
            let here = message
                .headers()
                .iter()
                .filter(|(n, _)| n.trim_ascii().eq_ignore_ascii_case(name.as_bytes()))
                .count();
            here > signed
                .iter()
                .filter(|s| s.trim().eq_ignore_ascii_case(name))
                .count()
        })
        .collect()
}

/// Whether the list in one tag of a key record holds one of these words; `None` without the tag.
fn lists(record: &str, tag: &str, words: &[&str]) -> Option<bool> {
    record
        .split(';')
        .filter_map(|part| part.split_once('='))
        .find(|(name, _)| name.trim() == tag)
        .map(|(_, list)| {
            list.split(':')
                .any(|word| words.iter().any(|w| word.trim().eq_ignore_ascii_case(w)))
        })
}

/// RFC 6376 (3.6.1 and 6.1.2) says to ignore a key that is not for mail, such as those for
/// reports about TLS, or not for SHA-256. mail-auth 0.17.1 reads both tags and does not mind.
fn for_mail(record: &str) -> bool {
    lists(record, "s", &["*", "email"]) != Some(false)
        && lists(record, "h", &["sha256"]) != Some(false)
}

fn dkim(mail: &[u8], keys: &Value) -> Value {
    let Some(message) = AuthenticatedMessage::parse_with_opts(mail, None, true) else {
        return json!({"signatures": []});
    };
    let mut known = BTreeMap::new();
    for (name, records) in keys.as_object().into_iter().flatten() {
        let records = records
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .filter(|record| for_mail(record));
        known.insert(
            name.clone(),
            records.map(|r| r.as_bytes().to_vec()).collect(),
        );
    }
    // A domain that only tries DKIM out asks to be treated as if the mail were not signed.
    let testing: Vec<_> = keys
        .as_object()
        .into_iter()
        .flatten()
        .filter(|(_, records)| {
            let mut all = records.as_array().into_iter().flatten();
            all.any(|r| lists(r.as_str().unwrap_or(""), "t", &["y"]) == Some(true))
        })
        .map(|(name, _)| name.clone())
        .collect();
    let keys = Keys {
        known,
        missing: Mutex::new(vec![]),
    };
    let nowhere = MessageAuthenticator::new(Default::default(), Default::default()).unwrap();
    let results =
        pollster::block_on(nowhere.verify_dkim(Parameters::new(&message).with_cache(&keys)));
    let signatures: Vec<_> = results
        .iter()
        .map(|output| {
            let (result, why) = match output.result() {
                DkimResult::Pass => ("pass", None),
                DkimResult::Fail(e) => ("fail", Some(e)),
                DkimResult::Neutral(e) => ("neutral", Some(e)),
                DkimResult::PermError(e) => ("permanent error", Some(e)),
                DkimResult::TempError(e) => ("no key", Some(e)),
                DkimResult::None => ("none", None),
            };
            let signature = output.signature();
            // RFC 8301: a shorter RSA key counts as none. mail-auth checks this only when it is
            // built with aws-lc. The signature is as long as the key.
            let short = signature.is_some_and(|s| s.a == Algorithm::RsaSha256 && s.b.len() < 128);
            let name = signature.map(|s| format!("{}._domainkey.{}.", s.s, s.d));
            let result = match result {
                "pass" if short => "short key",
                "pass" if name.as_ref().is_some_and(|n| testing.contains(n)) => "testing",
                other => other,
            };
            if result == "no key" {
                keys.missing.lock().unwrap().extend(name);
            }
            json!({
                "result": result,
                "why": why.map(|e| match e {
                    Error::Dkim(DkimError::BodyHashMismatch) => "body changed".into(),
                    other => format!("{other:?}").chars().take(60).collect::<String>(),
                }),
                "domain": signature.map(|s| &s.d),
                "headers": signature.map(|s| &s.h),
                "uncovered": signature.map(|s| uncovered(&message, &s.h)),
                "simple": signature.map(|s| s.cb == Canonicalization::Simple),
                "atps": output.is_atps(),
            })
        })
        .collect();
    json!({"signatures": signatures, "missing": *keys.missing.lock().unwrap(), "from headers": message.headers().iter().filter(|(name, _)| name.trim_ascii().eq_ignore_ascii_case(b"from")).count()})
}

fn domain(name: &str) -> Value {
    // As browsers do it; an address with a name that fails is shown, but not converted.
    let ascii = idna::domain_to_ascii_strict(name).ok();
    let own = ascii.as_deref().and_then(|a| psl::domain_str(a));
    json!({
        "ascii": ascii,
        "unicode": idna::domain_to_unicode(name).0,
        "registrable": own,
        // Without a rule in the list the last word counts as one, which says nothing.
        "listed": ascii.as_deref().and_then(|a| psl::suffix(a.as_bytes())).map(|s| s.is_known()),
    })
}

fn decode(label: &str, bytes: &[u8]) -> Value {
    match encoding_rs::Encoding::for_label(label.as_bytes()) {
        None => Value::Null,
        Some(encoding) => {
            let (text, used, broken) = encoding.decode(bytes);
            json!({"text": text, "encoding": used.name(), "broken": broken})
        }
    }
}

/// Only to compare how mails are read: mail-parser comes along with mail-auth.
fn read(mail: &[u8]) -> Value {
    let Some(message) = mail_parser::MessageParser::default().parse(mail) else {
        return Value::Null;
    };
    let from: Vec<_> = message
        .from()
        .map(|all| {
            all.mailboxes()
                .map(|a| json!([a.name(), a.address()]))
                .collect()
        })
        .unwrap_or_default();
    // What stands in the parts, without those that only hold others or a whole mail.
    let leaves: Vec<_> = message
        .root()
        .parts()
        .filter(|part| !part.is_multipart() && !part.is_message())
        .map(|part| json!([part.text(), part.attachment_name(), part.decoded().len()]))
        .collect();
    json!({"from": from, "subject": message.subject(), "parts": message.parts().len(), "text": message.body_text(0), "leaves": leaves})
}

/// What: 0 DKIM with JSON {name: [records]}, 1 a domain, 2 bytes with the name of their
/// character set, 3 a mail. The answer goes back through [`mail_checks_free`]; null means a crash was caught.
///
/// # Safety
/// Both pointers must hold the given number of bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mail_checks_ask(
    what: u32,
    data: *const u8,
    size: usize,
    more: *const u8,
    more_size: usize,
) -> *mut c_char {
    let (data, more) = unsafe {
        (
            std::slice::from_raw_parts(data, size),
            std::slice::from_raw_parts(more, more_size),
        )
    };
    let answer = std::panic::catch_unwind(|| match what {
        0 => dkim(data, &serde_json::from_slice(more).unwrap_or(Value::Null)),
        1 => domain(&String::from_utf8_lossy(data)),
        3 => read(data),
        _ => decode(&String::from_utf8_lossy(more), data),
    });
    match answer
        .ok()
        .and_then(|value| CString::new(value.to_string()).ok())
    {
        Some(text) => text.into_raw(),
        None => std::ptr::null_mut(),
    }
}

/// # Safety
/// Only for answers of [`mail_checks_ask`], once each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mail_checks_free(answer: *mut c_char) {
    if !answer.is_null() {
        drop(unsafe { CString::from_raw(answer) });
    }
}
