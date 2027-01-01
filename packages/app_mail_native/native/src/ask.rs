// SPDX-License-Identifier: AGPL-3.0-or-later
//! The C interface, and the only place with `unsafe`.
//!
//! - All memory belongs to a [`Room`]: what is asked with, and the answers. A
//!   caller who may be ended in the middle of its work gets the room of somebody
//!   else, who closes it afterwards, and nothing is left behind. So the caller
//!   needs no finalizers: Dart 3.14 can crash when an isolate is ended while it
//!   makes one.
//! - One thread at a time uses a room.
//! - What is asked with is only read, and only during the call.
//! - A panic ends here, as [`Refusal::Crashed`].

use std::{
    panic::{AssertUnwindSafe, catch_unwind, set_hook},
    ptr,
    sync::Once,
};

use crate::{
    Form, Key, Limits, Refusal, bytes, domain, field, looks, server_data, server_records,
    signatures, structure, text, txt_pieces, txt_records,
};

/// Where the answer lies. Empty after a refusal. The caller sees the first two.
#[repr(C)]
pub struct Given {
    pub data: *const u8,
    pub size: usize,
    /// What `data` points at.
    answer: Vec<u8>,
}

/// Owns what one caller has here. Both lists are short, and what was put in last
/// is taken out first.
#[derive(Default)]
pub struct Room {
    copies: Vec<Vec<u8>>,
    /// Each comes from a box, which only [`free_place`] makes of it again. Kept as
    /// boxes, moving one would take the right to use it from the caller.
    places: Vec<*mut Given>,
}

impl Drop for Room {
    fn drop(&mut self) {
        for place in self.places.drain(..) {
            // SAFETY: it is out of the list now.
            unsafe { free_place(place) };
        }
    }
}

/// # Safety
/// `place` comes from the list of a [`Room`] and is not in it any more.
unsafe fn free_place(place: *mut Given) {
    // SAFETY: only [`app_mail_new`] puts something into the list, from a box.
    drop(unsafe { Box::from_raw(place) });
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
const SERVER_ANSWER: u32 = 9;
const SERVER_DATA: u32 = 10;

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
            SERVER_ANSWER => {
                let (kind, most) = (extra.number()?, extra.number()?);
                server_records(input, kind, most as usize)?.0
            }
            SERVER_DATA => server_data(input, extra.number()?)?.0,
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
pub extern "C" fn app_mail_open_room() -> *mut Room {
    Box::into_raw(Box::<Room>::default())
}

/// Frees everything that is still in it.
///
/// # Safety
/// `room` comes from [`app_mail_open_room`]. Neither it nor anything of it is used
/// again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_close_room(room: *mut Room) {
    // SAFETY: this is the box that was given away above.
    drop(unsafe { Box::from_raw(room) });
}

/// `size` bytes for the caller to fill. Null if there is no memory for them.
///
/// # Safety
/// `room` is open, and nobody else uses it during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_new_copy(room: *mut Room, size: usize) -> *mut u8 {
    let mut copy = Vec::new();
    // One byte more, so that each has an address of its own.
    let Some(room_for) = size.checked_add(1) else {
        return ptr::null_mut();
    };
    if copy.try_reserve_exact(room_for).is_err() {
        return ptr::null_mut();
    }
    copy.resize(room_for, 0);
    let data = copy.as_mut_ptr();
    // SAFETY: as promised by the caller.
    unsafe { &mut *room }.copies.push(copy);
    data
}

/// # Safety
/// `room` is open, and nobody else uses it during the call. `copy` is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_free_copy(room: *mut Room, copy: *const u8) {
    // SAFETY: as promised by the caller.
    let copies = &mut unsafe { &mut *room }.copies;
    if let Some(at) = copies.iter().rposition(|one| one.as_ptr() == copy) {
        copies.swap_remove(at);
    }
}

/// # Safety
/// `room` is open, and nobody else uses it during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_new(room: *mut Room) -> *mut Given {
    let place = Box::into_raw(Box::new(Given {
        data: ptr::null(),
        size: 0,
        answer: Vec::new(),
    }));
    // SAFETY: as promised by the caller.
    unsafe { &mut *room }.places.push(place);
    place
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
/// `room` is open, and nobody else uses it during the call. `given` is not used
/// again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn app_mail_give_back(room: *mut Room, given: *const Given) {
    // SAFETY: as promised by the caller.
    let places = &mut unsafe { &mut *room }.places;
    if let Some(at) = places.iter().rposition(|one| ptr::eq(*one, given)) {
        // SAFETY: it is out of the list now.
        unsafe { free_place(places.swap_remove(at)) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The way Dart goes, for the address sanitizer. One place, asked three times.
    /// The second round leaves everything to the room, as after an isolate that
    /// was ended.
    #[test]
    fn a_room_frees_what_was_not_given_back() {
        for gives_back in [true, false] {
            let text = b"example.org";
            let room = app_mail_open_room();
            // SAFETY: only this test uses the room, and nothing of it afterwards.
            unsafe {
                let copy = app_mail_new_copy(room, text.len());
                let empty = app_mail_new_copy(room, 0);
                assert_ne!(copy, empty);
                ptr::copy_nonoverlapping(text.as_ptr(), copy, text.len());
                let given = app_mail_new(room);
                for (question, size, state) in [(DOMAIN, 11, 0), (99, 11, 2), (DOMAIN, 0, 0)] {
                    let said = app_mail_ask(question, copy, size, empty, 0, given);
                    assert_eq!(said, state);
                    assert_eq!((*given).size == 0, state != 0);
                    assert_eq!(slice((*given).data, (*given).size), (*given).answer);
                }
                if gives_back {
                    app_mail_give_back(room, given);
                    app_mail_free_copy(room, copy);
                    app_mail_free_copy(room, empty);
                    let Room { copies, places } = &*room;
                    assert!(copies.is_empty() && places.is_empty());
                }
                app_mail_close_room(room);
            }
        }
    }

    #[test]
    fn a_copy_without_memory_is_refused() {
        let room = app_mail_open_room();
        // SAFETY: only this test uses the room, and nothing of it afterwards.
        unsafe {
            for size in [usize::MAX, usize::MAX / 2 + 1] {
                assert!(app_mail_new_copy(room, size).is_null());
            }
            app_mail_close_room(room);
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
