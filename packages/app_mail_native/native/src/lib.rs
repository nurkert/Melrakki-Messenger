// SPDX-License-Identifier: AGPL-3.0-or-later
//! Reads mails with established libraries. Bytes in, numbers and texts out.
//!
//! There is one function to ask and one to give the answer back, see [`ask`].
//! Nothing here opens a file, a connection or a thread, and nothing is printed.
#![deny(unsafe_code)]

mod answer;
#[allow(unsafe_code)]
pub mod ask;
mod bounds;
mod domain;
mod field;
mod part;
mod structure;

pub use answer::{Answer, Refusal};
pub use domain::domain;
pub use field::{Form, field};
pub use part::{bytes, text};
pub use structure::{Limits, structure};
