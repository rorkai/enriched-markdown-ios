import Foundation

/// A render of the shown markdown that keeps `MarkdownAttribute.sourceRange` on its runs, for Copy
/// as Markdown.
///
/// The view shows a render without source ranges, because a range on every run makes every later
/// attribute pass build a dictionary for that run. The store starts this render off the main thread
/// once the shown one applies. The selection menu then reads it, and waits only if the render has
/// not finished.
final class SourceRangeRender {
    private let condition = NSCondition()
    private var render: (() -> NSAttributedString)?
    private var rendered: NSAttributedString?
    private var isRendering = false

    init(_ render: @escaping () -> NSAttributedString) {
        self.render = render
    }

    /// Whether the render has finished.
    var isRendered: Bool {
        condition.lock()
        defer { condition.unlock() }
        return rendered != nil
    }

    /// Renders on the calling thread, unless another thread has already started.
    func renderIfNeeded() {
        condition.lock()
        guard !isRendering, rendered == nil else {
            condition.unlock()
            return
        }
        renderLocked()
    }

    /// The rendered text. If another thread is rendering, this waits for it. If no thread has
    /// started, this renders on the calling thread.
    var text: NSAttributedString {
        condition.lock()
        while isRendering {
            condition.wait()
        }
        if let rendered {
            condition.unlock()
            return rendered
        }
        return renderLocked()
    }

    /// `shown` with this render's source ranges on the characters that Copy as Markdown reads for
    /// `selection`, or `shown` itself if this render made other text.
    ///
    /// The slicer reads the range of every run in the selection and the full extent of the
    /// node at each end, so the ranges go on the selection grown to those two extents.
    func addingSourceRanges(to shown: NSAttributedString, around selection: NSRange) -> NSAttributedString {
        let text = text
        let length = text.length
        guard (text.string as NSString).isEqual(to: shown.string),
              let selection = selection.intersection(NSRange(location: 0, length: length)),
              selection.length > 0 else {
            return shown
        }
        let whole = NSRange(location: 0, length: length)
        var first = NSRange()
        var last = NSRange()
        _ = text.attribute(MarkdownAttribute.sourceRange, at: selection.location, longestEffectiveRange: &first, in: whole)
        _ = text.attribute(MarkdownAttribute.sourceRange, at: NSMaxRange(selection) - 1, longestEffectiveRange: &last, in: whole)
        let window = NSUnionRange(selection, NSUnionRange(first, last))

        let result = NSMutableAttributedString(attributedString: shown)
        text.enumerateAttribute(MarkdownAttribute.sourceRange, in: window) { value, run, _ in
            if let value {
                result.addAttribute(MarkdownAttribute.sourceRange, value: value, range: run)
            }
        }
        return result
    }

    @discardableResult
    private func renderLocked() -> NSAttributedString {
        let render = render
        isRendering = true
        condition.unlock()
        let text = render?() ?? NSAttributedString()
        condition.lock()
        rendered = text
        self.render = nil
        isRendering = false
        condition.broadcast()
        condition.unlock()
        return text
    }
}
