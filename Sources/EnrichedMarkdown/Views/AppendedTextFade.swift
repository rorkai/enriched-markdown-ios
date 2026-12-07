import UIKit

/// Fades in the characters that each render adds to the end of a text view's document.
///
/// A render whose markdown extends the previous markdown and whose text is longer starts a
/// fade of what it added. On every frame the layout manager draws the fading characters
/// that are on screen in their own colors at the fade's opacity, through rendering
/// attributes, which leave layout alone, and the text view redraws. A frame reads only the
/// fading text on screen, so its cost follows what the screen shows, not how much a render
/// added. Attachments, such as scrollable code blocks and tables, and the drawn block
/// decorations show at once.
@MainActor
final class AppendedTextFade {
    /// How long added text takes to reach full opacity.
    static let duration: CFTimeInterval = 0.3

    /// The attributes that color text and the lines drawn through and under it.
    private static let colorKeys: [NSAttributedString.Key] = [.foregroundColor, .underlineColor, .strikethroughColor]

    /// Added text from `location` up to the next fade or the end of the document.
    private struct Fade {
        let location: Int
        let startTime: CFTimeInterval
    }

    /// The clock that fades are timed by, which tests replace.
    var now: () -> CFTimeInterval = CACurrentMediaTime

    private weak var textView: UITextView?

    /// The fades in progress, ordered by location.
    private var fades: [Fade] = []
    private var displayLink: CADisplayLink?

    /// The range that carries rendering attributes, or nil when none does.
    private var paintedRange: NSRange?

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

    /// Ends every fade and shows the text at full opacity.
    func stop() {
        fades.removeAll()
        clearPaintedRange()
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Paints the fading characters on screen at their opacity for the current time, and
    /// stops once none fades.
    func paintFrame() {
        let time = now()
        guard let textView, let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager else {
            stop()
            return
        }
        let text = textView.textStorage
        let finished = fades.indices.filter { time - fades[$0].startTime >= Self.duration }
        guard finished.count < fades.count else {
            stop()
            return
        }
        for index in finished.reversed() {
            if let range = fadeRange(at: index, length: text.length) {
                removeRenderingAttributes(in: range, layoutManager: layoutManager, contentManager: contentManager)
            }
            fades.remove(at: index)
        }
        guard let visibleRange = visibleRange(of: textView) else { return }
        for index in fades.indices {
            guard let fadeRange = fadeRange(at: index, length: text.length) else { continue }
            let range = NSIntersectionRange(fadeRange, visibleRange)
            guard range.length > 0 else { continue }
            let progress = (time - fades[index].startTime) / Self.duration
            paint(range, at: CGFloat(progress * (2 - progress)), in: textView)
            paintedRange = paintedRange.map { NSUnionRange($0, range) } ?? range
        }
        textView.setNeedsDisplay()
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
        guard let previousMarkdown, let nextMarkdown,
              nextMarkdown.utf8.count > previousMarkdown.utf8.count,
              nextMarkdown.utf8.starts(with: previousMarkdown.utf8),
              previous.length > 0, next.length > previous.length else { return nil }
        return (next.string as NSString).rangeOfComposedCharacterSequence(at: previous.length).location
    }

    /// Draws the characters in `range` in their own colors at `opacity`.
    private func paint(_ range: NSRange, at opacity: CGFloat, in textView: UITextView) {
        guard let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              var location = contentManager.location(contentManager.documentRange.location, offsetBy: range.location)
        else { return }
        var offset = range.location
        let fallback = textView.textColor ?? .label
        let traits = textView.traitCollection
        textView.textStorage.enumerateAttributes(in: range) { attributes, runRange, _ in
            guard let start = contentManager.location(location, offsetBy: runRange.location - offset),
                  let end = contentManager.location(start, offsetBy: runRange.length),
                  let textRange = NSTextRange(location: start, end: end) else { return }
            location = end
            offset = NSMaxRange(runRange)
            for key in Self.colorKeys {
                guard let value = attributes[key] as? UIColor ?? (key == .foregroundColor ? fallback : nil)
                else { continue }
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

    /// The characters that the window shows, or nil when the text view is not in a window.
    ///
    /// A render paints its first frame before the text view takes the height of its new text,
    /// so text below the text view's bounds counts as shown when the window reaches below them.
    private func visibleRange(of textView: UITextView) -> NSRange? {
        guard let window = textView.window else { return nil }
        let shown = textView.convert(window.bounds, from: window)
        let bounds = textView.bounds
        let length = textView.textStorage.length
        let left = max(shown.minX, bounds.minX)
        let right = min(shown.maxX, bounds.maxX)
        guard shown.maxY > bounds.minY, left < right else { return NSRange(location: 0, length: 0) }
        func offsets(atHeight height: CGFloat) -> [Int] {
            [CGPoint(x: left, y: height), CGPoint(x: right, y: height)].compactMap { point in
                textView.closestPosition(to: point).map {
                    textView.offset(from: textView.beginningOfDocument, to: $0)
                }
            }
        }
        let start = shown.minY <= bounds.minY ? 0 : offsets(atHeight: shown.minY).min() ?? 0
        let end = shown.maxY >= bounds.maxY ? length : offsets(atHeight: shown.maxY).max().map { $0 + 1 } ?? length
        return NSRange(location: start, length: max(end - start, 0))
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
        if range.length > 0 {
            removeRenderingAttributes(in: range, layoutManager: layoutManager, contentManager: contentManager)
        }
        textView.setNeedsDisplay()
    }
}
