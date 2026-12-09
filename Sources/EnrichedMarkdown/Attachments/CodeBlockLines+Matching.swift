import Foundation

extension CodeBlockLines {
    /// A line of the previous block that a new line takes. If the new line also has the same
    /// line break, it takes the old line's metrics as they are. Otherwise only the characters
    /// before the break match, so the new line keeps the old measure and glyphs, and measures
    /// its height again.
    struct Match {
        let line: Int
        let includesBreak: Bool
    }

    /// For each line of the new code, the line of `previous` that it can take, if any. The result
    /// is empty when no line can.
    ///
    /// A line of a left-to-right paragraph is set on its own, so it can take a line with the same
    /// characters and attributes. Every line of a paragraph with right-to-left text depends on
    /// the whole paragraph, so such a paragraph takes the lines of a paragraph with the same
    /// characters and attributes. An empty line is never taken, because measuring it costs less
    /// than matching it.
    ///
    /// Both texts are the same up to their first difference and after their last one. A line
    /// can match only inside those two parts, at the same distance from the start or from the
    /// end. Attributes are compared through Core Foundation, because bridging each run's
    /// attributes to Swift takes longer than shaping the run.
    static func matches(
        in previous: CodeBlockLines,
        for paragraphs: [Paragraph],
        _ breaks: [LineBreak],
        of code: NSAttributedString,
        units: [unichar]
    ) -> [Match?] {
        let previousString = previous.code.string as NSString
        let (prefix, suffix) = commonEnds(of: units, and: previousString)
        guard prefix > 0 || suffix > 0 else { return [] }
        let shift = previousString.length - units.count
        let offsets = shift == 0 ? [0] : [0, shift]
        var runs = AttributeRuns(code)
        var previousRuns = AttributeRuns(previous.code)

        /// Whether `range` has the same characters in `previous`, `offset` units later.
        func isUnchanged(_ range: NSRange, offset: Int) -> Bool {
            (offset == 0 && NSMaxRange(range) <= prefix) || (offset == shift && range.location >= units.count - suffix)
        }
        func hasSameAttributes(_ range: NSRange, offset: Int) -> Bool {
            var location = range.location
            while location < NSMaxRange(range) {
                let (attributes, end) = runs.attributes(at: location)
                let (previousAttributes, previousEnd) = previousRuns.attributes(at: location + offset)
                guard attributes === previousAttributes || CFEqual(attributes, previousAttributes) else { return false }
                location = min(end, previousEnd - offset)
            }
            return true
        }
        /// Whether the line break from the end of `content` to `end` is the break that ends line
        /// `previousLine` of `previous`.
        func hasSameBreak(after content: NSRange, to end: Int, offset: Int, previousLine: Int) -> Bool {
            let lineBreak = NSRange(location: NSMaxRange(content), length: end - NSMaxRange(content))
            return isUnchanged(NSRange(location: content.location, length: end - content.location), offset: offset)
                && previous.end(ofLine: previousLine) == end + offset
                && hasSameAttributes(lineBreak, offset: offset)
        }
        func match(_ line: LineBreak) -> Match? {
            let content = NSRange(location: line.location, length: line.length)
            for offset in offsets where isUnchanged(content, offset: offset) {
                guard let source = previous.line(startingAt: line.location + offset),
                      previous.metrics[source].length == line.length,
                      previous.paragraph(containing: source).isLeftToRight,
                      hasSameAttributes(content, offset: offset)
                else { continue }
                return Match(line: source, includesBreak: hasSameBreak(after: content, to: line.end, offset: offset, previousLine: source))
            }
            return nil
        }
        func match(_ paragraph: Paragraph) -> (lines: Range<Int>, includesBreak: Bool)? {
            let content = NSRange(location: paragraph.range.location, length: paragraph.contentLength)
            for offset in offsets where isUnchanged(content, offset: offset) {
                guard let source = previous.paragraph(startingAt: content.location + offset) else { continue }
                let other = previous.paragraphs[source]
                guard other.contentLength == paragraph.contentLength,
                      other.lines.count == paragraph.lines.count,
                      !other.isLeftToRight,
                      hasSameAttributes(content, offset: offset)
                else { continue }
                let end = NSMaxRange(paragraph.range)
                return (other.lines, hasSameBreak(after: content, to: end, offset: offset, previousLine: other.lines.upperBound - 1))
            }
            return nil
        }

        var matches = [Match?](repeating: nil, count: breaks.count)
        var hasMatch = false
        for paragraph in paragraphs where paragraph.contentLength > 0 {
            if paragraph.isLeftToRight {
                for index in paragraph.lines where breaks[index].length > 0 {
                    matches[index] = match(breaks[index])
                    hasMatch = hasMatch || matches[index] != nil
                }
            } else if let (lines, includesBreak) = match(paragraph) {
                let lastLine = paragraph.lines.upperBound - 1
                for (index, otherIndex) in zip(paragraph.lines, lines) {
                    matches[index] = Match(line: otherIndex, includesBreak: index < lastLine || includesBreak)
                }
                hasMatch = true
            }
        }
        return hasMatch ? matches : []
    }

    /// How many UTF-16 units `units` and `other` share at their start, and how many at their end.
    /// The two can overlap, and each holds on its own. The units of `other` are read in small
    /// pieces, so a text that differs early costs little to compare.
    private static func commonEnds(of units: [unichar], and other: NSString) -> (prefix: Int, suffix: Int) {
        let length = min(units.count, other.length)
        let pieceLength = 1024
        return units.withUnsafeBufferPointer { units in
            withUnsafeTemporaryAllocation(of: unichar.self, capacity: pieceLength) { piece in
                let piece = piece.baseAddress!
                var prefix = 0
                while prefix < length {
                    let count = min(pieceLength, length - prefix)
                    other.getCharacters(piece, range: NSRange(location: prefix, length: count))
                    var same = 0
                    while same < count, units[prefix + same] == piece[same] {
                        same += 1
                    }
                    prefix += same
                    if same < count {
                        break
                    }
                }
                if prefix == units.count, prefix == other.length {
                    return (prefix, prefix)
                }
                var suffix = 0
                while suffix < length {
                    let count = min(pieceLength, length - suffix)
                    other.getCharacters(piece, range: NSRange(location: other.length - suffix - count, length: count))
                    let end = units.count - suffix
                    var same = 0
                    while same < count, units[end - 1 - same] == piece[count - 1 - same] {
                        same += 1
                    }
                    suffix += same
                    if same < count {
                        break
                    }
                }
                return (prefix, suffix)
            }
        }
    }

    /// The line that starts at `location`, if any.
    private func line(startingAt location: Int) -> Int? {
        var low = 0
        var high = metrics.count
        while low < high {
            let middle = (low + high) / 2
            if metrics[middle].location < location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < metrics.count && metrics[low].location == location ? low : nil
    }

    /// Where a line ends, after the break that ends it. The next line starts there.
    private func end(ofLine index: Int) -> Int {
        index + 1 < metrics.count ? metrics[index + 1].location : code.length
    }

    private func paragraph(containing line: Int) -> Paragraph {
        var low = 0
        var high = paragraphs.count - 1
        while low < high {
            let middle = (low + high) / 2
            if paragraphs[middle].lines.upperBound <= line {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return paragraphs[low]
    }

    /// The paragraph that starts at `location`, if any.
    private func paragraph(startingAt location: Int) -> Int? {
        var low = 0
        var high = paragraphs.count
        while low < high {
            let middle = (low + high) / 2
            if paragraphs[middle].range.location < location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < paragraphs.count && paragraphs[low].range.location == location ? low : nil
    }

    /// Reads the attribute runs of a text in increasing order, one run at a time.
    private struct AttributeRuns {
        private let text: CFAttributedString
        private var run = CFRange(location: 0, length: 0)
        private var attributes: CFDictionary?

        init(_ text: NSAttributedString) {
            self.text = text as CFAttributedString
        }

        /// The attributes at `location`, and the end of their run.
        mutating func attributes(at location: Int) -> (CFDictionary, Int) {
            if let attributes, location >= run.location, location < run.location + run.length {
                return (attributes, run.location + run.length)
            }
            let found = CFAttributedStringGetAttributes(text, location, &run)!
            attributes = found
            return (found, run.location + run.length)
        }
    }
}
