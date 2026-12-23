import LoomCore
import OnDeviceSpeech
import TelegramCore

enum ChatTranslationRecords {
    static func bar(from: String?, to: String?, isTranslated: Bool) -> Value {
        .record([
            "targetKey": to.flatMap(Translate.find).map { .string($0.localizationKey) } ?? .null,
            "original": from.flatMap(Translate.find).map { .string($0.language) } ?? .null,
            "translated": .bool(isTranslated),
        ])
    }

    static func menu(header: Bool, allowed: Bool, restricted: Bool, active: Bool, paywall: Bool, from: String?, to: String, tone: TranslationTone, local: String, localized: (String) -> String) -> Value {
        let languages: [Value] = Translate.codes.map { language in
            .record(["name": .string(language.language), "codes": .list(language.code.map(Value.string))])
        }
        return .record([
            "header": .bool(header), "allowed": .bool(allowed),
            "restricted": .bool(restricted),
            "active": .bool(active), "paywall": .bool(paywall),
            "source": from.flatMap { Translate.find($0) }.map { .string(localized($0.localizationKey)) } ?? .null,
            "target": Translate.find(to).map { .string(localized($0.localizationKey)) } ?? .null,
            "to": .string(to), "tone": .string(tone.rawValue),
            "local": .string(Translate.normalizeLanguageCode(local)), "languages": .list(languages)
        ])
    }
}
