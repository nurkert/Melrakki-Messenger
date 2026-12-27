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
    // Letters of alphabets that nobody mixes, such as one from Cyrillic in "paypal".
    let is_mixed = text
        .split('.')
        .any(|label| label.detect_restriction_level() > RestrictionLevel::HighlyRestrictive);
    answer.number(is_mixed.into());
    answer
}
