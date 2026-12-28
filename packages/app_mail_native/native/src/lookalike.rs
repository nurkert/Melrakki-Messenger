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
    let (rest, end) = text.rsplit_once('.').unwrap_or(("", text));
    let is_foreign = rest.split('.').any(|label| is_word_of_ascii(label, end));
    answer.number((text.split('.').any(is_mixed) || is_foreign).into());
    answer
}

/// Of a part of a domain: it mixes alphabets that nobody mixes, such as one letter
/// from Cyrillic in "paypal".
fn is_mixed(label: &str) -> bool {
    label.detect_restriction_level() > RestrictionLevel::HighlyRestrictive
}

/// It is a word of ASCII, but in letters that only look like it. Where they are at
/// home nobody takes them for others: below an ending in an alphabet of its own,
/// such as Russian words below .рф, and the Turkish ı below .tr and .az. The
/// letters æ, œ and þ have a skeleton in ASCII, too, but look different.
fn is_word_of_ascii(label: &str, end: &str) -> bool {
    let is_at_home = |letter: char| {
        matches!(letter, 'æ' | 'œ' | 'þ') || letter == 'ı' && matches!(end, "tr" | "az")
    };
    end.is_ascii()
        && label
            .chars()
            .any(|letter| !letter.is_ascii() && !is_at_home(letter))
        && skeleton(label).all(|letter| letter.is_ascii())
}
