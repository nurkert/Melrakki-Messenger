// SPDX-License-Identifier: AGPL-3.0-or-later
use mail_parser::{ContentType, HeaderForm, MessageParser, MessagePart, PartKind};

use crate::{Answer, Refusal, bounds::Bounds};

pub struct Limits {
    pub size: u32,
    pub depth: u32,
    pub parts: u32,
    /// Of the mail itself. The rest is only counted.
    pub headers: u32,
    pub head_only: bool,
}

/// What a sender can write into one value or type. Longer ones are cut here.
const LONGEST: usize = 4000;
const PARAMETERS: usize = 64;

/// Everything but `Content-…` stays as it is written: it is read by itself,
/// with limits of its own, only when somebody wants it.
fn parser(limits: &Limits) -> MessageParser {
    const PARSED: [&str; 34] = [
        "Subject",
        "Comments",
        "Content-Description",
        "Content-Location",
        "From",
        "To",
        "Cc",
        "Bcc",
        "Reply-To",
        "Sender",
        "Resent-To",
        "Resent-From",
        "Resent-Bcc",
        "Resent-Cc",
        "Resent-Sender",
        "List-Archive",
        "List-Help",
        "List-Id",
        "List-Owner",
        "List-Post",
        "List-Subscribe",
        "List-Unsubscribe",
        "Date",
        "Resent-Date",
        "Message-ID",
        "References",
        "In-Reply-To",
        "Return-Path",
        "Content-ID",
        "Resent-Message-ID",
        "Keywords",
        "Content-Language",
        "Received",
        "Content-Type",
    ];
    PARSED
        .into_iter()
        .fold(MessageParser::new(), |parser, name| {
            parser.header(name, HeaderForm::Raw)
        })
        .unknown_headers(HeaderForm::Raw)
        .max_depth(limits.depth as usize)
        .max_parts(limits.parts as usize)
        // Encoded mails within a mail are read by themselves, under the same limits.
        .max_encoded_nesting(0)
}

/// Up to the first empty line and with it: never less than the headers.
fn head_of(mail: &[u8]) -> &[u8] {
    let mut end = 0;
    for line in mail.split_inclusive(|&byte| byte == b'\n') {
        end += line.len();
        if line == b"\n" || line == b"\r\n" {
            break;
        }
    }
    &mail[..end]
}

/// Where the headers are, each from its name to its value and its end, and where
/// the text begins.
pub fn places_of_headers(mail: &[u8]) -> Option<(Vec<(usize, usize, usize)>, usize)> {
    let limits = Limits {
        size: u32::MAX,
        depth: 1,
        parts: 1,
        headers: u32::MAX,
        head_only: true,
    };
    let message = parser(&limits).parse_headers(mail)?;
    let root = message.root();
    let places = root
        .headers()
        .iter()
        .map(|header| {
            (
                header.offset_field() as usize,
                header.offset_start() as usize,
                header.offset_end() as usize,
            )
        })
        .collect();
    let body = root.parts().next()?.offset_body();
    Some((places, body as usize))
}

pub fn structure(mail: &[u8], limits: &Limits) -> Result<Answer, Refusal> {
    // What is too much in the body is no reason to know nothing of the headers.
    let mail = if limits.head_only {
        head_of(mail)
    } else {
        mail
    };
    if mail.len() > limits.size as usize {
        return Err(Refusal::TooMuch);
    }
    let bounds = Bounds::of(mail);
    if !bounds.are_kept() {
        return Err(Refusal::TooMuch);
    }
    let parser = parser(limits);
    let message = if limits.head_only {
        parser.parse_headers(mail)
    } else {
        parser.parse(mail)
    }
    .ok_or(Refusal::Unreadable)?;

    let mut answer = Answer::default();
    answer.number(u32::from(bounds.has_nul) | u32::from(bounds.mixed_line_ends) << 1);
    let root = message.root();
    let headers = root.headers();
    answer.count(headers.len());
    answer.count(headers.len().min(limits.headers as usize));
    for header in headers.iter().take(limits.headers as usize) {
        answer.text(cut(header.raw_name()));
        answer.number(header.offset_field());
        answer.number(header.offset_start());
        answer.number(header.offset_end());
    }

    // Parts of mails within the mail belong to those.
    let own: Vec<_> = root.parts().collect();
    answer.count(own.len());
    for part in own {
        write_part(&mut answer, &part);
    }
    Ok(answer)
}

fn write_part(answer: &mut Answer, part: &MessagePart<'_>) {
    answer.number(part.id());
    answer.number(part.parent().map_or(u32::MAX, |parent| parent.id()));
    answer.number(match part.kind() {
        PartKind::Text => 0,
        PartKind::Html => 1,
        PartKind::Binary | PartKind::InlineBinary => 2,
        PartKind::Multipart => 3,
        PartKind::Message(_) => 4,
    });
    answer.number(u8::from(part.encoding()).into());
    answer.number(part.flags().bits().into());
    answer.number(
        u32::from(part.in_text_body())
            | u32::from(part.in_html_body()) << 1
            | u32::from(part.is_attachment()) << 2
            | u32::from(part.has_known_transfer_encoding()) << 3,
    );
    answer.number(part.offset_header());
    answer.number(part.offset_body());
    answer.number(part.offset_end());
    let headers = part.headers();
    for name in [
        "Content-Type",
        "Content-Disposition",
        "Content-Transfer-Encoding",
    ] {
        answer.count(headers.all(name).count());
    }
    let id = headers.get("Content-ID");
    answer.maybe(
        id.map(|id| id.parse_as(HeaderForm::MessageIds))
            .as_ref()
            .and_then(|id| id.value().as_text())
            .map(cut),
    );
    write_type(answer, part.content_type());
    write_type(answer, part.content_disposition());
}

fn write_type(answer: &mut Answer, value: Option<ContentType<'_>>) {
    let Some(value) = value else {
        answer.text("");
        answer.text("");
        return answer.count(0);
    };
    answer.text(cut(value.ctype()));
    answer.text(cut(value.subtype().unwrap_or("")));
    let attributes: Vec<_> = value.attributes().take(PARAMETERS).collect();
    answer.count(attributes.len());
    for (name, value) in attributes {
        answer.text(cut(name));
        answer.text(cut(value));
    }
}

/// At a border between letters.
fn cut(text: &str) -> &str {
    &text[..text.floor_char_boundary(LONGEST)]
}
