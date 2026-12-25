import Foundation
import Postbox
import TelegramCore

/// What one case of `RichText` means. The rule lives here once; reply quotes, the article layout, the
/// article document and the editor each turn the answer into their own form and never read the case
/// again. A case either wraps an inner text (a style, a link, an anchor), or is an atom that has no
/// inner text of its own (a formula, a picture, an emoji, a button), or only holds parts.
public enum RichTextMeaning: Equatable {
    public enum Style: Equatable {
        case bold, italic, underline, strikethrough, fixed, marked, `subscript`, superscript, spoiler
    }

    public enum Atom: Equatable {
        case formula(latex: String)
        case image(id: MediaId, dimensions: PixelDimensions)
        case customEmoji(fileId: Int64, alt: String)
        case button(InstantPageButton)

        /// What stands in a plain line where the atom is: the emoji has to occupy one character even without an alt text.
        public var emojiPlaceholder: String? {
            if case let .customEmoji(_, alt) = self { return alt.isEmpty ? " " : alt }
            return nil
        }
    }

    public enum Link: Equatable {
        /// Written by the author: a link, an e-mail address or a phone number with a target of its own.
        case url(String, webpageId: MediaId?)
        case email(String)
        case phone(String)
        /// A person mentioned by id; only a real user id (above 0 and below 2^52) is a link.
        case user(Int64)
        case date(Int32, format: MessageTextEntityType.DateTimeFormat?)
        /// Found in the text by the engine: the target is the shown text itself. The sender finds them again when the text goes out, so an editor keeps them as text.
        case detectedURL(String)
        case detectedEmail(String)
        case detectedPhone(String)
        case detectedMention(String)
        case detectedHashtag(String)
        case detectedBotCommand(String)
        case detectedCashtag(String)
        case tonAddress(String)
        /// A card number: marked, but with no target.
        case bankCard

        /// The target as a string of an article or an editor; nil when the case has no string form (a date has its own form, a card number has none).
        public var target: String? {
            switch self {
            case let .url(url, _): return url
            case let .email(address), let .detectedEmail(address): return "mailto:\(address)"
            case let .phone(number), let .detectedPhone(number): return "tel:\(number)"
            case let .user(id): return "tg://user?id=\(id)"
            case let .detectedURL(text), let .detectedMention(text), let .detectedHashtag(text), let .detectedBotCommand(text), let .detectedCashtag(text): return text
            case let .tonAddress(address):
                var components = URLComponents(string: "https://t.me/sendgrams")
                components?.queryItems = [URLQueryItem(name: "to", value: address)]
                return components?.string ?? address
            case .date, .bankCard: return nil
            }
        }

        /// The link that a written target stands for: `mailto:` and `tel:` are the e-mail and phone cases (what `target` writes for them), anything else is a plain link.
        public static func written(target: String) -> Link {
            if target.hasPrefix("mailto:"), target.count > "mailto:".count { return .email(String(target.dropFirst("mailto:".count))) }
            if target.hasPrefix("tel:"), target.count > "tel:".count { return .phone(String(target.dropFirst("tel:".count))) }
            return .url(target, webpageId: nil)
        }

        /// The `RichText` that carries this link around `inner`; only the written cases exist as text with a target of their own.
        public func richText(_ inner: RichText) -> RichText? {
            switch self {
            case let .url(url, webpageId): return .url(text: inner, url: url, webpageId: webpageId)
            case let .email(address): return .email(text: inner, email: address)
            case let .phone(number): return .phone(text: inner, phone: number)
            case let .user(id): return .textMentionName(text: inner, peerId: id)
            case let .date(date, format): return .textDate(text: inner, date: date, format: format)
            default: return nil
            }
        }

        /// Written by the author or by a person in the editor, not found by the engine.
        public var isWritten: Bool {
            switch self {
            case .url, .email, .phone, .user, .date: return true
            default: return false
            }
        }
    }

    case empty
    case text(String)
    case parts([RichText])
    case styled(Style, RichText)
    case linked(Link, RichText)
    /// `isEmpty`: the anchor has no text, but has to exist so that a link can jump to it.
    case anchored(name: String, RichText, isEmpty: Bool)
    case atom(Atom)
    /// A case that adds nothing of its own (a date, an invalid mention name): only the inner text counts.
    case transparent(RichText)

    public static func of(_ text: RichText) -> RichTextMeaning {
        switch text {
        case .empty: return .empty
        case let .plain(string): return .text(string)
        case let .concat(parts): return .parts(parts)
        case let .bold(inner): return .styled(.bold, inner)
        case let .italic(inner): return .styled(.italic, inner)
        case let .underline(inner): return .styled(.underline, inner)
        case let .strikethrough(inner): return .styled(.strikethrough, inner)
        case let .fixed(inner): return .styled(.fixed, inner)
        case let .marked(inner): return .styled(.marked, inner)
        case let .subscript(inner): return .styled(.subscript, inner)
        case let .superscript(inner): return .styled(.superscript, inner)
        case let .textSpoiler(inner): return .styled(.spoiler, inner)
        case let .url(inner, url, webpageId): return .linked(.url(url, webpageId: webpageId), inner)
        case let .email(inner, address): return .linked(.email(address), inner)
        case let .phone(inner, number): return .linked(.phone(number), inner)
        case let .textAutoEmail(inner): return .linked(.detectedEmail(inner.plainText), inner)
        case let .textAutoPhone(inner): return .linked(.detectedPhone(inner.plainText), inner)
        case let .textAutoUrl(inner): return .linked(.detectedURL(inner.plainText), inner)
        case let .textMention(inner): return .linked(.detectedMention(inner.plainText), inner)
        case let .textHashtag(inner): return .linked(.detectedHashtag(inner.plainText), inner)
        case let .textBotCommand(inner): return .linked(.detectedBotCommand(inner.plainText), inner)
        case let .textCashtag(inner): return .linked(.detectedCashtag(inner.plainText), inner)
        case let .textTonAddress(inner): return .linked(.tonAddress(inner.plainText), inner)
        case let .textBankCard(inner): return .linked(.bankCard, inner)
        case let .textMentionName(inner, peerId):
            return peerId > 0 && peerId < (1 << 52) ? .linked(.user(peerId), inner) : .transparent(inner)
        case let .textDate(inner, date, format): return .linked(.date(date, format: format), inner)
        case let .anchor(inner, name): return .anchored(name: name, inner, isEmpty: inner == .empty)
        case let .formula(latex): return .atom(.formula(latex: latex))
        case let .image(id, dimensions): return .atom(.image(id: id, dimensions: dimensions))
        case let .textCustomEmoji(fileId, alt): return .atom(.customEmoji(fileId: fileId, alt: alt))
        case let .textButton(button): return .atom(.button(button))
        @unknown default: return .text(text.plainText)
        }
    }
}
