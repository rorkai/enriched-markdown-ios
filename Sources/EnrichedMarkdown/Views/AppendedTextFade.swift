import UIKit

/// Fades in the characters that each new render adds to the end of a text view's document.
///
/// A render that grows the document starts a fade of what it added. On every frame the
/// layout manager draws the fading characters in their own colors at the fade's opacity,
/// through rendering attributes, which leave layout alone. Attachments, such as code blocks
/// and tables, and the drawn block decorations show at once.
@MainActor
final class AppendedTextFade {
    /// How long added text takes to reach full opacity.
    static let duration: CFTimeInterval = 0.3

    /// Added text from `location` up to the next fade or the end of the document.
    private struct Fade {
        let location: Int
        let startTime: CFTimeInterval
    }

    private weak var textView: UITextView?
    private var fades: [Fade] = []
    private var displayLink: CADisplayLink?

    /// The range that carries the rendering attributes of the last frame.
    private var paintedRange: NSRange?

    init(textView: UITextView) {
        self.textView = textView
    }

    /// Starts fading what `next` adds to `previous`, once the text view shows `next`.
    ///
    /// The first frame of the fade is painted before this returns, so added text never
    /// shows at full opacity first.
    func textDidChange(from previous: NSAttributedString, to next: NSAttributedString) {
        guard let location = Self.appendedLocation(from: previous, to: next) else {
            paint(at: CACurrentMediaTime())
            return
        }
        let now = CACurrentMediaTime()
        fades.removeAll { $0.location >= location }
        fades.append(Fade(location: location, startTime: now))
        paint(at: now)
        startDisplayLink()
    }

    /// Ends every fade and shows the text at full opacity.
    func stop() {
        fades.removeAll()
        clearPaintedRange()
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Where the added text starts in `next`, or nil when `next` is the first text or no longer
    /// than `previous`.
    ///
    /// The fade covers as many characters at the end as the document grew by. A render can
    /// restyle text it rendered before, as when a closing `**` turns literal asterisks into
    /// bold, so the strings can part well before the new text, and fading from there would
    /// fade in text that already showed.
    static func appendedLocation(from previous: NSAttributedString, to next: NSAttributedString) -> Int? {
        guard previous.length > 0, next.length > previous.length else { return nil }
        return previous.length
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        paint(at: CACurrentMediaTime())
    }

    /// Paints the fading characters at their opacity for `time`, and stops once none fades.
    private func paint(at time: CFTimeInterval) {
        clearPaintedRange()
        fades.removeAll { time - $0.startTime >= Self.duration }
        guard let textView, let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager, !fades.isEmpty else {
            stop()
            return
        }
        let text = textView.textStorage
        let ordered = fades.sorted { $0.location < $1.location }
        var painted: NSRange?
        for (index, fade) in ordered.enumerated() {
            let start = min(fade.location, text.length)
            let end = index + 1 < ordered.count ? min(ordered[index + 1].location, text.length) : text.length
            guard end > start else { continue }
            let range = NSRange(location: start, length: end - start)
            let progress = (time - fade.startTime) / Self.duration
            let opacity = CGFloat(progress * (2 - progress))
            text.enumerateAttribute(.foregroundColor, in: range) { value, runRange, _ in
                guard let textRange = TextLayoutHelpers.textRange(runRange, in: contentManager) else { return }
                let color = ((value as? UIColor) ?? textView.textColor ?? .label)
                    .resolvedColor(with: textView.traitCollection)
                let faded = color.withAlphaComponent(color.cgColor.alpha * opacity)
                layoutManager.addRenderingAttribute(.foregroundColor, value: faded, for: textRange)
            }
            painted = painted.map { NSUnionRange($0, range) } ?? range
        }
        paintedRange = painted
    }

    private func clearPaintedRange() {
        defer { paintedRange = nil }
        guard let paintedRange, let textView, let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager else { return }
        let length = textView.textStorage.length
        let range = NSIntersectionRange(paintedRange, NSRange(location: 0, length: length))
        guard range.length > 0,
              let textRange = TextLayoutHelpers.textRange(range, in: contentManager) else { return }
        layoutManager.removeRenderingAttribute(.foregroundColor, for: textRange)
    }
}
