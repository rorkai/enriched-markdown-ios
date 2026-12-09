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

    /// Whether a quote or a list around the paragraph whose first character has `attributes`
    /// leaves its line height as the paragraph's own renderer set it. Headings, code, tables,
    /// rules and the spacer lines of a block keep their own, and the quote or the list only
    /// moves them with its indentation. A spacer line has a fixed height and no multiple.
    static func keepsItsOwnLineHeight(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        if attributes[MarkdownAttribute.headingLevel] != nil
            || MarkdownAttributeValue.boolValue(from: attributes[MarkdownAttribute.codeBlock]) {
            return true
        }
        if let style = attributes[.paragraphStyle] as? NSParagraphStyle, style.maximumLineHeight > 0, style.lineHeightMultiple == 0 {
            return true
        }
        switch attributes[.attachment] {
        case is CodeBlockAttachment, is TableAttachment, is ThematicBreakAttachment:
            return true
        default:
            return false
        }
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
