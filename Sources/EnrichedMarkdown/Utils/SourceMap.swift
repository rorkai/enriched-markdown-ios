import UIKit

/// Where the markdown produced a run, as the fade of appended text reads it.
struct MarkdownSourcePosition: Equatable {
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

    /// The position of `node`, or `nil` if the parse recorded no source spans for it, as a render
    /// without the fade does.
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

/// Where in the markdown each run of a render's text came from, in text order.
///
/// A renderer records a run for each node it appends. Copy as Markdown reads the UTF-8 range of the
/// node's text in the markdown, and the fade of appended text reads its position. Neither is an
/// attribute of the text, so runs with the same style share one attribute dictionary.
package struct SourceMap: Equatable {
    struct Run: Equatable {
        /// The characters that the node produced.
        var range: NSRange
        /// The UTF-8 range of the node's text in the markdown, if `SourceOffsetAnnotator` found it.
        let sourceRange: NSRange?
        /// Where the parse says the node came from, if it recorded source spans.
        let position: MarkdownSourcePosition?
    }

    /// Where the parser found a task list item in the markdown.
    struct TaskItem: Equatable {
        /// The UTF-8 offset of the check character between the brackets of the item's checkbox.
        let markOffset: Int
        /// The UTF-8 offset after the last markdown text in the item, nested lists included.
        let contentEnd: Int

        init?(_ node: MarkdownASTNode) {
            guard let markOffset = node.attribute("taskMarkOffset").flatMap(Int.init),
                  let contentEnd = node.attribute("taskContentEnd").flatMap(Int.init)
            else { return nil }
            self.markOffset = markOffset
            self.contentEnd = contentEnd
        }
    }

    /// Ordered by location. No two overlap.
    private(set) var runs: [Run] = []

    /// The task list items in document order. The text of the item at index `i` carries
    /// `taskListIndex` `i`. An item is `nil` if its node has no parser offsets.
    private(set) var taskItems: [TaskItem?] = []

    package init() {}

    /// Records the task list item that `node` renders, and returns its index.
    mutating func recordTaskItem(_ node: MarkdownASTNode) -> Int {
        taskItems.append(TaskItem(node))
        return taskItems.count - 1
    }

    /// Records that `node` produced the characters in `range`. The range must follow every run
    /// recorded so far.
    mutating func record(_ node: MarkdownASTNode, in range: NSRange) {
        let sourceRange = SourceOffsetAnnotator.sourceRange(of: node).map {
            NSRange(location: $0.start, length: $0.end - $0.start)
        }
        let position = MarkdownSourcePosition.of(node)
        guard range.length > 0, sourceRange != nil || position != nil else { return }
        runs.append(Run(range: range, sourceRange: sourceRange, position: position))
    }

    /// Shifts the runs that start at or after `location` by `count` characters. Call it after
    /// inserting `count` characters at `location`. The location must not be inside a run.
    mutating func insertCharacters(_ count: Int, at location: Int) {
        var index = runs.endIndex
        while index > runs.startIndex, runs[index - 1].range.location >= location {
            index -= 1
            runs[index].range.location += count
        }
        assert(index == runs.startIndex || NSMaxRange(runs[index - 1].range) <= location)
    }

    /// Cuts the runs at `location` and drops the runs after it. Call it after deleting the text
    /// from `location` to its end.
    mutating func removeCharacters(from location: Int) {
        while let last = runs.last, NSMaxRange(last.range) > location {
            guard last.range.location < location else {
                runs.removeLast()
                continue
            }
            runs[runs.count - 1].range.length = location - last.range.location
            return
        }
    }

    /// Calls `body` for each attribute run of `text` in `range`, split where a recorded run starts
    /// or ends. Two adjacent nodes with the same style therefore come out as separate parts.
    /// `source` is the recorded run that covers the part, or `nil` if no node recorded it. Set
    /// `stop` to `true` to end the enumeration.
    ///
    /// - Parameter textStart: Where `text` starts in the render this map belongs to. Pass it when
    ///   `text` is a substring of the render. Parts and `source` ranges are relative to `text`.
    func enumerateRuns(
        of text: NSAttributedString,
        in range: NSRange,
        textStart: Int = 0,
        using body: (_ attributes: [NSAttributedString.Key: Any], _ part: NSRange, _ source: Run?, _ stop: inout Bool) -> Void
    ) {
        var index = firstRun(endingAfter: range.location + textStart)
        text.enumerateAttributes(in: range, options: []) { attributes, attributeRun, stopAttributes in
            var location = attributeRun.location
            let end = NSMaxRange(attributeRun)
            while location < end {
                while index < runs.count, NSMaxRange(runs[index].range) - textStart <= location {
                    index += 1
                }
                var source = index < runs.count ? runs[index] : nil
                source?.range.location -= textStart
                let covers = source.map { $0.range.location <= location } ?? false
                let partEnd = min(end, covers ? NSMaxRange(source!.range) : source?.range.location ?? end)
                var stop = false
                body(attributes, NSRange(location: location, length: partEnd - location), covers ? source : nil, &stop)
                if stop {
                    stopAttributes.pointee = true
                    return
                }
                location = partEnd
            }
        }
    }

    /// The index of the first character in `range` that has a source position, if any does.
    func firstCharacterWithSourcePosition(in range: NSRange) -> Int? {
        guard range.length > 0 else { return nil }
        for run in runs[firstRun(endingAfter: range.location)...] {
            guard run.range.location < NSMaxRange(range) else { return nil }
            if run.position != nil {
                return max(run.range.location, range.location)
            }
        }
        return nil
    }

    /// The index after the last character of `text` that markdown bytes before `sourceStart`
    /// produced. Characters without a source position, such as list markers and paragraph breaks,
    /// count as later ones. An attachment belongs to the byte where it opens.
    func end(ofTextBefore sourceStart: Int, in text: NSString) -> Int {
        for run in runs.reversed() {
            guard let position = run.position, position.start < sourceStart else { continue }
            return run.range.location + position.firstCharacter(producedAtOrAfter: sourceStart, in: run.range, of: text)
        }
        return 0
    }

    /// The index of the first run that ends after `location`, or the run count if none does.
    private func firstRun(endingAfter location: Int) -> Int {
        var low = 0
        var high = runs.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(runs[middle].range) <= location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
