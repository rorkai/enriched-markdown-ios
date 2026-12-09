import UIKit

/// The source spans of the text node that produced a run. The run starts with that node's content.
/// Two instances with the same spans are equal, so two renders of the same markdown are equal too.
final class MarkdownSourceSpans: NSObject {
    let spans: [MarkdownSourceSpan]

    init(_ spans: [MarkdownSourceSpan]) {
        self.spans = spans
    }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? MarkdownSourceSpans)?.spans == spans
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(spans.count)
        hasher.combine(spans.first?.sourceStart)
        return hasher.finalize()
    }

    /// The offset in `run` of its first character that a source byte at or after `sourceStart`
    /// produced, or the run's length if there is none. Text the parser made up belongs to the
    /// span before it.
    func firstCharacter(producedAtOrAfter sourceStart: Int, in run: NSRange, of text: NSString) -> Int {
        var low = 0
        var high = spans.count
        while low < high {
            let middle = (low + high) / 2
            if spans[middle].sourceStart + spans[middle].sourceLength <= sourceStart {
                low = middle + 1
            } else {
                high = middle
            }
        }
        guard low < spans.count else { return run.length }
        let span = spans[low]
        let bytes = sourceStart - span.sourceStart
        guard bytes > 0 else { return min(span.contentStart, run.length) }
        if span.contentLength == span.sourceLength {
            return min(span.contentStart + bytes, run.length)
        }
        var offset = span.contentStart
        var walked = 0
        while walked < bytes, offset < min(span.contentStart + span.contentLength, run.length) {
            let unit = text.character(at: run.location + offset)
            if UTF16.isLeadSurrogate(unit) {
                walked += 4
                offset += 2
            } else {
                walked += unit < 0x80 ? 1 : unit < 0x800 ? 2 : 3
                offset += 1
            }
        }
        return min(offset, run.length)
    }
}

extension NSAttributedString {
    /// The index of the first character in `range` that has a source range or a source opener, if
    /// any does.
    func firstCharacterWithSourcePosition(in range: NSRange) -> Int? {
        var result: Int?
        enumerateAttributes(in: range) { attributes, run, stop in
            guard attributes[MarkdownAttribute.sourceRange] != nil || attributes[MarkdownAttribute.sourceOpener] != nil
            else { return }
            result = run.location
            stop.pointee = true
        }
        return result
    }

    /// The index after the last character that markdown bytes before `sourceStart` produced,
    /// read from the source ranges, spans and openers the renderer tags runs with. Characters
    /// without a source range, such as paragraph breaks, count as later ones. An attachment with a
    /// source opener belongs to the byte where it opens, and one without belongs to the byte where
    /// its source range starts. If a run without source spans has bytes on both sides of
    /// `sourceStart`, all of it counts as later text.
    func end(ofTextBefore sourceStart: Int) -> Int {
        var result = 0
        let whole = NSRange(location: 0, length: length)
        enumerateAttribute(MarkdownAttribute.sourceRange, in: whole, options: .reverse) { value, run, stop in
            let openers = attachmentOpeners(in: run, before: sourceStart)
            if let end = openers.end {
                result = end
                stop.pointee = true
                return
            }
            guard !openers.found, let bytes = (value as? NSValue)?.rangeValue, bytes.location < sourceStart else {
                return
            }
            stop.pointee = true
            guard NSMaxRange(bytes) > sourceStart, attribute(.attachment, at: run.location, effectiveRange: nil) == nil
            else {
                result = NSMaxRange(run)
                return
            }
            guard let spans = attribute(MarkdownAttribute.sourceSpans, at: run.location, effectiveRange: nil)
                as? MarkdownSourceSpans
            else {
                result = run.location
                return
            }
            result = run.location + spans.firstCharacter(producedAtOrAfter: sourceStart, in: run, of: string as NSString)
        }
        return result
    }

    /// Whether `run` has a character with a source opener, and the index after the last one that
    /// opens before `sourceStart`.
    private func attachmentOpeners(in run: NSRange, before sourceStart: Int) -> (found: Bool, end: Int?) {
        var found = false
        var end: Int?
        enumerateAttribute(MarkdownAttribute.sourceOpener, in: run, options: .reverse) { value, part, stop in
            guard let opener = value as? Int else { return }
            found = true
            if opener < sourceStart {
                end = NSMaxRange(part)
                stop.pointee = true
            }
        }
        return (found, end)
    }
}
