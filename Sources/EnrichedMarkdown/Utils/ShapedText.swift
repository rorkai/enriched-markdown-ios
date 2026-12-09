import CoreText
import UIKit

/// Text as Core Text shapes it for TextKit, for masks that must not split a glyph or cut its ink.
enum ShapedText {
    /// The first index at or after `index` in `line` where a shaped glyph starts, or the line's
    /// length if none does. Arabic draws lām and alif as one glyph, so a render that adds the alif
    /// after a shown lām would otherwise split that glyph. The glyph keeps the opacity it had, and
    /// the fade starts after it.
    static func glyphStart(atOrAfter index: Int, in line: NSAttributedString) -> Int {
        withRuns(of: line) { runs in
            var starts = IndexSet()
            for run in runs {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var indices = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetStringIndices(run, CFRange(), &indices)
                for (glyph, index) in zip(glyphs, indices) where glyph != CGGlyph(kCGFontIndexInvalid) {
                    starts.insert(index)
                }
            }
            return starts.integerGreaterThanOrEqualTo(index) ?? line.length
        }
    }

    /// How far the shaped glyphs of `line` reach above and below a line box `height` points tall
    /// whose baseline is `baseline` points below its top. Attachments do not count.
    static func inkOverhang(of line: NSAttributedString, baseline: CGFloat, height: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
        let depth = height - baseline
        return withRuns(of: line) { runs in
            runs.reduce((top: -CGFloat.infinity, bottom: -CGFloat.infinity)) { overhang, run in
                let ink = CTRunGetImageBounds(run, nil, CFRange())
                let isAttachment = line.attribute(.attachment, at: CTRunGetStringRange(run).location, effectiveRange: nil) != nil
                guard !ink.isEmpty, !isAttachment else { return overhang }
                return (max(overhang.top, ink.maxY - baseline), max(overhang.bottom, -ink.minY - depth))
            }
        }
    }

    /// Shapes `line` as one Core Text line and passes its glyph runs to `body`. A run does not
    /// retain its line, so the line outlives `body`.
    private static func withRuns<Result>(of line: NSAttributedString, _ body: ([CTRun]) -> Result) -> Result {
        let shaped = CTLineCreateWithAttributedString(line)
        return withExtendedLifetime(shaped) {
            body(CTLineGetGlyphRuns(shaped) as? [CTRun] ?? [])
        }
    }
}
