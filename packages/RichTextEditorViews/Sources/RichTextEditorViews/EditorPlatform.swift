import Foundation
import LoomCore; import LoomUI; import PlatformServices

extension LoomCoreTextBackend.Label.Span {
    var hasAttachment: Bool {
        #if os(macOS)
        return attachment != nil
        #else
        return spacer != nil
        #endif
    }

    mutating func attach(_ value: AnyObject?) {
        #if os(macOS)
        func native<Value>(_ value: AnyObject?) -> Value? { value as? Value }
        attachment = native(value)
        #endif
    }
}

extension LoomCoreTextBackend.Label {
    var inkMetrics: TextLineMetrics {
        #if os(macOS)
        return Platform.current.textStyles.metrics(of: bridged)
        #else
        let ink = line.metrics
        return TextLineMetrics(width: ink.width, ascent: ink.ascent, descent: ink.descent, leading: ink.leading)
        #endif
    }
}

extension LoomFont {
    #if os(macOS)
    var hasColorGlyphs: Bool { Platform.current.textStyles.isColorGlyphFont(self) }
    #endif

    func styled(bold: Bool? = nil, italic: Bool? = nil, weight: LoomFontWeight? = nil) -> LoomFont {
        #if os(macOS)
        return .attribute(Platform.current.textStyles.font(self, bold: bold, italic: italic, weight: weight?.rawValue)) ?? self
        #else
        var face = face
        if let bold { face.weight = bold ? .bold : .regular }
        if let italic { face.isItalic = italic }
        if let weight { face.weight = weight }
        return face == self.face ? self : LoomFont(face: face, size: pointSize)
        #endif
    }
}

extension LoomContextInk {
    var attachmentPicture: AnyObject? {
        #if os(macOS)
        return attachmentImage()?.nsImage
        #else
        return attachmentImage()?.cgImage
        #endif
    }
}

extension NSMutableAttributedString {
    func replaceUnits(in range: NSRange, with text: NSAttributedString) {
        #if os(macOS)
        replaceCharacters(in: range, with: text)
        #else
        let units = Array(string.utf16), end = NSMaxRange(range)
        let result = NSMutableAttributedString(string: String(decoding: units[..<range.location] + Array(text.string.utf16) + units[end...], as: UTF16.self))
        func copy(_ source: NSAttributedString, _ part: NSRange, by shift: Int) {
            guard part.length > 0 else { return }
            source.enumerateAttributes(in: part) { fields, run, _ in
                result.setAttributes(fields, range: NSRange(location: run.location + shift, length: run.length))
            }
        }
        copy(self, NSRange(location: 0, length: range.location), by: 0)
        copy(text, NSRange(location: 0, length: text.length), by: range.location)
        copy(self, NSRange(location: end, length: units.count - end), by: text.length - range.length)
        setAttributedString(result)
        #endif
    }
}
