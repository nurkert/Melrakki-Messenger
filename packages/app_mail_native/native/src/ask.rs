// SPDX-License-Identifier: AGPL-3.0-or-later
//! The C interface, and the only place with `unsafe`.
//!
//! - The caller owns what it asks with. It is only read, and only during the call.
//! - The answer belongs to this library. The caller gives it back once, with
//!   the same two numbers, through [`app_mail_give_back`].
//! - A panic ends here, as [`Refusal::Crashed`].

use std::{
    panic::{AssertUnwindSafe, catch_unwind, set_hook},
    ptr,
    sync::Once,
};

use crate::{Form, Limits, Refusal, bytes, domain, field, structure, text};

/// Where the answer lies. Empty after a refusal.
#[repr(C)]
pub struct Given {
    pub data: *mut u8,
    pub size: usize,
}

/// The questions. 5 is kept for the check of DKIM signatures.
const STRUCTURE: u32 = 0;
const TEXT: u32 = 1;
const BYTES: u32 = 2;
const FIELD: u32 = 3;
const DOMAIN: u32 = 4;

struct Extra<'a>(&'a [u8]);

impl<'a> Extra<'a> {
    fn number(&mut self) -> Result<u32, Refusal> {
        let (number, rest) = self.0.split_first_chunk().ok_or(Refusal::Unreadable)?;
        self.0 = rest;
        Ok(u32::from_le_bytes(*number))
    }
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
            DOMAIN => domain(std::str::from_utf8(input).map_err(|_| Refusal::Unreadable)?).0,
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

/// Returns 0 and writes the answer to `given`, or returns a [`Refusal`].
///
/// # Safety
/// `input` and `extra` hold as many bytes as said, or are null. `given` can be written to.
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
    let (state, given_now) = match result {
        Ok(answer) => {
            let answer = answer.into_boxed_slice();
            let size = answer.len();
            let data = Box::into_raw(answer).cast();
            (0, Given { data, size })
        }
        Err(refusal) => (
            refusal as u32,
            Given {
                data: ptr::null_mut(),
                size: 0,
            },
        ),
    };
    // SAFETY: as promised by the caller.
    unsafe { given.write(given_now) };
    state
}

/// # Safety
/// Only with an answer of [`app_mail_ask`], once each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_give_back(data: *mut u8, size: usize) {
    if !data.is_null() {
        // SAFETY: this is the box that was given away above, of the same size.
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(data, size)) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
