import UIKit

/// The font metrics of each attribute dictionary of a string, and whether the default
/// typesetter's limit on a long string leaves its printable ASCII where the unbounded typesetter
/// puts it. A highlighter can give each token a dictionary of its own, with a color object of
/// its own, while the fonts stay few. So the work that depends on the font is done once for each
/// font, and each dictionary is only searched for attributes that change shaping.
struct CodeBlockRunStyles {
    struct Style {
        let ascent: CGFloat
        let descent: CGFloat
        let leading: CGFloat
        let shapesAlike: Bool
    }

    /// Core Text sets text without a font in 12 pt Helvetica.
    private static let withoutFont = Style(UIFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12), shapesAlike: false)

    private var last: (attributes: CFDictionary, style: Style)?
    /// The dictionaries are kept with their styles, so no other dictionary can take one's
    /// address while it is a key.
    private var known: [ObjectIdentifier: (attributes: CFDictionary, style: Style)] = [:]
    /// The style of each font in text that asks for no shaping change. The fonts are kept, so no
    /// other font can take one's address while it is a key.
    private var fonts: [ObjectIdentifier: (font: UIFont, style: Style)] = [:]

    /// Calls `body` with the style of each attribute run of `text` in `range`.
    mutating func forEachRun(of text: NSAttributedString, in range: NSRange, _ body: (Style) -> Void) {
        let attributed = text as CFAttributedString
        var location = range.location
        while location < NSMaxRange(range) {
            var run = CFRange()
            guard let attributes = CFAttributedStringGetAttributes(attributed, location, &run) else { return }
            body(style(of: attributes))
            location = run.location + run.length
        }
    }

    private mutating func style(of attributes: CFDictionary) -> Style {
        if let last, last.attributes === attributes {
            return last.style
        }
        let style: Style
        if let known = known[ObjectIdentifier(attributes)] {
            style = known.style
        } else {
            style = newStyle(of: attributes)
            known[ObjectIdentifier(attributes)] = (attributes, style)
        }
        last = (attributes, style)
        return style
    }

    private mutating func newStyle(of attributes: CFDictionary) -> Style {
        guard let value = CFDictionaryGetValue(attributes, Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()),
              let font = Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? UIFont
        else {
            return Self.withoutFont
        }
        let style: Style
        if let known = fonts[ObjectIdentifier(font)] {
            style = known.style
        } else {
            style = Style(font, shapesAlike: Self.shapesPlainCharactersAlike(in: font))
            fonts[ObjectIdentifier(font)] = (font, style)
        }
        guard style.shapesAlike, Self.asksForShaping(attributes) else { return style }
        return Style(ascent: style.ascent, descent: style.descent, leading: style.leading, shapesAlike: false)
    }

    /// The font families whose printable ASCII the default typesetter sets as the unbounded one
    /// does in a long string, at every weight and in italic, measured on iOS 26.1, 26.5 and 27.2
    /// (2026-12-09). The font's tables do not tell. Thonburi and Courier both have a `morx` table,
    /// and only Thonburi joins "fi" in a long string once the limit is lifted.
    private static let plainFamilies: Set<String> = ["Menlo", ".AppleSystemUIFontMonospaced"]

    /// Attributes that change where Core Text puts glyphs or which glyphs it picks. A kern, a
    /// tracking and a right-to-left embedding each set a long line differently under the limit.
    private static let shapingAttributes: [CFString] = [
        NSAttributedString.Key.kern.rawValue as CFString,
        NSAttributedString.Key.tracking.rawValue as CFString,
        NSAttributedString.Key.writingDirection.rawValue as CFString,
        NSAttributedString.Key.verticalGlyphForm.rawValue as CFString,
        kCTLanguageAttributeName,
        kCTGlyphInfoAttributeName,
        kCTRunDelegateAttributeName,
        kCTRubyAnnotationAttributeName,
        kCTSuperscriptAttributeName,
        kCTHorizontalInVerticalFormsAttributeName
    ]

    private static let ligatureKey = NSAttributedString.Key.ligature.rawValue as CFString

    /// Whether the default typesetter's limit on a long string leaves printable ASCII in `font`
    /// as the unbounded typesetter sets it. That holds for Menlo and the system monospaced font
    /// with no feature settings. Any other font can ligate or kern in a way that the limit skips.
    /// Text in such a font shapes alike only if ``asksForShaping(_:)`` is false for its attributes.
    private static func shapesPlainCharactersAlike(in font: UIFont) -> Bool {
        plainFamilies.contains(CTFontCopyFamilyName(font) as String) && CTFontCopyAttribute(font, kCTFontFeatureSettingsAttribute) == nil
    }

    /// Whether `attributes` ask for more than the default ligatures or for a shaping change such
    /// as a kern or a language, which the default typesetter's limit on a long string can skip.
    private static func asksForShaping(_ attributes: CFDictionary) -> Bool {
        if let value = CFDictionaryGetValue(attributes, Unmanaged.passUnretained(ligatureKey).toOpaque()),
           (Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? Int ?? 1) > 1 {
            return true
        }
        return shapingAttributes.contains { CFDictionaryContainsKey(attributes, Unmanaged.passUnretained($0).toOpaque()) }
    }
}

private extension CodeBlockRunStyles.Style {
    init(_ font: UIFont, shapesAlike: Bool) {
        self.init(ascent: font.ascender, descent: -font.descender, leading: font.leading, shapesAlike: shapesAlike)
    }
}
