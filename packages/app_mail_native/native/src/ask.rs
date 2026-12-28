// SPDX-License-Identifier: AGPL-3.0-or-later
//! The C interface, and the only place with `unsafe`.
//!
//! - The caller owns what it asks with. It is only read, and only during the call.
//! - The place for the answer comes from [`app_mail_new`] and belongs to this
//!   library, with everything in it. The caller gives it back once, through
//!   [`app_mail_give_back`]. It exists before the question is asked, so that a
//!   caller who is ended meanwhile can still have it given back.
//! - A panic ends here, as [`Refusal::Crashed`].

use std::{
    panic::{AssertUnwindSafe, catch_unwind, set_hook},
    ptr,
    sync::Once,
};

use crate::{
    Form, Key, Limits, Refusal, bytes, domain, field, looks, signatures, structure, text,
    txt_pieces, txt_records,
};

/// Where the answer lies. Empty after a refusal. The caller sees the first two.
#[repr(C)]
pub struct Given {
    pub data: *const u8,
    pub size: usize,
    /// What `data` points at.
    answer: Vec<u8>,
}

/// The questions.
const STRUCTURE: u32 = 0;
const TEXT: u32 = 1;
const BYTES: u32 = 2;
const FIELD: u32 = 3;
const DOMAIN: u32 = 4;
const SIGNATURES: u32 = 5;
const TXT_ANSWER: u32 = 6;
const TXT_PIECES: u32 = 7;
const LOOKS: u32 = 8;

/// Names of keys that are handed in with one question.
const KEYS: u32 = 16;

struct Extra<'a>(&'a [u8]);

impl<'a> Extra<'a> {
    fn number(&mut self) -> Result<u32, Refusal> {
        let (number, rest) = self.0.split_first_chunk().ok_or(Refusal::Unreadable)?;
        self.0 = rest;
        Ok(u32::from_le_bytes(*number))
    }

    fn bytes(&mut self) -> Result<&'a [u8], Refusal> {
        let size = self.number()? as usize;
        let (bytes, rest) = self.0.split_at_checked(size).ok_or(Refusal::Unreadable)?;
        self.0 = rest;
        Ok(bytes)
    }

    fn keys(&mut self) -> Result<Vec<Key>, Refusal> {
        let count = self.number()?;
        if count > KEYS {
            return Err(Refusal::TooMuch);
        }
        (0..count)
            .map(|_| {
                let name = utf8(self.bytes()?)?.to_owned();
                let records = self.number()?;
                // Each has at least its length, so this many cannot be a lie.
                if records as usize > self.0.len() / 4 {
                    return Err(Refusal::Unreadable);
                }
                let records = (0..records)
                    .map(|_| Ok(self.bytes()?.to_vec()))
                    .collect::<Result<_, _>>()?;
                Ok(Key { name, records })
            })
            .collect()
    }
}

fn utf8(bytes: &[u8]) -> Result<&str, Refusal> {
    std::str::from_utf8(bytes).map_err(|_| Refusal::Unreadable)
}

/// Runs `work`. A panic becomes [`Refusal::Crashed`], and nothing is printed: its
/// message can hold words of the mail.
fn guarded(work: impl FnOnce() -> Result<Vec<u8>, Refusal>) -> Result<Vec<u8>, Refusal> {
    static QUIET: Once = Once::new();
    QUIET.call_once(|| set_hook(Box::new(|_| {})));
    catch_unwind(AssertUnwindSafe(work)).unwrap_or(Err(Refusal::Crashed))
}

/// Answers a question without the C around it, so that tests and fuzzing go the same way.
pub fn answer(question: u32, input: &[u8], extra: &[u8]) -> Result<Vec<u8>, Refusal> {
    let mut extra = Extra(extra);
    guarded(|| {
        Ok(match question {
            STRUCTURE => {
                structure(
                    input,
                    &Limits {
                        size: extra.number()?,
                        depth: extra.number()?,
                        parts: extra.number()?,
                        headers: extra.number()?,
                        head_only: extra.number()? != 0,
                    },
                )?
                .0
            }
            TEXT => {
                let (encoding, longest) = (extra.number()?, extra.number()?);
                text(input, encoding, longest as usize, extra.0).0
            }
            BYTES => bytes(input, extra.number()?),
            FIELD => {
                let form = Form::from_number(extra.number()?).ok_or(Refusal::Unreadable)?;
                let most = extra.number()?;
                field(input, form, most as usize, extra.0).0
            }
            DOMAIN => domain(utf8(input)?).0,
            SIGNATURES => {
                let (longest, headers) = (extra.number()?, extra.number()?);
                signatures(input, longest as usize, headers as usize, &extra.keys()?)?.0
            }
            TXT_ANSWER => txt_records(input, extra.number()? as usize)?.0,
            TXT_PIECES => txt_pieces(input)?,
            LOOKS => looks(utf8(input)?).0,
            _ => return Err(Refusal::Unreadable),
        })
    })
}

unsafe fn slice<'a>(data: *const u8, size: usize) -> &'a [u8] {
    if data.is_null() || size == 0 {
        return &[];
    }
    // SAFETY: the caller promises that `data` holds `size` bytes during the call.
    unsafe { std::slice::from_raw_parts(data, size) }
}

#[unsafe(no_mangle)]
pub extern "C" fn app_mail_new() -> *mut Given {
    Box::into_raw(Box::new(Given {
        data: ptr::null(),
        size: 0,
        answer: Vec::new(),
    }))
}

/// Returns 0 and puts the answer into `given`, or returns a [`Refusal`].
///
/// # Safety
/// `input` and `extra` hold as many bytes as said, or are null. `given` comes from
/// [`app_mail_new`], was not given back, and nobody else uses it during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_ask(
    question: u32,
    input: *const u8,
    size: usize,
    extra: *const u8,
    extra_size: usize,
    given: *mut Given,
) -> u32 {
    // SAFETY: as promised by the caller.
    let result = unsafe { answer(question, slice(input, size), slice(extra, extra_size)) };
    let (state, answer) = match result {
        Ok(answer) => (0, answer),
        Err(refusal) => (refusal as u32, Vec::new()),
    };
    // SAFETY: as promised by the caller.
    let given = unsafe { &mut *given };
    given.answer = answer;
    given.data = given.answer.as_ptr();
    given.size = given.answer.len();
    state
}

/// # Safety
/// Only with what [`app_mail_new`] gave, once each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_give_back(given: *mut Given) {
    // SAFETY: this is the box that was given away above.
    drop(unsafe { Box::from_raw(given) });
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The way Dart goes, for the address sanitizer. One place, asked three times.
    #[test]
    fn a_place_can_be_asked_again_and_is_given_back() {
        let text = b"example.org";
        let given = app_mail_new();
        // SAFETY: `given` is used here only, and `text` lives longer than the calls.
        unsafe {
            for (question, size, state) in [(DOMAIN, 11, 0), (99, 11, 2), (DOMAIN, 0, 0)] {
                let said = app_mail_ask(question, text.as_ptr(), size, ptr::null(), 0, given);
                assert_eq!(said, state);
                assert_eq!((*given).size == 0, state != 0);
                assert_eq!(slice((*given).data, (*given).size), (*given).answer);
            }
            app_mail_give_back(given);
        }
    }

    fn panics() {
        let result = guarded(|| panic!("ZEBRA"));
        assert_eq!(result, Err(Refusal::Crashed));
    }

    /// Looks at what this very test writes, in a process of its own.
    #[test]
    fn a_panic_ends_here_and_says_nothing() {
        const INSIDE: &str = "APP_MAIL_PANIC";
        if std::env::var_os(INSIDE).is_some() {
            return panics();
        }
        let again = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["a_panic_ends_here", "--nocapture"])
            .env(INSIDE, "1")
            .output()
            .unwrap();
        assert!(again.status.success());
        for written in [again.stdout, again.stderr] {
            assert!(!String::from_utf8_lossy(&written).contains("ZEBRA"));
        }
    }
}
