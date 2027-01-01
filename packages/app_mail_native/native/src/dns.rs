// SPDX-License-Identifier: AGPL-3.0-or-later
use hickory_proto::{
    op::{Message, MessageType, ResponseCode},
    rr::{RData, RecordType},
    serialize::binary::{BinDecoder, Restrict},
};

use crate::{Answer, Refusal};

/// What a name server has said. The numbers are part of the interface.
const FOUND: u32 = 0;
const NONE: u32 = 1;
const NO_ANSWER: u32 = 2;

/// Reads an answer as it came through the network, for the systems that hand it
/// out like that: the TXT records in it, each put together from its pieces.
pub fn txt_records(answer: &[u8], most: usize) -> Result<Answer, Refusal> {
    records(answer, most, |data| match data {
        RData::TXT(txt) => Some(txt.txt_data.concat()),
        _ => None,
    })
}

/// The same for the records of the type `kind` that name servers: who takes mail
/// for a domain (MX) and where a service of it is (SRV).
pub fn server_records(answer: &[u8], kind: u32, most: usize) -> Result<Answer, Refusal> {
    let kind = server_kind(kind)?;
    records(answer, most, |data| {
        (data.record_type() == kind)
            .then(|| server(data))
            .flatten()
            .map(|one| one.0)
    })
}

/// The data of one such record, without the message around it.
pub fn server_data(data: &[u8], kind: u32) -> Result<Answer, Refusal> {
    let size = u16::try_from(data.len()).map_err(|_| Refusal::TooMuch)?;
    let read = RData::read(
        &mut BinDecoder::new(data),
        server_kind(kind)?,
        Restrict::new(size),
    );
    read.ok()
        .as_ref()
        .and_then(server)
        .ok_or(Refusal::Unreadable)
}

fn server_kind(kind: u32) -> Result<RecordType, Refusal> {
    match kind {
        15 => Ok(RecordType::MX),
        33 => Ok(RecordType::SRV),
        _ => Err(Refusal::Unreadable),
    }
}

/// Order, weight, port and name. An MX record has no weight and no port. The name
/// is empty where a record says that there is no such server.
fn server(data: &RData) -> Option<Answer> {
    let (numbers, name) = match data {
        RData::MX(mx) => ([mx.preference, 0, 0], &mx.exchange),
        RData::SRV(srv) => ([srv.priority, srv.weight, srv.port], &srv.target),
        _ => return None,
    };
    let mut answer = Answer::default();
    for number in numbers {
        answer.number(number.into());
    }
    answer.text(name.to_ascii().trim_end_matches('.'));
    Some(answer)
}

fn records(
    answer: &[u8],
    most: usize,
    of: impl Fn(&RData) -> Option<Vec<u8>>,
) -> Result<Answer, Refusal> {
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
        .filter_map(|record| of(&record.data))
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
