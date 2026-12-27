use telegram_characters::{canonical, cluster_end, joins_the_last};

pub fn starts_with(value: &str, prefix: &str) -> bool {
    let value = canonical(value);
    if !value.starts_with(prefix) {
        return false;
    }
    let mut end = 0;
    while end < prefix.len() {
        end = cluster_end(&value, end);
    }
    end == prefix.len()
}

pub fn contains(value: &str, wanted: char) -> bool {
    let mut found = value.match_indices(wanted);
    found.any(|(at, _)| value[at + wanted.len_utf8()..].chars().next().is_none_or(|next| !joins_the_last(next)))
}

pub fn lowercased(value: &str) -> String {
    value.chars().flat_map(char::to_lowercase).collect()
}

pub fn json_string(value: &str) -> String {
    quoted(value, false)
}

pub fn script_string(value: &str) -> String {
    quoted(value, true)
}

fn quoted(value: &str, serialized: bool) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for character in value.chars() {
        match character {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '/' if serialized => out.push_str("\\/"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{2028}' if !serialized => out.push_str("\\u2028"),
            '\u{2029}' if !serialized => out.push_str("\\u2029"),
            '\0'..='\u{1f}' => out.push_str(&format!("\\u{:04x}", u32::from(character))),
            _ => out.push(character),
        }
    }
    out.push('"');
    out
}
