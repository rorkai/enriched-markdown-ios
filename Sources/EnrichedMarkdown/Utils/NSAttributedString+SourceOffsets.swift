import UIKit

extension NSAttributedString {
    /// The index after the last character that markdown bytes before `sourceStart` produced,
    /// read from the source ranges the renderer tags runs with. Characters without a source range,
    /// such as paragraph breaks, count as later ones. An attachment belongs to the byte where its
    /// source starts.
    ///
    /// - Parameter source: The UTF-8 bytes of the markdown that this text was rendered from.
    func end(ofTextBefore sourceStart: Int, in source: UnsafeBufferPointer<UInt8>) -> Int {
        var result = 0
        let whole = NSRange(location: 0, length: length)
        enumerateAttribute(MarkdownAttribute.sourceRange, in: whole, options: .reverse) { value, run, stop in
            guard let bytes = (value as? NSValue)?.rangeValue, bytes.location < sourceStart else { return }
            stop.pointee = true
            guard NSMaxRange(bytes) > sourceStart, attribute(.attachment, at: run.location, effectiveRange: nil) == nil
            else {
                result = NSMaxRange(run)
                return
            }
            result = firstCharacter(in: run, from: bytes, producedAtOrAfter: sourceStart, in: source)
        }
        return result
    }

    /// The first character of `run` that bytes at or after `sourceStart` produced. If the run's
    /// text does not match its source, the whole run counts as later text.
    private func firstCharacter(
        in run: NSRange,
        from bytes: NSRange,
        producedAtOrAfter sourceStart: Int,
        in source: UnsafeBufferPointer<UInt8>
    ) -> Int {
        guard NSMaxRange(bytes) <= source.count else { return run.location }
        let content = (string as NSString).substring(with: run)
        guard let offsets = SourceOffsetAnnotator.sourceOffsets(
            of: content,
            in: Array(source[bytes.location..<NSMaxRange(bytes)])
        ) else { return run.location }
        var utf8 = 0
        var utf16 = 0
        for scalar in content.unicodeScalars {
            if bytes.location + offsets[utf8] >= sourceStart {
                return run.location + utf16
            }
            utf8 += UTF8.width(scalar)
            utf16 += UTF16.width(scalar)
        }
        return NSMaxRange(run)
    }
}
