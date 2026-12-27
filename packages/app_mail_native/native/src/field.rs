// SPDX-License-Identifier: AGPL-3.0-or-later
use std::borrow::Cow;

use encoding_rs::Encoding as Charset;
use mail_parser::HeaderForm;

use crate::{Answer, part::guessed};

/// How the value of a header is read. The numbers are part of the interface.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Form {
    Text,
    Addresses,
    Ids,
    Date,
}

impl Form {
    pub fn from_number(number: u32) -> Option<Self> {
        [Form::Text, Form::Addresses, Form::Ids, Form::Date]
            .get(number as usize)
            .copied()
    }
}

/// Reads one value, the bytes behind the colon. Of a list at most `most` come
/// back, with the number of all.
///
/// Letters that are not encoded should be UTF-8. If they are not, the character
/// set of the text is the best guess, as other mail programs do it.
pub fn field(value: &[u8], form: Form, most: usize, label: &[u8]) -> Answer {
    let value: Cow<'_, [u8]> = if std::str::from_utf8(value).is_ok() {
        value.into()
    } else {
        let charset = Charset::for_label_no_replacement(label)
            .filter(|charset| charset.is_ascii_compatible() && *charset != encoding_rs::UTF_8)
            .unwrap_or_else(|| guessed(value));
        let text = charset.decode_without_bom_handling(value).0;
        text.into_owned().into_bytes().into()
    };
    let mut answer = Answer::default();
    match form {
        Form::Text => {
            answer.text(
                HeaderForm::Text
                    .parse(&value)
                    .value()
                    .as_text()
                    .unwrap_or(""),
            );
        }
        Form::Date => {
            let parsed = HeaderForm::Date.parse(&value);
            let date = parsed.value().as_datetime().filter(|date| date.is_valid());
            answer.number(date.is_some().into());
            let seconds = date.map_or(0, |date| date.to_timestamp());
            answer.0.extend_from_slice(&seconds.to_le_bytes());
        }
        Form::Ids => {
            let parsed = HeaderForm::MessageIds.parse(&value);
            let ids: Vec<_> = parsed
                .value()
                .as_text_list()
                .map(|ids| ids.iter().collect())
                .unwrap_or_default();
            answer.count(ids.len());
            answer.count(ids.len().min(most));
            for id in ids.into_iter().take(most) {
                answer.text(id);
            }
        }
        Form::Addresses => {
            let parsed = HeaderForm::Addresses.parse(&value);
            let list = parsed.value().as_address();
            let count = list.map_or(0, |list| list.mailboxes().count());
            answer.count(count);
            answer.number(list.is_some_and(|list| list.has_groups()).into());
            answer.count(count.min(most));
            for mailbox in list.iter().flat_map(|list| list.mailboxes()).take(most) {
                answer.maybe(mailbox.name());
                answer.maybe(mailbox.address());
            }
        }
    }
    answer
}
