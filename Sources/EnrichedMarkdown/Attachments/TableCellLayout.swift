import UIKit

/// One table cell's text, laid out once at its column's width. The table measures, draws, finds
/// tapped links and masks fading text with this layout, so all four agree on where each glyph is.
final class TableCellLayout {
    private struct Line {
        let rect: CGRect
        let usedRect: CGRect
        let characters: NSRange
        /// How far below the line's top its baseline is.
        let baseline: CGFloat
    }

    private let storage: NSTextStorage
    private let layoutManager = NSLayoutManager()
    private let container = NSTextContainer(size: .zero)
    private var cachedLines: [Line]?
    private var cachedInk: (top: CGFloat, bottom: CGFloat)??

    init(text: NSAttributedString) {
        storage = NSTextStorage(attributedString: text)
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
    }

    /// Lays the text out `width` points wide, and returns the width of its widest line and the
    /// height of its lines. Empty text takes no room.
    @discardableResult
    func layOut(width: CGFloat) -> CGSize {
        if container.size.width != width {
            container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            cachedLines = nil
            cachedInk = nil
        }
        let used = lines.reduce(CGRect.null) { $0.union($1.usedRect) }
        return used.isNull ? .zero : CGSize(width: used.width, height: used.maxY)
    }

    /// Draws the text with its top left corner at `origin` in the current graphics context.
    func draw(at origin: CGPoint) {
        let glyphs = layoutManager.glyphRange(for: container)
        guard glyphs.length > 0 else { return }
        layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }

    /// The link of the character whose glyph is drawn within 4 points of `point`, if there is one.
    /// The point is relative to the top left corner of the text.
    func link(near point: CGPoint) -> URL? {
        guard layoutManager.numberOfGlyphs > 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: container)
        guard glyph < layoutManager.numberOfGlyphs else { return nil }
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        guard rect.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        let value = storage.attribute(.link, at: index, effectiveRange: nil)
        if let url = value as? URL { return url }
        if let string = value as? String { return URL(string: string) }
        return nil
    }

    /// The top and the bottom of the shaped glyphs' ink, relative to the top of the text, or nil
    /// for text without glyphs.
    var inkExtent: (top: CGFloat, bottom: CGFloat)? {
        if let cachedInk { return cachedInk }
        var extent: (top: CGFloat, bottom: CGFloat)?
        for line in lines {
            let ink = ShapedText.inkOverhang(of: substring(of: line), baseline: line.baseline, height: line.rect.height)
            guard ink.top.isFinite, ink.bottom.isFinite else { continue }
            let top = line.rect.minY - ink.top
            let bottom = line.rect.maxY + ink.bottom
            extent = (min(extent?.top ?? top, top), max(extent?.bottom ?? bottom, bottom))
        }
        cachedInk = .some(extent)
        return extent
    }

    /// Where the text from `offset` on is drawn, relative to the top left corner of the text. The
    /// area is the rest of the offset's line, widened to `left` or `right` where it reaches the
    /// line's end, and everything below that line down to `bottom`. Returns nil if glyphs on each
    /// side of an edge between shown and new text reach across it, because no mask can then hide
    /// only the new ones.
    ///
    /// An offset inside a composed character, such as a skin tone after a thumbs-up, or inside a
    /// shaped glyph, such as Arabic lām-alif, moves past it, so that character keeps the opacity
    /// it had.
    func area(from offset: Int, left: CGFloat, right: CGFloat, bottom: CGFloat) -> [CGRect]? {
        let text = storage.string as NSString
        var start = offset
        if start < text.length {
            let character = text.rangeOfComposedCharacterSequence(at: start)
            if character.location < start { start = NSMaxRange(character) }
        }
        let lines = lines
        guard var index = lines.firstIndex(where: { NSMaxRange($0.characters) > start }) else { return [] }
        while index < lines.count {
            let line = lines[index]
            let local = max(start, line.characters.location) - line.characters.location
            let shaped = ShapedText.glyphStart(atOrAfter: local, in: substring(of: line))
            if shaped < line.characters.length {
                start = line.characters.location + shaped
                break
            }
            index += 1
        }
        guard index < lines.count else { return [] }
        let line = lines[index]
        var edges: [(above: Int?, below: Int)] = [(index > 0 ? index - 1 : nil, index)]
        var rects: [CGRect] = []
        var top = line.rect.minY
        if start > line.characters.location {
            let characters = NSRange(location: start, length: NSMaxRange(line.characters) - start)
            let glyphs = layoutManager.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphs,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: container
            ) { enclosing, _ in
                let minX = enclosing.minX <= line.usedRect.minX + 0.5 ? left : enclosing.minX
                let maxX = enclosing.maxX >= line.usedRect.maxX - 0.5 ? right : enclosing.maxX
                rects.append(CGRect(x: minX, y: line.rect.minY, width: maxX - minX, height: line.rect.height))
            }
            top = line.rect.maxY
            if index + 1 < lines.count {
                edges.append((index, index + 1))
            }
        }
        guard inkStaysApart(across: edges, in: lines) else { return nil }
        if top < bottom {
            rects.append(CGRect(x: left, y: top, width: right - left, height: bottom - top))
        }
        return rects
    }

    private var lines: [Line] {
        if let cachedLines { return cachedLines }
        var lines: [Line] = []
        let glyphs = layoutManager.glyphRange(for: container)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { [layoutManager] rect, usedRect, _, lineGlyphs, _ in
            lines.append(Line(
                rect: rect,
                usedRect: usedRect,
                characters: layoutManager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil),
                baseline: layoutManager.location(forGlyphAt: lineGlyphs.location).y
            ))
        }
        cachedLines = lines
        return lines
    }

    private func substring(of line: Line) -> NSAttributedString {
        storage.attributedSubstring(from: line.characters)
    }

    /// Whether the glyphs on each side of each edge between two lines stay on their own side.
    private func inkStaysApart(across edges: [(above: Int?, below: Int)], in lines: [Line]) -> Bool {
        func overhang(of line: Line) -> (top: CGFloat, bottom: CGFloat) {
            ShapedText.inkOverhang(of: substring(of: line), baseline: line.baseline, height: line.rect.height)
        }
        return edges.allSatisfy { edge in
            (edge.above.map { overhang(of: lines[$0]).bottom <= 0 } ?? true) && overhang(of: lines[edge.below]).top <= 0
        }
    }
}
