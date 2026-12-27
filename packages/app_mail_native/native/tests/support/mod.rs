// SPDX-License-Identifier: AGPL-3.0-or-later
#![allow(dead_code)]

use std::{
    alloc::{GlobalAlloc, Layout, System},
    sync::{
        Mutex,
        atomic::{AtomicUsize, Ordering::Relaxed},
    },
};

use app_mail_native::{Refusal, ask::answer};

/// Counts what is in use, and the most that ever was.
pub struct Counting;

/// For tests that measure: what others need at the same time would count as well.
pub static ALONE: Mutex<()> = Mutex::new(());

static USED: AtomicUsize = AtomicUsize::new(0);
static MOST: AtomicUsize = AtomicUsize::new(0);

// SAFETY: hands everything on to the allocator of the system.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        MOST.fetch_max(
            USED.fetch_add(layout.size(), Relaxed) + layout.size(),
            Relaxed,
        );
        // SAFETY: as the caller promises.
        unsafe { System.alloc(layout) }
    }
    unsafe fn dealloc(&self, data: *mut u8, layout: Layout) {
        USED.fetch_sub(layout.size(), Relaxed);
        // SAFETY: as the caller promises.
        unsafe { System.dealloc(data, layout) }
    }
}

/// What a call costs at its worst, in bytes, on top of what was there before.
pub fn cost<T>(call: impl FnOnce() -> T) -> (T, usize) {
    let before = USED.load(Relaxed);
    MOST.store(before, Relaxed);
    let result = call();
    (result, MOST.load(Relaxed) - before)
}

pub const PARTS: u32 = 500;
pub const HEADERS: u32 = 2000;

pub fn limits(size: usize) -> Vec<u8> {
    [size as u32, 32, PARTS, HEADERS, 0]
        .iter()
        .flat_map(|number| number.to_le_bytes())
        .collect()
}

pub fn structure(mail: &[u8]) -> Result<Vec<u8>, Refusal> {
    answer(0, mail, &limits(mail.len()))
}

/// Reads an answer as Dart does, and fails where it is not as agreed.
pub struct Reader<'a>(pub &'a [u8]);

impl<'a> Reader<'a> {
    pub fn number(&mut self) -> u32 {
        let (number, rest) = self.0.split_first_chunk().expect("a number");
        self.0 = rest;
        u32::from_le_bytes(*number)
    }
    pub fn text(&mut self) -> &'a str {
        let size = self.number() as usize;
        let (text, rest) = self.0.split_at(size);
        self.0 = rest;
        std::str::from_utf8(text).expect("UTF-8")
    }
    pub fn maybe(&mut self) -> Option<&'a str> {
        (self.number() == 1).then(|| self.text())
    }
}

#[derive(Debug)]
pub struct Part {
    pub kind: u32,
    pub encoding: u32,
    pub body: usize,
    pub end: usize,
    pub charset: String,
}

/// Every number has to be a place inside of the mail.
pub fn check(mail: &[u8], answer: &[u8]) -> Vec<Part> {
    let mut reader = Reader(answer);
    reader.number();
    let all = reader.number();
    let given = reader.number();
    assert!(given <= all && given <= HEADERS);
    for _ in 0..given {
        reader.text();
        let (field, start, end) = (reader.number(), reader.number(), reader.number());
        assert!(field <= start && start <= end && end as usize <= mail.len());
    }
    let count = reader.number();
    assert!(count <= PARTS);
    let mut parts = vec![];
    for _ in 0..count {
        reader.number();
        reader.number();
        let kind = reader.number();
        let encoding = reader.number();
        reader.number();
        reader.number();
        let (header, body, end) = (reader.number(), reader.number(), reader.number());
        assert!(header <= body && body <= end && end as usize <= mail.len());
        for _ in 0..3 {
            reader.number();
        }
        reader.maybe();
        let mut charset = String::new();
        for _ in 0..2 {
            reader.text();
            reader.text();
            for _ in 0..reader.number() {
                let (name, value) = (reader.text(), reader.text());
                if name == "charset" {
                    charset = value.to_owned();
                }
            }
        }
        parts.push(Part {
            kind,
            encoding,
            body: body as usize,
            end: end as usize,
            charset,
        });
    }
    assert!(reader.0.is_empty());
    parts
}
