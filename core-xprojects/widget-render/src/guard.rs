//! What a message may hold before the renderer, which is C++, reads it. The app has checked the widget's operations
//! already; these bounds hold even when it has not.

use serde::de::{DeserializeSeed, Deserializer, Error, MapAccess, SeqAccess, Visitor};
use std::{cell::Cell, fmt};

pub const MAXIMUM_BYTES: usize = 33 << 20;
pub const MAXIMUM_DEPTH: usize = 32;
pub const MAXIMUM_VALUES: usize = 1 << 21;
/// The renderer turns most numbers into an `int`.
const MAXIMUM_NUMBER: f64 = i32::MAX as f64;
/// Times are milliseconds, and may count from 1970.
const MAXIMUM_TIME: f64 = 1e15;
const TIMES: [&str; 2] = ["now", "startTime"];

/// Whether `json` is one JSON object within the bounds.
pub fn admits(json: &[u8]) -> bool {
    if json.len() > MAXIMUM_BYTES { return false }
    let values = Cell::new(0);
    let mut reader = serde_json::Deserializer::from_slice(json);
    Value { depth: 0, bound: MAXIMUM_NUMBER, is_root: true, values: &values }.deserialize(&mut reader).is_ok() && reader.end().is_ok()
}

#[derive(Clone, Copy)]
struct Value<'a> {
    depth: usize,
    bound: f64,
    is_root: bool,
    values: &'a Cell<usize>,
}

impl Value<'_> {
    fn number<E: Error>(self, number: f64) -> Result<(), E> {
        if !self.is_root && number.abs() <= self.bound { Ok(()) } else { Err(E::custom("a number out of range")) }
    }

    fn other<E: Error>(self) -> Result<(), E> {
        if self.is_root { Err(E::custom("not an object")) } else { Ok(()) }
    }
}

impl<'de> DeserializeSeed<'de> for Value<'_> {
    type Value = ();

    fn deserialize<D: Deserializer<'de>>(self, deserializer: D) -> Result<(), D::Error> {
        self.values.set(self.values.get() + 1);
        if self.depth > MAXIMUM_DEPTH || self.values.get() > MAXIMUM_VALUES { return Err(D::Error::custom("too deep or too many values")) }
        deserializer.deserialize_any(self)
    }
}

impl<'de> Visitor<'de> for Value<'_> {
    type Value = ();

    fn expecting(&self, formatter: &mut fmt::Formatter) -> fmt::Result { formatter.write_str("a message within the bounds") }
    fn visit_bool<E: Error>(self, _: bool) -> Result<(), E> { self.other() }
    fn visit_unit<E: Error>(self) -> Result<(), E> { self.other() }
    fn visit_str<E: Error>(self, _: &str) -> Result<(), E> { self.other() }
    fn visit_i64<E: Error>(self, number: i64) -> Result<(), E> { self.number(number as f64) }
    fn visit_u64<E: Error>(self, number: u64) -> Result<(), E> { self.number(number as f64) }
    fn visit_f64<E: Error>(self, number: f64) -> Result<(), E> { self.number(number) }

    fn visit_seq<A: SeqAccess<'de>>(self, mut items: A) -> Result<(), A::Error> {
        self.other()?;
        while items.next_element_seed(Value { depth: self.depth + 1, ..self })?.is_some() {}
        Ok(())
    }

    fn visit_map<A: MapAccess<'de>>(self, mut fields: A) -> Result<(), A::Error> {
        while let Some(key) = fields.next_key::<String>()? {
            let bound = if TIMES.contains(&key.as_str()) { MAXIMUM_TIME } else { MAXIMUM_NUMBER };
            fields.next_value_seed(Value { depth: self.depth + 1, bound, is_root: false, ..self })?;
        }
        Ok(())
    }
}
