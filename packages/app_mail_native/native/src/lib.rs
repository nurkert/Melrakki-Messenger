// SPDX-License-Identifier: AGPL-3.0-or-later
//! Reads mails with established libraries. Bytes in, numbers and texts out.
//!
//! There is one question at a time, see [`ask`].
//! Nothing here opens a file, a connection or a thread, and nothing is printed.
#![deny(unsafe_code)]

mod answer;
#[allow(unsafe_code)]
pub mod ask;
mod bounds;
mod dns;
mod domain;
mod field;
mod lookalike;
mod part;
mod signature;
mod structure;

pub use answer::{Answer, Refusal};
pub use dns::{server_data, server_records, txt_pieces, txt_records};
pub use domain::domain;
pub use field::{Form, field};
pub use lookalike::looks;
pub use part::{bytes, text};
pub use signature::{Key, State, signatures};
pub use structure::{Limits, structure};
