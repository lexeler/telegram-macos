use loom_mini_app_rules::reply::{self, Event, StorageFailure, StorageKind};
use loom_mini_app_rules::{security, text};
use std::io::{self, BufRead, BufWriter, Write};

struct Words<'a>(std::str::SplitAsciiWhitespace<'a>);

impl<'a> Words<'a> {
    fn word(&mut self) -> &'a str {
        self.0.next().unwrap_or("-")
    }

    fn optional(&mut self) -> Option<String> {
        let word = self.word();
        match word {
            "-" => None,
            "." => Some(String::new()),
            _ => {
                let digits = |at: usize| word.get(at..at + 2).and_then(|pair| u8::from_str_radix(pair, 16).ok());
                let bytes: Option<Vec<u8>> = (0..word.len()).step_by(2).map(digits).collect();
                bytes.and_then(|bytes| String::from_utf8(bytes).ok())
            }
        }
    }

    fn string(&mut self) -> String {
        self.optional().unwrap_or_default()
    }

    fn flag(&mut self) -> bool {
        self.word() == "1"
    }

    fn integer(&mut self) -> Option<i64> {
        self.word().parse().ok()
    }

    fn double(&mut self) -> f64 {
        f64::from_bits(u64::from_str_radix(self.word(), 16).unwrap_or(0))
    }

    fn list(&mut self) -> Vec<String> {
        let count = self.integer().unwrap_or(0);
        (0..count).map(|_| self.string()).collect()
    }

    fn kind(&mut self) -> StorageKind {
        if self.word() == "device" { StorageKind::Device } else { StorageKind::Secure }
    }

    fn failure(&mut self) -> StorageFailure {
        let word = self.word();
        let all = [
            StorageFailure::Unknown,
            StorageFailure::Quota,
            StorageFailure::Key,
            StorageFailure::Value,
            StorageFailure::StorageNotEmpty,
            StorageFailure::RestoreUnavailable,
            StorageFailure::RestoreCancelled,
        ];
        all.into_iter().find(|failure| failure.raw() == word).unwrap_or(StorageFailure::Unknown)
    }
}

fn hex(value: &str) -> String {
    if value.is_empty() {
        return ".".to_owned();
    }
    value.bytes().map(|byte| format!("{byte:02x}")).collect()
}

fn optional(value: Option<String>) -> String {
    value.map_or_else(|| "none".to_owned(), |value| hex(&value))
}

fn flag(value: bool) -> String {
    u8::from(value).to_string()
}

fn named(event: Event) -> String {
    format!("{} {}", hex(&event.name), hex(&event.data))
}

fn security(kind: &str, words: &mut Words) -> Option<String> {
    Some(match kind {
        "sensitive" => flag(security::is_sensitive(&words.string())),
        "originParts" => {
            let (scheme, host, port) = (words.optional(), words.optional(), words.integer());
            optional(security::origin(scheme.as_deref(), host.as_deref(), port))
        }
        "jsString" => hex(&text::script_string(&words.string())),
        "response" => {
            let (event, data, same, origin) = (words.string(), words.optional(), words.flag(), words.optional());
            optional(security::response_script(&event, data.as_deref(), same, origin.as_deref()))
        }
        "accepts" => {
            let (event, same, main) = (words.string(), words.flag(), words.flag());
            let trusted = words.list();
            let trusted: Vec<&str> = trusted.iter().map(String::as_str).collect();
            let (message, current) = (words.optional(), words.optional());
            flag(security::accepts(&event, same, main, &trusted, message.as_deref(), current.as_deref()))
        }
        "permits" => {
            let (event, same) = (words.string(), words.flag());
            let trusted = words.list();
            let trusted: Vec<&str> = trusted.iter().map(String::as_str).collect();
            flag(security::permits_response(&event, same, &trusted, words.optional().as_deref()))
        }
        "proxy" => {
            hex(if words.word() == "login" { security::LOGIN_PROXY_SOURCE } else { security::EVENT_PROXY_SOURCE })
        }
        _ => return None,
    })
}

fn replies(kind: &str, words: &mut Words) -> Option<Event> {
    Some(match kind {
        "theme" => {
            let count = words.integer().unwrap_or(0);
            let params: Vec<_> = (0..count).map(|_| (words.string(), words.string())).collect();
            let params: Vec<_> = params.iter().map(|(key, value)| (key.as_str(), value.as_str())).collect();
            reply::theme_changed(&params)
        }
        "safeArea" => reply::safe_area_changed(words.double(), words.double(), words.double(), words.double()),
        "contentSafeArea" => {
            reply::content_safe_area_changed(words.double(), words.double(), words.double(), words.double())
        }
        "fullscreen" => reply::fullscreen_changed(words.flag()),
        "popupClosed" => reply::popup_closed(words.optional().as_deref()),
        "biometryInfo" => {
            let (available, kind) = (words.flag(), words.string());
            let (requested, granted, saved) = (words.flag(), words.flag(), words.flag());
            reply::biometry_info(available, &kind, requested, granted, saved, words.optional().as_deref())
        }
        "biometryUpdated" => reply::biometry_token_updated(&words.string()),
        "biometryAuth" => {
            let status = words.string();
            reply::biometry_auth_requested(&status, words.optional().as_deref())
        }
        "fileDownload" => reply::file_download_requested(&words.string()),
        "writeAccess" => reply::write_access_requested(words.flag()),
        "phone" => reply::phone_requested(words.flag()),
        "clipboard" => {
            let id = words.string();
            reply::clipboard_text_received(&id, words.optional().as_deref())
        }
        "saved" => reply::storage_key_saved(words.kind(), &words.string()),
        "received" => {
            let (kind, id, value) = (words.kind(), words.string(), words.optional());
            reply::storage_key_received(kind, &id, value.as_deref(), words.flag())
        }
        "restored" => {
            let id = words.string();
            reply::storage_key_restored(&id, words.optional().as_deref())
        }
        "cleared" => reply::storage_cleared(words.kind(), &words.string()),
        "failed" => reply::storage_failed(words.kind(), &words.string(), words.failure()),
        "customFailed" => reply::custom_method_failed(&words.string(), &words.string()),
        "invoiceClosed" => reply::invoice_closed(&words.string(), &words.string()),
        "requestedChat" => {
            let id = words.string();
            reply::requested_chat(&id, words.flag())
        }
        "preparedFailed" => reply::prepared_message_failed(words.word()),
        "emojiFailed" => reply::emoji_status_failed(words.word()),
        "emojiAccess" => reply::emoji_status_access_requested(&words.string()),
        _ => return None,
    })
}

fn answer(line: &str) -> String {
    let mut words = Words(line.split_ascii_whitespace());
    let kind = words.word();
    if kind == "jsonString" {
        return hex(&text::json_string(&words.string()));
    }
    security(kind, &mut words).or_else(|| replies(kind, &mut words).map(named)).unwrap_or_else(|| "unknown".to_owned())
}

fn main() -> io::Result<()> {
    let mut output = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        writeln!(output, "{}", answer(&line?))?;
    }
    Ok(())
}
