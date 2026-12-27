use std::cmp::Ordering;

const SYMBOLS: &str = "\t\n\u{b}\u{c}\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$";

#[derive(PartialEq, Eq, PartialOrd, Ord)]
enum Unit<'a> {
    Symbol(usize),
    Digits(usize, &'a str),
    Letter(char),
}

struct Units<'a>(&'a str);

impl<'a> Iterator for Units<'a> {
    type Item = (Unit<'a>, usize);

    fn next(&mut self) -> Option<Self::Item> {
        loop {
            let first = self.0.chars().next()?;
            if first.is_ascii_digit() {
                let end = self.0.find(|c: char| !c.is_ascii_digit()).unwrap_or(self.0.len());
                let (run, rest) = self.0.split_at(end);
                self.0 = rest;
                let value = run.trim_start_matches('0');
                return Some((Unit::Digits(value.len(), value), run.len() - value.len()));
            }
            self.0 = &self.0[first.len_utf8()..];
            if let Some(rank) = SYMBOLS.find(first) {
                return Some((Unit::Symbol(rank), 0));
            }
            if !first.is_control() {
                let lower = first.to_lowercase().next().unwrap_or(first);
                return Some((Unit::Letter(lower), usize::from(lower != first)));
            }
        }
    }
}

pub fn compare(left: &str, right: &str) -> Ordering {
    let primary = Units(left).map(|unit| unit.0).cmp(Units(right).map(|unit| unit.0));
    primary
        .then_with(|| Units(left).map(|unit| unit.1).cmp(Units(right).map(|unit| unit.1)))
        .then_with(|| left.cmp(right))
}
