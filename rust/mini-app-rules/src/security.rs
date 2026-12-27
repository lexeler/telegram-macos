use crate::text::{contains, lowercased, script_string, starts_with};
use telegram_characters::is_same;

pub const EVENT_PROXY_SOURCE: &str = concat!(
    "var TelegramWebviewProxyProto = function() {}; ",
    "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { ",
    "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); ",
    "}; ",
    "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"
);

pub const LOGIN_PROXY_SOURCE: &str = r#"var TelegramWebviewProxyProto = function() {};
TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) {
    if (eventName !== "oauth_request") return;
    var url = null;
    if (typeof eventData === "string" && eventData.length <= 65536) {
        try {
            var data = JSON.parse(eventData);
            if (data && typeof data.url === "string") url = data.url;
        } catch (_) {}
    }
    window.webkit.messageHandlers.performAction.postMessage({eventName: eventName, url: url});
};
var TelegramWebviewProxy = new TelegramWebviewProxyProto();"#;

const SENSITIVE_PREFIXES: [&str; 6] = [
    "web_app_biometry_",
    "web_app_secure_storage_",
    "web_app_device_storage_",
    "biometry_",
    "secure_storage_",
    "device_storage_",
];

const SENSITIVE_EVENTS: [&str; 33] = [
    "web_app_read_text_from_clipboard",
    "clipboard_text_received",
    "web_app_request_phone",
    "phone_requested",
    "web_app_invoke_custom_method",
    "custom_method_invoked",
    "web_app_request_location",
    "location_requested",
    "web_app_check_location",
    "location_checked",
    "web_app_open_location_settings",
    "web_app_request_write_access",
    "write_access_requested",
    "web_app_data_send",
    "web_app_switch_inline_query",
    "web_app_open_tg_link",
    "web_app_open_invoice",
    "invoice_closed",
    "web_app_share_to_story",
    "web_app_set_emoji_status",
    "emoji_status_set",
    "emoji_status_failed",
    "web_app_request_emoji_status_access",
    "emoji_status_access_requested",
    "web_app_request_file_download",
    "file_download_requested",
    "web_app_send_prepared_message",
    "prepared_message_sent",
    "prepared_message_failed",
    "web_app_verify_age",
    "web_app_request_chat",
    "requested_chat_sent",
    "requested_chat_failed",
];

pub fn is_sensitive(event: &str) -> bool {
    SENSITIVE_PREFIXES.iter().any(|prefix| starts_with(event, prefix))
        || SENSITIVE_EVENTS.iter().any(|name| is_same(event, name))
}

pub fn origin(scheme: Option<&str>, host: Option<&str>, port: Option<i64>) -> Option<String> {
    let scheme = lowercased(scheme?);
    let scheme = ["https", "http"].into_iter().find(|known| is_same(&scheme, known))?;
    let mut host = lowercased(host?);
    if host.is_empty() {
        return None;
    }
    if contains(&host, ':') && !starts_with(&host, "[") {
        host = format!("[{host}]");
    }
    let usual = if scheme == "http" { 80 } else { 443 };
    Some(match port {
        Some(port) if port != usual => format!("{scheme}://{host}:{port}"),
        _ => format!("{scheme}://{host}"),
    })
}

pub fn response_script(event: &str, data: Option<&str>, same_origin: bool, origin: Option<&str>) -> Option<String> {
    let name = script_string(event);
    let data = data.unwrap_or("null");
    let script = format!("window.TelegramGameProxy.receiveEvent({name}, {data})");
    if !same_origin && !is_sensitive(event) {
        return Some(script);
    }
    let origin = script_string(origin?);
    Some(format!("if (window.location.origin === {origin}) {{ {script} }}"))
}

pub fn accepts(
    event: &str,
    same_origin: bool,
    main_frame: bool,
    trusted: &[&str],
    message_origin: Option<&str>,
    current_origin: Option<&str>,
) -> bool {
    if !main_frame {
        return false;
    }
    if !same_origin && !is_sensitive(event) {
        return true;
    }
    message_origin.is_some_and(|origin| {
        trusted.iter().any(|known| is_same(known, origin)) && current_origin.is_some_and(|now| is_same(now, origin))
    })
}

pub fn permits_response(event: &str, same_origin: bool, trusted: &[&str], current_origin: Option<&str>) -> bool {
    if !same_origin && !is_sensitive(event) {
        return true;
    }
    current_origin.is_some_and(|origin| trusted.iter().any(|known| is_same(known, origin)))
}
