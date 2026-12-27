// SPDX-License-Identifier: AGPL-3.0-or-later
use unicode_security::{RestrictionLevel, RestrictionLevelDetection, skeleton};

use crate::Answer;

/// The skeletons of Unicode's UTS 39, with the list of characters that look alike
/// (confusables.txt): two texts with a common one can be taken for each other.
///
/// The standard compares letters as they stand. People do not mind capitals, and
/// a capital I is as good as a small l. So there are two: of the text in small
/// letters, and in small letters after the first round.
pub fn looks(text: &str) -> Answer {
    let of = |text: &str| skeleton(text).collect::<String>();
    let mut answer = Answer::default();
    answer.text(&of(&text.to_lowercase()));
    answer.text(&of(&of(text).to_lowercase()));
    answer.number(text.split('.').any(is_disguised).into());
    answer
}

/// Of a part of a domain: it mixes alphabets that nobody mixes, such as one letter
/// from Cyrillic in "paypal", or is a word of ASCII written in another alphabet
/// from its first letter to its last.
fn is_disguised(label: &str) -> bool {
    label.detect_restriction_level() > RestrictionLevel::HighlyRestrictive
        || !label.is_ascii() && skeleton(label).all(|letter| letter.is_ascii())
}
