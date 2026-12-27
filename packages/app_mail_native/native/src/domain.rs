// SPDX-License-Identifier: AGPL-3.0-or-later
use crate::Answer;

/// The name for the network, the name for people, and the part of it that
/// somebody has registered.
pub fn domain(name: &str) -> Answer {
    let ascii = idna::domain_to_ascii_strict(name).ok();
    // A name that no rule of the list knows, such as "localhost", has no owner.
    let owned = ascii
        .as_deref()
        .filter(|name| psl::suffix(name.as_bytes()).is_some_and(|suffix| suffix.is_known()));
    let (shown, result) = idna::domain_to_unicode(name);
    let mut answer = Answer::default();
    answer.maybe(ascii.as_deref());
    answer.maybe(result.is_ok().then_some(shown.as_str()));
    answer.maybe(owned.and_then(psl::domain_str));
    answer
}
