import UIKit

/// Fades in the text that each render adds to the end of a text view's document.
///
/// Opacity goes through rendering attributes, so a fade never changes layout. The limits
/// below keep each frame cheap. A larger addition usually comes from loaded history rather
/// than a stream, so it shows at once.
@MainActor
final class AppendedTextFade {
    static let duration: CFTimeInterval = 0.3

    /// Streamed replies added at most 426 characters during one fade (2026-12-08). Recheck if
    /// streams get faster.
    static let longestFade = 500

    /// Highlighted code can change color on every character. 500 single-character runs took 8
    /// to 20 ms a frame (2026-12-08).
    static let mostFadingColorRuns = 150

    /// A fading paragraph redraws whole on every frame. One of 25,000 characters took 106 ms,
    /// and streamed paragraphs stayed under 1,600 characters (2026-12-08).
    static let longestRedraw = 2_000

    private static let colorKeys: [NSAttributedString.Key] = [.foregroundColor, .underlineColor, .strikethroughColor]

    /// Covers the text from `location` to the next fade or the end of the document.
    private struct Fade {
        let location: Int
        let startTime: CFTimeInterval
    }

    /// Tests replace the clock.
    var now: () -> CFTimeInterval = CACurrentMediaTime

    private weak var textView: UITextView?

    /// Ordered by location.
    private var fades: [Fade] = []
    private var displayLink: CADisplayLink?
    private var paintedRange: NSRange?

    init(textView: UITextView) {
        self.textView = textView
    }

    /// Starts fading what `next` adds to `previous`, or ends every fade if `next` is not an
    /// addition. Call it after the text view shows `next`. It paints the first frame before
    /// it returns, so new text never flashes at full opacity.
    ///
    /// Each render creates new attachments, so the same text can compare unequal. If the
    /// markdown only grew and the characters did not change, the fades keep running. If the
    /// fading text would pass a limit, the oldest fades end early, or all of them if the new
    /// text passes it alone.
    func textDidChange(
        from previous: NSAttributedString,
        markdown previousMarkdown: String?,
        to next: NSAttributedString,
        markdown nextMarkdown: String?
    ) {
        clearPaintedRange()
        if Self.markdown(nextMarkdown, extends: previousMarkdown),
           previous.length == next.length, (previous.string as NSString).isEqual(to: next.string) {
            paintFrame()
            return
        }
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
        while fades.count > 1, !fadingTextFits(in: next) {
            fades.removeFirst()
        }
        guard fadingTextFits(in: next) else {
            stop()
            return
        }
        paintFrame()
        startDisplayLink()
    }

    /// Ends every fade if the new markdown replaced the old one instead of extending it.
    func sameTextDidRender(markdown previousMarkdown: String?, to nextMarkdown: String?) {
        guard !Self.markdown(nextMarkdown, extends: previousMarkdown) else { return }
        stop()
    }

    /// Ends every fade and shows the text at full opacity.
    func stop() {
        fades.removeAll()
        clearPaintedRange()
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Paints the current frame, and stops once every fade has finished.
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
            if let range = fadeRange(at: index, length: length) {
                removeRenderingAttributes(in: range, layoutManager: layoutManager, contentManager: contentManager)
                changedRange = Self.union(changedRange, range)
            }
            fades.remove(at: index)
        }
        for index in fades.indices {
            guard let range = fadeRange(at: index, length: length) else { continue }
            let progress = (time - fades[index].startTime) / Self.duration
            paint(range, at: CGFloat(progress * (2 - progress)), in: textView)
            paintedRange = Self.union(paintedRange, range)
            changedRange = Self.union(changedRange, range)
        }
        if let changedRange {
            redraw(changedRange, in: textView)
        }
    }

    /// Where the added text starts in `next`, or nil if `next` is not an addition.
    ///
    /// The fade covers as many characters as the text grew by. The strings can differ much
    /// earlier, because a render can restyle older text, as when a closing `**` turns
    /// literal asterisks into bold.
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

    /// Whether `next` is `previous` with more at the end.
    ///
    /// Comparing characters took 43 ms for a 5 MB document, and bytes take 0.2 ms (2026-12-08).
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

    private func fadingTextFits(in text: NSAttributedString) -> Bool {
        guard let first = fades.first, text.length - first.location <= Self.longestFade else { return false }
        let paragraph = (text.string as NSString).paragraphRange(for: NSRange(location: first.location, length: 0))
        guard text.length - paragraph.location <= Self.longestRedraw else { return false }
        var runs = 0
        let range = NSRange(location: first.location, length: text.length - first.location)
        text.enumerateAttribute(.foregroundColor, in: range) { _, _, stop in
            runs += 1
            stop.pointee = ObjCBool(runs > Self.mostFadingColorRuns)
        }
        return runs <= Self.mostFadingColorRuns
    }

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

    private func fadeRange(at index: Int, length: Int) -> NSRange? {
        let start = min(fades[index].location, length)
        let end = index + 1 < fades.count ? min(fades[index + 1].location, length) : length
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// Redraws only the paragraphs that hold `range`. Redrawing the whole text view took 2.2 s
    /// at 5,000 paragraphs (2026-12-08).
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
