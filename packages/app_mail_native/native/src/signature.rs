// SPDX-License-Identifier: AGPL-3.0-or-later
//! Checks DKIM signatures (RFC 6376) with mail-auth. Nothing here asks anybody:
//! the records of the keys are handed in, and a signature without one is
//! answered with the name under which its key would be.

use std::{borrow::Borrow, hash::Hash, time::Instant};

use mail_auth::{
    AuthenticatedMessage, DkimOutput, DkimResult, DnsCache, DnsError, Error, MessageAuthenticator,
    NoCache, Parameters, ResolverCache, TxtRecord,
    crypto::{Algorithm, CryptoError},
    dkim::{DkimError, DomainKey, Signature, VerifySignature},
    dns::TxtRecordParser,
};

use crate::{Answer, Refusal, bounds::Bounds, structure::places_of_headers};

/// What became of one signature. The numbers are part of the interface.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u32)]
pub enum State {
    Good = 0,
    /// All that can be seen without the key is right.
    NeedsKey = 1,
    /// The mail is not as it was signed, or was never signed with this key.
    Changed = 2,
    Expired = 3,
    /// The record of the key is none, or this key must not be used.
    BadKey = 4,
    Unreadable = 5,
}

/// The records under one name.
pub struct Key {
    pub name: String,
    pub records: Vec<Vec<u8>>,
}

/// What a reader sees, or what decides how the text is read.
const WATCHED: [&str; 19] = [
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
    "content-disposition",
    "list-id",
    "list-post",
    "list-unsubscribe",
    "list-unsubscribe-post",
    "resent-from",
];

/// RFC 8301, section 3.2: 1024 bits at least. A signature is as long as its key.
const SHORTEST_RSA: usize = 1024 / 8;

pub fn signatures(
    mail: &[u8],
    longest: usize,
    most_headers: usize,
    keys: &[Key],
) -> Result<Answer, Refusal> {
    if mail.len() > longest {
        return Err(Refusal::TooMuch);
    }
    let bounds = Bounds::of(mail);
    if !bounds.are_kept() {
        return Err(Refusal::TooMuch);
    }
    let message = AuthenticatedMessage::parse(mail).ok_or(Refusal::Unreadable)?;
    if message.headers().len() > most_headers {
        return Err(Refusal::TooMuch);
    }
    let keys = Keys(keys);
    let nobody = MessageAuthenticator::new(Default::default(), Default::default())
        .map_err(|_| Refusal::Crashed)?;
    let outputs =
        pollster::block_on(nobody.verify_dkim(Parameters::new(&message).with_cache(&keys)));
    let checked: Vec<_> = outputs
        .iter()
        .filter_map(|output| Some((output, output.signature()?)))
        .collect();
    let written = count(&message, "dkim-signature");

    let mut answer = Answer::default();
    answer.number(
        u32::from(is_read_alike(mail, &message))
            | u32::from(bounds.has_nul || bounds.mixed_line_ends) << 1,
    );
    answer.count(written.saturating_sub(checked.len()));
    answer.count(checked.len());
    for (output, signature) in checked {
        answer.number(state(output, signature, &keys) as u32);
        answer.text(&signature.d);
        answer.text(&signature.domain_key());
        let present: Vec<_> = WATCHED
            .into_iter()
            .map(|name| (name, count(&message, name)))
            .filter(|(_, here)| *here > 0)
            .collect();
        // The lowest ones are signed. One more on top belongs to nobody.
        let is_covered = |name: &str, here: usize| {
            signature
                .h
                .iter()
                .filter(|signed| signed.trim().eq_ignore_ascii_case(name))
                .count()
                >= here
        };
        for wanted in [true, false] {
            let names: Vec<_> = present
                .iter()
                .filter(|(name, here)| is_covered(name, *here) == wanted)
                .collect();
            answer.count(names.len());
            for (name, _) in names {
                answer.text(name);
            }
        }
    }
    Ok(answer)
}

fn count(message: &AuthenticatedMessage, name: &str) -> usize {
    message
        .headers()
        .iter()
        .filter(|(written, _)| written.trim_ascii().eq_ignore_ascii_case(name.as_bytes()))
        .count()
}

/// Whether the parser that everything else is read with sees the same headers in
/// the same places, and the same beginning of the text. If not, the signature
/// could be about other words than those that are shown.
fn is_read_alike(mail: &[u8], message: &AuthenticatedMessage) -> bool {
    let start = mail.as_ptr() as usize;
    let here = message.headers().iter().map(|(name, value)| {
        let value_start = value.as_ptr() as usize - start;
        (
            name.as_ptr() as usize - start,
            value_start,
            value_start + value.len(),
        )
    });
    places_of_headers(mail).is_some_and(|(headers, body)| {
        body == message.body_offset() && headers.into_iter().eq(here)
    })
}

fn state(output: &DkimOutput, signature: &Signature, keys: &Keys) -> State {
    // Somebody else signs for the domain: no DMARC knows that, and neither do we.
    if signature.atps.is_some() || output.is_atps() || !signature.domain_key().is_ascii() {
        return State::Unreadable;
    }
    let is_short = signature.a == Algorithm::RsaSha256 && signature.b.len() < SHORTEST_RSA;
    match output.result() {
        DkimResult::Pass if signature.l != 0 => State::Unreadable,
        DkimResult::Pass if is_short || !keys.can_be_used(&signature.domain_key()) => State::BadKey,
        DkimResult::Pass => State::Good,
        DkimResult::TempError(_) if is_short => State::BadKey,
        DkimResult::TempError(_) => State::NeedsKey,
        DkimResult::Neutral(Error::Dkim(DkimError::SignatureExpired)) => State::Expired,
        DkimResult::Neutral(Error::Dkim(DkimError::BodyHashMismatch))
        | DkimResult::Fail(Error::Crypto(CryptoError::FailedVerification)) => State::Changed,
        DkimResult::Fail(Error::Dkim(DkimError::AuidMismatch))
        | DkimResult::Neutral(_)
        | DkimResult::None => State::Unreadable,
        DkimResult::Fail(_) | DkimResult::PermError(_) => State::BadKey,
    }
}

/// The records that were handed in. It answers for every name, so the library
/// has nothing to ask for.
struct Keys<'a>(&'a [Key]);

impl Keys<'_> {
    fn can_be_used(&self, name: &str) -> bool {
        self.0
            .iter()
            .any(|key| key.name == name && is_for_mail(&key.records))
    }
}

/// Exactly one record that lets its key sign mails with SHA-256 for everybody at
/// the domain (RFC 6376, sections 3.6.1 and 6.1.2), and does not only try it out.
fn is_for_mail(records: &[Vec<u8>]) -> bool {
    let [record] = records else { return false };
    let Ok(record) = std::str::from_utf8(record) else {
        return false;
    };
    let lists = |tag: &str, words: &[&str]| {
        record
            .split(';')
            .filter_map(|part| part.split_once('='))
            .find(|(name, _)| name.trim().eq_ignore_ascii_case(tag))
            .map(|(_, list)| {
                list.split(':').any(|word| {
                    words
                        .iter()
                        .any(|one| word.trim().eq_ignore_ascii_case(one))
                })
            })
    };
    lists("s", &["*", "email"]) != Some(false)
        && lists("h", &["sha256"]) != Some(false)
        // Of the older RFC 4871: the only name before the @ that it is for.
        && lists("g", &["*"]) != Some(false)
        && lists("t", &["y"]) != Some(true)
}

impl ResolverCache<Box<str>, TxtRecord> for Keys<'_> {
    fn get<Q>(&self, name: &Q) -> Option<TxtRecord>
    where
        Box<str>: Borrow<Q>,
        Q: Hash + Eq + ?Sized,
    {
        let known = self.0.iter().find(|key| {
            let known: Box<str> = key.name.as_str().into();
            known.borrow() == name
        });
        Some(match known {
            Some(key) if is_for_mail(&key.records) => {
                match DomainKey::parse_records(&key.records) {
                    Ok(key) => key.into(),
                    Err(error) => TxtRecord::Error(error),
                }
            }
            Some(_) => TxtRecord::Error(Error::Dns(DnsError::InvalidRecordType)),
            None => TxtRecord::Error(Error::Dns(DnsError::Resolver("not handed in".into()))),
        })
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

impl DnsCache for Keys<'_> {
    type Txt = Self;
    type Mx = NoCache;
    type Ipv4 = NoCache;
    type Ipv6 = NoCache;
    type Ptr = NoCache;

    fn txt(&self) -> Option<&Self> {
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_counts_only_for_mail() {
        let one = |record: &str| is_for_mail(&[record.as_bytes().to_vec()]);
        for good in [
            "v=DKIM1; p=A",
            "p=A",
            "s=*; p=A",
            "s= x : Email ; p=A",
            "h=sha1:sha256;p=A",
            "g=*; p=A",
            "t=s; p=A",
        ] {
            assert!(one(good), "{good}");
        }
        for bad in [
            "s=other; p=A",
            "S=other; p=A",
            "h=sha1; p=A",
            "t=y; p=A",
            "t=s:y; p=A",
            "g=anna; p=A",
            "g=; p=A",
        ] {
            assert!(!one(bad), "{bad}");
        }
        assert!(!is_for_mail(&[]));
        assert!(!is_for_mail(&[b"p=A".to_vec(), b"p=B".to_vec()]));
        assert!(!is_for_mail(&[vec![0xFF]]));
    }
}
