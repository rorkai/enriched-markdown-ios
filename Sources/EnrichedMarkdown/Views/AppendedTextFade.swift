import UIKit

/// Fades in the characters that each render adds to the end of a text view's document.
///
/// A render whose markdown extends the previous markdown and whose text is longer starts a
/// fade of what it added. On every frame the layout manager draws the fading characters in
/// their own colors at the fade's opacity, through rendering attributes, which leave layout
/// alone, and only the paragraphs that hold them redraw. A short fade, such as the chunk a
/// stream adds, is painted whole. A longer one paints only the lines that the text view shows
/// in its window, and paints the lines that come into view when it resizes or scrolls before
/// they are drawn, so a frame costs what the screen shows, not what a render added or how
/// long the document is. Attachments, such as scrollable code blocks and tables, and the
/// drawn block decorations show at once.
@MainActor
final class AppendedTextFade {
    /// How long added text takes to reach full opacity.
    static let duration: CFTimeInterval = 0.3

    /// The most fading characters that a frame paints whole, without first finding the lines
    /// on screen. That covers what a stream adds in 0.3 s and paints in about a millisecond
    /// even when every word has a color of its own.
    static let wholePaintLimit = 500

    /// The attributes that color text and the lines drawn through and under it.
    private static let colorKeys: [NSAttributedString.Key] = [.foregroundColor, .underlineColor, .strikethroughColor]

    /// Added text from `location` up to the next fade or the end of the document.
    private struct Fade {
        let location: Int
        let startTime: CFTimeInterval
    }

    /// The characters on the lines that the text view showed in its window, and the part of
    /// the text view that the window showed then.
    private struct ShownLines {
        let shown: CGRect
        let range: NSRange
    }

    /// The clock that fades are timed by, which tests replace.
    var now: () -> CFTimeInterval = CACurrentMediaTime

    private weak var textView: UITextView?

    /// The fades in progress, ordered by location.
    private var fades: [Fade] = []
    private var displayLink: CADisplayLink?

    /// The range that carries rendering attributes, or nil when none does.
    private var paintedRange: NSRange?

    /// The lines on screen, kept until the text changes or the window shows another part of
    /// the text view.
    private var shownLines: ShownLines?

    init(textView: UITextView) {
        self.textView = textView
    }

    /// Starts fading what `next` adds to `previous`, once the text view shows `next`, and
    /// ends every fade when `next` does not add to `previous`.
    ///
    /// The first frame of the fade is painted before this returns, so added text never
    /// shows at full opacity first.
    func textDidChange(
        from previous: NSAttributedString,
        markdown previousMarkdown: String?,
        to next: NSAttributedString,
        markdown nextMarkdown: String?
    ) {
        clearPaintedRange()
        shownLines = nil
        guard let location = Self.appendedLocation(
            from: previous,
            markdown: previousMarkdown,
            to: next,
            markdown: nextMarkdown
        ) else {
            stop()
            return
        }
        fades.removeAll { $0.location >= location }
        fades.append(Fade(location: location, startTime: now()))
        paintFrame()
        startDisplayLink()
    }

    /// Ends every fade when a render that draws the same text comes from markdown that does
    /// not extend the previous markdown, because the text it shows then replaced the old.
    func sameTextDidRender(markdown previousMarkdown: String?, to nextMarkdown: String?) {
        guard !Self.markdown(nextMarkdown, extends: previousMarkdown) else { return }
        stop()
    }

    /// Paints the lines that came into view, before they are drawn, when the window shows
    /// another part of a text view whose fade is too long to paint whole.
    func viewportDidChange() {
        guard let textView, let shownLines, shownLines.shown != Self.shownArea(of: textView) else { return }
        paintFrame()
    }

    /// Ends every fade and shows the text at full opacity.
    func stop() {
        fades.removeAll()
        shownLines = nil
        clearPaintedRange()
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Paints the fading characters at their opacity for the current time, and stops once
    /// none fades.
    func paintFrame() {
        let time = now()
        guard let textView, let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager else {
            stop()
            return
        }
        let length = textView.textStorage.length
        let finished = fades.indices.filter { time - fades[$0].startTime >= Self.duration }
        guard finished.count < fades.count else {
            stop()
            return
        }
        var changedRange: NSRange?
        for index in finished.reversed() {
            if let paintedRange, let fadeRange = fadeRange(at: index, length: length) {
                let range = NSIntersectionRange(fadeRange, paintedRange)
                if range.length > 0 {
                    removeRenderingAttributes(in: range, layoutManager: layoutManager, contentManager: contentManager)
                    changedRange = Self.union(changedRange, range)
                }
            }
            fades.remove(at: index)
        }
        let paintableRange = paintableRange(from: fades[0].location, length: length, in: textView)
        for index in fades.indices {
            guard let fadeRange = fadeRange(at: index, length: length) else { continue }
            let range = NSIntersectionRange(fadeRange, paintableRange)
            guard range.length > 0 else { continue }
            let progress = (time - fades[index].startTime) / Self.duration
            paint(range, at: CGFloat(progress * (2 - progress)), in: textView)
            paintedRange = Self.union(paintedRange, range)
            changedRange = Self.union(changedRange, range)
        }
        if let changedRange {
            redraw(changedRange, in: textView)
        }
    }

    /// Where the added text starts in `next`, or nil when `next` is not an addition to
    /// `previous`.
    ///
    /// Text is added when the markdown grows by text at its end and the rendered text grows
    /// with it. The fade covers as many characters at the end as the rendered text grew by.
    /// A render can restyle text it rendered before, as when a closing `**` turns literal
    /// asterisks into bold, so the strings can part well before the new text, and fading from
    /// there would fade in text that already showed. The start moves back to the start of the
    /// character it falls inside, such as an emoji that replaced the last character before.
    static func appendedLocation(
        from previous: NSAttributedString,
        markdown previousMarkdown: String?,
        to next: NSAttributedString,
        markdown nextMarkdown: String?
    ) -> Int? {
        guard markdown(nextMarkdown, extends: previousMarkdown),
              previous.length > 0, next.length > previous.length else { return nil }
        return (next.string as NSString).rangeOfComposedCharacterSequence(at: previous.length).location
    }

    /// Whether `next` is `previous` with more text at its end.
    ///
    /// The strings are compared as blocks of UTF-8 bytes, because walking a long document
    /// character by character on every streamed chunk takes milliseconds of the main thread.
    static func markdown(_ next: String?, extends previous: String?) -> Bool {
        guard var next, var previous else { return false }
        return next.withUTF8 { nextBytes in
            previous.withUTF8 { previousBytes in
                nextBytes.count > previousBytes.count && (
                    previousBytes.isEmpty
                        || memcmp(nextBytes.baseAddress, previousBytes.baseAddress, previousBytes.count) == 0
                )
            }
        }
    }

    /// Draws the characters in `range` in their own colors at `opacity`, one run of each color
    /// at a time, so text in one color with bold or code inside it costs one run.
    private func paint(_ range: NSRange, at opacity: CGFloat, in textView: UITextView) {
        guard let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              let rangeStart = contentManager.location(contentManager.documentRange.location, offsetBy: range.location)
        else { return }
        let fallback = textView.textColor ?? .label
        let traits = textView.traitCollection
        for key in Self.colorKeys {
            var location = rangeStart
            var offset = range.location
            textView.textStorage.enumerateAttribute(key, in: range) { value, runRange, _ in
                guard let value = value as? UIColor ?? (key == .foregroundColor ? fallback : nil),
                      let start = contentManager.location(location, offsetBy: runRange.location - offset),
                      let end = contentManager.location(start, offsetBy: runRange.length),
                      let textRange = NSTextRange(location: start, end: end) else { return }
                location = end
                offset = NSMaxRange(runRange)
                let color = value.resolvedColor(with: traits)
                layoutManager.addRenderingAttribute(
                    key,
                    value: color.withAlphaComponent(color.cgColor.alpha * opacity),
                    for: textRange
                )
            }
        }
    }

    /// The text of the fade at `index`, up to the next fade or the end of a document of
    /// `length` characters, or nil when it is empty.
    private func fadeRange(at index: Int, length: Int) -> NSRange? {
        let start = min(fades[index].location, length)
        let end = index + 1 < fades.count ? min(fades[index + 1].location, length) : length
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// The fading characters from `start` on that a frame paints.
    private func paintableRange(from start: Int, length: Int, in textView: UITextView) -> NSRange {
        let fadingRange = NSRange(location: start, length: max(length - start, 0))
        guard fadingRange.length > Self.wholePaintLimit else { return fadingRange }
        let shown = Self.shownArea(of: textView)
        if let shownLines, shownLines.shown == shown {
            return shownLines.range
        }
        let range = lines(from: start, within: shown, of: textView)
        shownLines = ShownLines(shown: shown, range: range)
        return range
    }

    /// The part of the text view that its window shows, in the text view's coordinates. The
    /// text view clips what it draws to its bounds.
    private static func shownArea(of textView: UITextView) -> CGRect {
        guard let window = textView.window else { return .null }
        return textView.bounds.intersection(textView.convert(window.bounds, from: window))
    }

    /// The characters on the lines from `start` on that reach into `shown`.
    private func lines(from start: Int, within shown: CGRect, of textView: UITextView) -> NSRange {
        let none = NSRange(location: start, length: 0)
        guard !shown.isEmpty,
              let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              let location = contentManager.location(contentManager.documentRange.location, offsetBy: start)
        else { return none }
        let top = shown.minY - textView.textContainerInset.top
        let bottom = shown.maxY - textView.textContainerInset.top
        var range: NSRange?
        layoutManager.enumerateTextLayoutFragments(from: location, options: .ensuresLayout) { fragment in
            let frame = fragment.layoutFragmentFrame
            guard frame.minY < bottom else { return false }
            guard frame.maxY > top, let paragraph = fragment.textElement?.elementRange?.location else { return true }
            let paragraphStart = contentManager.offset(from: contentManager.documentRange.location, to: paragraph)
            for line in fragment.textLineFragments {
                let lineFrame = line.typographicBounds.offsetBy(dx: 0, dy: frame.minY)
                guard lineFrame.maxY > top, lineFrame.minY < bottom else { continue }
                let lineRange = NSRange(
                    location: paragraphStart + line.characterRange.location,
                    length: line.characterRange.length
                )
                range = Self.union(range, lineRange)
            }
            return true
        }
        return range ?? none
    }

    /// Redraws the paragraphs that hold `range`.
    ///
    /// The text view draws every paragraph in a view of its own, and redrawing the whole text
    /// view redraws all of them, which takes hundreds of milliseconds in a long document.
    private func redraw(_ range: NSRange, in textView: UITextView) {
        guard let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              let first = contentManager.location(contentManager.documentRange.location, offsetBy: range.location),
              let last = contentManager.location(first, offsetBy: max(range.length - 1, 0)),
              let firstFragment = layoutManager.textLayoutFragment(for: first),
              let lastFragment = layoutManager.textLayoutFragment(for: last)
        else {
            textView.setNeedsDisplay()
            return
        }
        let area = [firstFragment, lastFragment].reduce(CGRect.null) { area, fragment in
            let frame = fragment.layoutFragmentFrame
            return area.union(frame).union(fragment.renderingSurfaceBounds.offsetBy(dx: frame.minX, dy: frame.minY))
        }
        textView.setNeedsDisplay(CGRect(
            x: textView.bounds.minX,
            y: area.minY + textView.textContainerInset.top,
            width: textView.bounds.width,
            height: area.height
        ))
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        paintFrame()
    }

    private func removeRenderingAttributes(
        in range: NSRange,
        layoutManager: NSTextLayoutManager,
        contentManager: NSTextContentManager
    ) {
        guard let textRange = TextLayoutHelpers.textRange(range, in: contentManager) else { return }
        for key in Self.colorKeys {
            layoutManager.removeRenderingAttribute(key, for: textRange)
        }
    }

    private func clearPaintedRange() {
        defer { paintedRange = nil }
        guard let paintedRange, let textView, let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager else { return }
        let range = NSIntersectionRange(paintedRange, NSRange(location: 0, length: textView.textStorage.length))
        guard range.length > 0 else { return }
        removeRenderingAttributes(in: range, layoutManager: layoutManager, contentManager: contentManager)
        redraw(range, in: textView)
    }

    private static func union(_ range: NSRange?, _ other: NSRange) -> NSRange {
        range.map { NSUnionRange($0, other) } ?? other
    }
}
