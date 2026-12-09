import UIKit

/// The font metrics of each attribute dictionary of a string, and whether its attributes pass
/// ``CodeBlockShapedText/shapesPlainCharactersAlike(_:)``, worked out once for each
/// dictionary. Runs with equal attributes usually share one dictionary, so even a
/// highlighted block has few of them.
struct CodeBlockRunStyles {
    struct Style {
        let ascent: CGFloat
        let descent: CGFloat
        let leading: CGFloat
        let shapesAlike: Bool

        /// Core Text sets text without a font in 12 pt Helvetica.
        init(_ attributes: NSDictionary) {
            let font = attributes[NSAttributedString.Key.font] as? UIFont
            let metrics = font ?? UIFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
            ascent = metrics.ascender
            descent = -metrics.descender
            leading = metrics.leading
            shapesAlike = font != nil && CodeBlockShapedText.shapesPlainCharactersAlike(attributes)
        }
    }

    private var last: (attributes: CFDictionary, style: Style)?
    /// The dictionaries are kept with their styles, so no other dictionary can take one's
    /// address while it is a key.
    private var known: [ObjectIdentifier: (attributes: CFDictionary, style: Style)] = [:]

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
            style = Style(attributes as NSDictionary)
            known[ObjectIdentifier(attributes)] = (attributes, style)
        }
        last = (attributes, style)
        return style
    }
}
