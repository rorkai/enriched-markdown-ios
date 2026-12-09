import UIKit

/// Where the markdown produced a run, as the fade of appended text reads it. Two instances with the
/// same position are equal, so two renders of the same markdown are equal too.
final class MarkdownSourcePosition: NSObject {
    enum Kind: Equatable {
        /// The source spans of the text node that produced the run. The run starts with that
        /// node's content.
        case text([MarkdownSourceSpan])
        /// The offset where the image, table, thematic break or code block of an attachment opens.
        /// Math opens where its first text was copied from, because the parser reports no opener
        /// for it.
        case opener(Int)
    }

    let kind: Kind

    /// The offset of the first source byte that produced the run.
    let start: Int

    /// The position of `node`, or `nil` if the parse recorded no source spans for it. A render
    /// without the fade records none, so it creates no position objects.
    static func of(_ node: MarkdownASTNode) -> MarkdownSourcePosition? {
        if node.type == .text {
            guard let first = node.sourceSpans.first else { return nil }
            return MarkdownSourcePosition(kind: .text(node.sourceSpans), start: first.sourceStart)
        }
        guard let opener = (node.sourceSpans.first ?? node.children.first?.sourceSpans.first)?.sourceStart
        else { return nil }
        return MarkdownSourcePosition(kind: .opener(opener), start: opener)
    }

    private init(kind: Kind, start: Int) {
        self.kind = kind
        self.start = start
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MarkdownSourcePosition else { return false }
        return other === self || other.kind == kind
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(start)
        if case let .text(spans) = kind {
            hasher.combine(spans.count)
        }
        return hasher.finalize()
    }

    /// The offset in `run` of its first character that a source byte at or after `sourceStart`
    /// produced, or the run's length if there is none. Text the parser made up belongs to the
    /// span before it, and an attachment belongs to the byte where it opens.
    func firstCharacter(producedAtOrAfter sourceStart: Int, in run: NSRange, of text: NSString) -> Int {
        guard case let .text(spans) = kind else { return sourceStart > start ? run.length : 0 }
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
    /// The index of the first character in `range` that has a source position, if any does.
    func firstCharacterWithSourcePosition(in range: NSRange) -> Int? {
        var result: Int?
        enumerateAttribute(MarkdownAttribute.sourcePosition, in: range) { value, run, stop in
            guard value != nil else { return }
            result = run.location
            stop.pointee = true
        }
        return result
    }

    /// The index after the last character that markdown bytes before `sourceStart` produced, read
    /// from the source positions the renderer tags runs with. Characters without a source
    /// position, such as list markers and paragraph breaks, count as later ones. An attachment
    /// belongs to the byte where it opens.
    func end(ofTextBefore sourceStart: Int) -> Int {
        var result = 0
        let whole = NSRange(location: 0, length: length)
        let options: NSAttributedString.EnumerationOptions = [.reverse, .longestEffectiveRangeNotRequired]
        enumerateAttribute(MarkdownAttribute.sourcePosition, in: whole, options: options) { value, part, stop in
            guard let position = value as? MarkdownSourcePosition, position.start < sourceStart else { return }
            stop.pointee = true
            var run = part
            _ = attribute(MarkdownAttribute.sourcePosition, at: part.location, longestEffectiveRange: &run, in: whole)
            result = run.location + position.firstCharacter(producedAtOrAfter: sourceStart, in: run, of: string as NSString)
        }
        return result
    }
}
