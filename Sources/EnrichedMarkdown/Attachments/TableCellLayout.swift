import UIKit

/// One table cell's text, laid out once at its column's width with TextKit 2. The table draws the
/// cell with string drawing, and finds tapped links and masks fading text with this layout.
///
/// TextKit 2 places lines and attachments where string drawing does, except that string drawing
/// aligns a paragraph with natural alignment to the left even when it runs right to left. The
/// layout aligns such a paragraph to the left too, so that it finds each glyph where the table
/// draws it.
@MainActor
final class TableCellLayout {
    private let contentStorage = NSTextContentStorage()
    private let layoutManager = NSTextLayoutManager()
    private let text: NSAttributedString
    private var cachedInk: (top: CGFloat, bottom: CGFloat)??

    init(text: NSAttributedString, width: CGFloat) {
        self.text = text
        let container = NSTextContainer(size: CGSize(width: width, height: 0))
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        contentStorage.attributedString = Self.aligningNaturalParagraphsLeft(text)
        layoutManager.ensureLayout(for: layoutManager.documentRange)
    }

    /// The link of the character whose glyph is drawn within 4 points of `point`, if there is one.
    /// The point is relative to the top left corner of the text.
    func link(near point: CGPoint) -> URL? {
        guard let fragment = layoutManager.textLayoutFragment(for: point) else { return nil }
        let paragraph = contentStorage.offset(from: contentStorage.documentRange.location, to: fragment.rangeInElement.location)
        let frame = fragment.layoutFragmentFrame
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        let lines = fragment.textLineFragments
        guard let line = lines.first(where: { local.y < $0.typographicBounds.maxY }) ?? lines.last else { return nil }
        let caret = line.characterIndex(for: CGPoint(
            x: local.x - line.typographicBounds.minX,
            y: local.y - line.typographicBounds.minY
        ))
        let glyphs = [caret - 1, caret]
            .filter { NSLocationInRange($0, line.characterRange) }
            .compactMap { index in rect(of: paragraph + index).map { (index: paragraph + index, rect: $0) } }
        guard let nearest = glyphs.min(by: { distance(from: point, to: $0.rect) < distance(from: point, to: $1.rect) }),
              nearest.rect.insetBy(dx: -4, dy: -4).contains(point),
              nearest.index < text.length
        else { return nil }
        let value = text.attribute(.link, at: nearest.index, effectiveRange: nil)
        if let url = value as? URL { return url }
        if let string = value as? String { return URL(string: string) }
        return nil
    }

    /// The top and the bottom of the shaped glyphs' ink, relative to the top of the text, or nil
    /// for text without glyphs.
    var inkExtent: (top: CGFloat, bottom: CGFloat)? {
        if let cachedInk { return cachedInk }
        var extent: (top: CGFloat, bottom: CGFloat)?
        layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location, options: .ensuresLayout) { fragment in
            let frame = fragment.layoutFragmentFrame
            for line in fragment.textLineFragments {
                let ink = ShapedText.inkOverhang(
                    of: line.attributedString.attributedSubstring(from: line.characterRange),
                    baseline: line.glyphOrigin.y,
                    height: line.typographicBounds.height
                )
                guard ink.top.isFinite, ink.bottom.isFinite else { continue }
                let top = frame.minY + line.typographicBounds.minY - ink.top
                let bottom = frame.minY + line.typographicBounds.maxY + ink.bottom
                extent = (min(extent?.top ?? top, top), max(extent?.bottom ?? bottom, bottom))
            }
            return true
        }
        cachedInk = .some(extent)
        return extent
    }

    /// Where the text from `offset` on is drawn, relative to the top left corner of the text, as
    /// the fade of appended text covers it in a text view. Lines run from `left` to `right`, and
    /// the area ends at `bottom`. Returns nil if glyphs on each side of an edge between shown and
    /// new text reach across it, because no mask can then hide only the new ones.
    func area(from offset: Int, left: CGFloat, right: CGFloat, bottom: CGFloat) -> [CGRect]? {
        guard offset < text.length else { return [] }
        let canvas = CGRect(x: left, y: 0, width: right - left, height: bottom)
        return AppendedTextFade.area(from: offset, in: layoutManager, within: canvas)
    }

    private func rect(of index: Int) -> CGRect? {
        guard let start = contentStorage.location(contentStorage.documentRange.location, offsetBy: index),
              let end = contentStorage.location(start, offsetBy: 1),
              let range = NSTextRange(location: start, end: end)
        else { return nil }
        var union = CGRect.null
        layoutManager.enumerateTextSegments(in: range, type: .standard, options: .rangeNotRequired) { _, segment, _, _ in
            union = union.union(segment)
            return true
        }
        return union.isNull ? nil : union
    }

    private func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }

    private static func aligningNaturalParagraphsLeft(_ text: NSAttributedString) -> NSAttributedString {
        let aligned = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let style = value as? NSParagraphStyle ?? .default
            guard style.alignment == .natural, let left = style.mutableCopy() as? NSMutableParagraphStyle else { return }
            left.alignment = .left
            aligned.addAttribute(.paragraphStyle, value: left, range: range)
        }
        return aligned
    }
}
