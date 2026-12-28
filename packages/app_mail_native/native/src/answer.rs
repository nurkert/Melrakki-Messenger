// SPDX-License-Identifier: AGPL-3.0-or-later

/// Why there is no answer. The numbers are part of the interface.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u32)]
pub enum Refusal {
    /// More than the limits of the question allow.
    TooMuch = 1,
    /// Not a mail at all, or a question that does not exist.
    Unreadable = 2,
    /// A panic was caught.
    Crashed = 3,
}

/// Numbers of 32 bits, little-endian, and texts in UTF-8 behind their length.
#[derive(Debug, Default)]
pub struct Answer(pub Vec<u8>);

impl Answer {
    pub fn number(&mut self, number: u32) {
        self.0.extend_from_slice(&number.to_le_bytes());
    }

    pub fn count(&mut self, count: usize) {
        self.number(u32::try_from(count).unwrap_or(u32::MAX));
    }

    pub fn bytes(&mut self, bytes: &[u8]) {
        self.count(bytes.len());
        self.0.extend_from_slice(bytes);
    }

    pub fn text(&mut self, text: &str) {
        self.bytes(text.as_bytes());
    }

    /// An empty text and none are told apart.
    pub fn maybe(&mut self, text: Option<&str>) {
        self.number(text.is_some().into());
        if let Some(text) = text {
            self.text(text);
        }
    }
}
