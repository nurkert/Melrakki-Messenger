// SPDX-License-Identifier: AGPL-3.0-or-later
use hickory_proto::{
    op::{Message, MessageType, ResponseCode},
    rr::RData,
};

use crate::{Answer, Refusal};

/// What a name server has said. The numbers are part of the interface.
const FOUND: u32 = 0;
const NONE: u32 = 1;
const NO_ANSWER: u32 = 2;

/// Reads an answer as it came through the network, for the systems that hand it
/// out like that: the TXT records in it, each put together from its pieces.
pub fn txt_records(answer: &[u8], most: usize) -> Result<Answer, Refusal> {
    let mut result = Answer::default();
    let message = Message::from_vec(answer).map_err(|_| Refusal::Unreadable)?;
    if message.metadata.message_type != MessageType::Response || message.metadata.truncation {
        result.number(NO_ANSWER);
        result.count(0);
        return Ok(result);
    }
    let records: Vec<Vec<u8>> = message
        .answers
        .iter()
        .filter_map(|record| match &record.data {
            RData::TXT(txt) => Some(txt.txt_data.concat()),
            _ => None,
        })
        .take(most + 1)
        .collect();
    if records.len() > most {
        return Err(Refusal::TooMuch);
    }
    result.number(match message.metadata.response_code {
        ResponseCode::NoError if !records.is_empty() => FOUND,
        ResponseCode::NoError | ResponseCode::NXDomain => NONE,
        _ => NO_ANSWER,
    });
    result.count(records.len());
    for record in records {
        result.bytes(&record);
    }
    Ok(result)
}

/// The data of one TXT record, which is a row of pieces.
pub fn txt_pieces(data: &[u8]) -> Result<Vec<u8>, Refusal> {
    let mut all = Vec::with_capacity(data.len());
    let mut rest = data;
    while let Some((&length, tail)) = rest.split_first() {
        let (piece, tail) = tail
            .split_at_checked(length.into())
            .ok_or(Refusal::Unreadable)?;
        all.extend_from_slice(piece);
        rest = tail;
    }
    Ok(all)
}
