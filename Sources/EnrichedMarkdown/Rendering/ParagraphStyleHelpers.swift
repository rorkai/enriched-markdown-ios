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

    /// Sets the lines of `range` as `layout` says.
    static func applyLineHeight(to output: NSMutableAttributedString, range: NSRange, layout: LineHeightLayout) {
        guard range.length > 0 else { return }
        let style = getOrCreateParagraphStyle(in: output, at: range.location)
        setLineHeight(of: style, as: layout, for: output, in: range)
        output.addAttribute(.paragraphStyle, value: style, range: range)
    }

    /// Sets the line height of `style` for the text of `range` as `layout` says.
    ///
    /// TextKit adds the leading of a line's first font below the line. If a font other than the
    /// block's sets most of the text, as in a paragraph of inline code, the minimum makes up the
    /// difference between the two leadings, so the lines stay the theme's line height apart.
    ///
    /// If the text holds a font taller than the block's or an attachment, such as typeset math,
    /// there is no maximum, so a line grows to fit them. The multiple then stays at least 1,
    /// because a smaller one would set the taller glyphs closer than their own height, and
    /// TextKit 1 would shrink the line of an attachment below the attachment. Otherwise every
    /// line is exactly the minimum, so a superscript that rises off the baseline does not make
    /// its line taller.
    static func setLineHeight(
        of style: NSMutableParagraphStyle,
        as layout: LineHeightLayout,
        for text: NSAttributedString,
        in range: NSRange
    ) {
        let fonts = ShapingFonts(of: text, in: range)
        let needsItsOwnHeight = fonts.hasAttachment || fonts.height > layout.fontHeight + 0.5
        var minimum = layout.minimum
        if let leading = layout.leading, let textLeading = fonts.dominantLeading {
            minimum += leading - textLeading
        }
        minimum = max(minimum, 0)
        style.lineSpacing = 0
        style.lineHeightMultiple = needsItsOwnHeight ? max(layout.multiple, 1) : layout.multiple
        style.minimumLineHeight = minimum
        style.maximumLineHeight = needsItsOwnHeight ? 0 : minimum
    }

    /// Whether a quote or a list around the paragraph whose first character has `attributes`
    /// leaves its line height as the paragraph's own renderer set it. Headings, code, tables,
    /// rules and the spacer lines of a block keep their own, and the quote or the list only
    /// moves them with its indentation. A spacer line has a fixed height and no multiple, while
    /// `setLineHeight(of:as:for:in:)` always sets a multiple.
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

    /// Sets every line of the code in `range` to one height, so the lines of code stay on one
    /// grid. The height is a line of the block's font at the layout's multiple. If Core Text
    /// substitutes a taller font for characters that the code's fonts lack, the height is a line
    /// of that font instead, so its glyphs never reach into the next line.
    static func applyCodeLineHeight(to output: NSMutableAttributedString, range: NSRange, layout: LineHeightLayout) {
        guard range.length > 0 else { return }
        let fonts = ShapingFonts(of: output, in: range, unsetFont: CodeBlockAttachmentStyle.defaultFont)
        var height = layout.minimum
        if fonts.height > layout.fontHeight + 0.5 {
            height = max(height, max(layout.multiple, 1) * fonts.height)
        }
        applyFixedLineHeight(to: output, range: range, height: height)
    }

    /// Sets every line of `range` to `height`, so the lines of code stay on one grid.
    static func applyFixedLineHeight(to output: NSMutableAttributedString, range: NSRange, height: CGFloat) {
        guard range.length > 0, height > 0 else { return }
        let style = getOrCreateParagraphStyle(in: output, at: range.location)
        style.lineSpacing = 0
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        output.addAttribute(.paragraphStyle, value: style, range: range)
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
