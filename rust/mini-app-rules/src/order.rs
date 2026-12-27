use std::cmp::Ordering;
use telegram_characters::{canonical, combining_class};

const SYMBOLS: &str = "\t\n\u{b}\u{c}\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$";

#[derive(PartialEq, Eq, PartialOrd, Ord)]
enum Unit {
    Symbol(usize, char),
    Digits(usize, String),
    Letter(char),
}

fn is_ignorable(c: char) -> bool {
    (c.is_control() && !matches!(c, '\t'..='\r' | '\u{85}'))
        || matches!(c, '\u{ad}' | '\u{61c}' | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{2069}' | '\u{feff}')
        || combining_class(c) != 0
}

fn spelled(c: char) -> (char, Option<char>) {
    match c {
        '\u{ff01}'..='\u{ff5e}' => (char::from_u32(u32::from(c) - 0xfee0).unwrap_or(c), None),
        'ß' => ('s', Some('s')),
        'æ' | 'Æ' => ('a', Some('e')),
        'œ' | 'Œ' => ('o', Some('e')),
        'ﬁ' => ('f', Some('i')),
        'ﬂ' => ('f', Some('l')),
        'ø' => ('o', None),
        'Ø' => ('O', None),
        _ => (c, None),
    }
}

fn units(key: &str) -> Vec<Unit> {
    let form = canonical(key);
    let mut units = Vec::with_capacity(form.len());
    let mut digits = String::new();
    let letters = form.chars().filter(|c| !is_ignorable(*c)).map(spelled);
    for c in letters.flat_map(|(first, second)| std::iter::once(first).chain(second)) {
        if c.is_ascii_digit() {
            digits.push(c);
            continue;
        }
        push_digits(&mut units, &mut digits);
        let currency = SYMBOLS.len() - 1;
        units.push(if let Some(rank) = SYMBOLS.find(c) {
            Unit::Symbol(rank * 2, '\0')
        } else if c.is_whitespace() {
            Unit::Symbol(SYMBOLS.find(' ').unwrap_or(0) * 2, '\0')
        } else if c.is_alphanumeric() {
            Unit::Letter(c.to_lowercase().next().unwrap_or(c))
        } else {
            let money = matches!(c, '\u{a2}'..='\u{a5}' | '\u{20a0}'..='\u{20c0}');
            Unit::Symbol(if money { currency * 2 + 1 } else { currency * 2 - 1 }, c)
        });
    }
    push_digits(&mut units, &mut digits);
    units
}

fn push_digits(units: &mut Vec<Unit>, digits: &mut String) {
    if !digits.is_empty() {
        let value = digits.trim_start_matches('0').to_owned();
        units.push(Unit::Digits(value.len(), value));
        digits.clear();
    }
}

fn marks(key: &str) -> Vec<char> {
    canonical(key).chars().filter(|c| combining_class(*c) != 0).collect()
}

fn variants(key: &str) -> Vec<bool> {
    key.chars().map(|c| c.is_uppercase() || !c.is_ascii()).collect()
}

pub fn compare(left: &str, right: &str) -> Ordering {
    units(left)
        .cmp(&units(right))
        .then_with(|| marks(left).cmp(&marks(right)))
        .then_with(|| variants(left).cmp(&variants(right)))
        .then_with(|| left.len().cmp(&right.len()))
        .then_with(|| left.cmp(right))
}
