import UIKit

enum ParagraphStyleHelpers {
    static let newline = NSAttributedString(string: "\n")
    static let nonNewlines = CharacterSet.newlines.inverted

    @discardableResult
    static func applyParagraphSpacingBefore(
        to output: NSMutableAttributedString,
        range: NSRange,
        marginTop: CGFloat,
        context: RenderContext
    ) -> Int {
        guard range.location > 0, marginTop > 0 else { return 0 }

        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = marginTop

        let spacer = NSMutableAttributedString(attributedString: newline)
        spacer.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: 1))
        context.insert(spacer, into: output, at: range.location)
        return 1
    }

    @discardableResult
    static func applyBlockSpacingBefore(
        to output: NSMutableAttributedString,
        at insertionPoint: Int,
        marginTop: CGFloat,
        context: RenderContext
    ) -> Int {
        guard marginTop > 0 else { return 0 }

        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = marginTop

        let spacer = NSMutableAttributedString(attributedString: newline)
        spacer.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: 1))
        context.insert(spacer, into: output, at: insertionPoint)
        return 1
    }

    /// Appends a trailing newline and sets `paragraphSpacing` on the block paragraph.
    /// UITextView lays out `paragraphSpacing` reliably; a dedicated spacer line with only
    /// `minimumLineHeight`/`maximumLineHeight` is often collapsed to zero height.
    static func applyParagraphSpacingAfter(
        to output: NSMutableAttributedString,
        at contentStart: Int,
        marginBottom: CGFloat
    ) {
        guard contentStart <= output.length else { return }

        output.append(newline)

        let style = getOrCreateParagraphStyle(in: output, at: contentStart)
        style.paragraphSpacing = marginBottom

        let range = NSRange(location: contentStart, length: output.length - contentStart)
        output.addAttribute(.paragraphStyle, value: style, range: range)
    }

    /// Sets the line height limits of `range` from a theme line height.
    ///
    /// The lines come out `lineHeight` apart, grown with the font that sets most of the range.
    /// TextKit adds the leading of a line's first font below the line after it applies the
    /// limits, so the limits leave out the leading of that font. TextKit adds no negative
    /// leading, which the body font has at the largest accessibility sizes. If another font or
    /// a plugin attachment such as typeset math needs more room, the lines may grow to fit it.
    static func applyLineHeight(to output: NSMutableAttributedString, range: NSRange, lineHeight: ThemeLineHeight) {
        guard range.length > 0 else { return }

        let limits = lineHeightLimits(lineHeight, of: output, in: range)
        let style = getOrCreateParagraphStyle(in: output, at: range.location)
        style.lineSpacing = 0
        style.minimumLineHeight = limits.minimum
        style.maximumLineHeight = limits.maximum
        output.addAttribute(.paragraphStyle, value: style, range: range)
    }

    /// The minimum and maximum line height that set the lines of `range` apart as
    /// ``applyLineHeight(to:range:lineHeight:)`` does. A maximum of 0 lets a line grow.
    static func lineHeightLimits(
        _ lineHeight: ThemeLineHeight,
        of text: NSAttributedString,
        in range: NSRange
    ) -> (minimum: CGFloat, maximum: CGFloat) {
        let fonts = fonts(of: text, in: range)
        guard let font = fonts.first ?? lineHeight.styleFont else { return (lineHeight.value, lineHeight.value) }
        let limit = max(lineHeight.value(for: font) - max(font.leading, 0), 0)
        let needsRoom = fonts.dropFirst().contains { $0.ascender - $0.descender > limit }
            || containsPluginAttachment(text, in: range)
        return (limit, needsRoom ? 0 : limit)
    }

    /// The line height for the font that sets most of `range`. Text drawn with
    /// `NSAttributedString.draw` adds a font's leading only between lines, so table cells take
    /// this height as their limits.
    static func scaledLineHeight(_ lineHeight: ThemeLineHeight, of text: NSAttributedString, in range: NSRange) -> CGFloat {
        guard let font = fonts(of: text, in: range).first ?? lineHeight.styleFont else { return lineHeight.value }
        return lineHeight.value(for: font)
    }

    /// The fonts of `range`, the one that sets the most characters first, then the others in
    /// the order they appear.
    private static func fonts(of text: NSAttributedString, in range: NSRange) -> [UIFont] {
        var order: [UIFont] = []
        var lengths: [UIFont: Int] = [:]
        text.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            guard let font = value as? UIFont else { return }
            if lengths[font] == nil {
                order.append(font)
            }
            lengths[font, default: 0] += subrange.length
        }
        guard let main = order.indices.max(by: { lengths[order[$0], default: 0] < lengths[order[$1], default: 0] }) else {
            return []
        }
        let font = order.remove(at: main)
        return [font] + order
    }

    private static func containsPluginAttachment(_ output: NSAttributedString, in range: NSRange) -> Bool {
        var found = false
        output.enumerateAttribute(.attachment, in: range, options: []) { value, _, stop in
            if value is any MarkdownPluginAttachment {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    static func applyTextAlignment(
        to output: NSMutableAttributedString,
        range: NSRange,
        alignment: NSTextAlignment
    ) {
        guard range.length > 0 else { return }

        output.enumerateAttribute(
            .paragraphStyle,
            in: range,
            options: []
        ) { value, subrange, _ in
            let paragraphStyle: NSMutableParagraphStyle
            if let existing = value as? NSParagraphStyle,
               let mutable = existing.mutableCopy() as? NSMutableParagraphStyle {
                paragraphStyle = mutable
            } else {
                paragraphStyle = NSMutableParagraphStyle()
            }
            paragraphStyle.alignment = alignment
            output.addAttribute(.paragraphStyle, value: paragraphStyle, range: subrange)
        }
    }

    static func getOrCreateParagraphStyle(
        in output: NSMutableAttributedString,
        at index: Int
    ) -> NSMutableParagraphStyle {
        if let existing = output.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle,
           let mutable = existing.mutableCopy() as? NSMutableParagraphStyle {
            return mutable
        }
        return NSMutableParagraphStyle()
    }

    static func spacerParagraphStyle(height: CGFloat, spacing: CGFloat = 0) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.paragraphSpacing = spacing
        return style
    }

    /// `mutableString` reads the last character in place; bridging
    /// `output.string` to a Swift `String` copies the whole document, and
    /// this is asked once per block.
    static func ensureTrailingNewline(in output: NSMutableAttributedString) {
        let length = output.length
        guard length > 0, output.mutableString.character(at: length - 1) != 0x0A else { return }
        output.append(newline)
    }

    static func ensureStartingOnNewLine(in output: NSMutableAttributedString) {
        ensureTrailingNewline(in: output)
    }

    static func applyBlockSpacingAfter(
        to output: NSMutableAttributedString,
        marginBottom: CGFloat
    ) {
        guard marginBottom > 0, output.length > 0 else { return }

        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 1
        style.maximumLineHeight = 1
        style.paragraphSpacing = marginBottom

        let spacer = NSMutableAttributedString(attributedString: newline)
        spacer.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: 1))
        output.append(spacer)
    }
}
