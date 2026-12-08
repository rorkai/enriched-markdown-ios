import UIKit

/// Fades in the text that each render adds to the end of a text view's document.
///
/// The text draws once at full opacity. Masks over the text view's content hide each addition,
/// and Core Animation raises their opacity on the render server, so no frame redraws text.
/// Block backgrounds stay out of the masks, so a code block that grows keeps its old background.
@MainActor
final class AppendedTextFade {
    static let duration: CFTimeInterval = 0.3

    /// When a render rewrites text that already showed, a diff finds what is new. A longer
    /// rewrite, such as a late link definition that restyles text far back, shows at once.
    /// A rewrite at both limits takes 0.1 ms to give up on (2026-12-08).
    static let longestRewrite = 2_000
    static let mostRewriteEdits = 64

    /// Stops the fades' clock at this time, so tests can look at a fade partway through.
    var frozenTime: CFTimeInterval? {
        didSet { masks.forEach { $0.setTime(frozenTime) } }
    }

    /// Covers the text from `start` to the next fade's start or the end of the document.
    private struct Fade {
        let id: Int
        var start: Int
        let beginTime: CFTimeInterval
    }

    private weak var textView: UITextView?

    /// Ordered by start, which is also the order they began in.
    private var fades: [Fade] = []
    private var nextID = 0
    private var masks: [Mask] = []

    init(textView: UITextView) {
        self.textView = textView
    }

    /// Starts fading what `next` adds to `previous`, or ends every fade if `next` replaced it.
    /// Call it after the text view shows `next` and before its next layout pass.
    ///
    /// If a render rewrites text that already showed, as when a closing `**` turns literal
    /// asterisks into bold, the visible text stays visible and fades keep their letters.
    func textDidChange(
        from previous: NSAttributedString,
        markdown previousMarkdown: String?,
        to next: NSAttributedString,
        markdown nextMarkdown: String?
    ) {
        removeFinishedFades()
        guard previous.length > 0, Self.markdown(nextMarkdown, continues: previousMarkdown),
              let change = Self.change(
                  from: previous.string as NSString,
                  to: next.string as NSString,
                  moving: fades.map(\.start)
              )
        else {
            stop()
            return
        }
        var end = change.added
        for index in fades.indices.reversed() {
            fades[index].start = change.positions[index]
            if fades[index].start >= end {
                fades.remove(at: index)
            } else {
                end = fades[index].start
            }
        }
        if change.added < next.length {
            startFade(at: change.added)
        }
        guard let textView, !fades.isEmpty else {
            stop()
            return
        }
        textView.setNeedsLayout()
    }

    /// Ends every fade if the new markdown replaced the old one instead of extending it.
    func sameTextDidRender(markdown previousMarkdown: String?, to nextMarkdown: String?) {
        guard !Self.markdown(nextMarkdown, continues: previousMarkdown) else { return }
        stop()
    }

    /// Ends every fade and shows the text at full opacity.
    func stop() {
        fades.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        masks.forEach { $0.detach() }
        masks.removeAll()
        CATransaction.commit()
    }

    /// Moves the masks to where the fading text is laid out now. Text moves when the view
    /// changes width or an image above it loads, so call it on every layout pass.
    func layoutDidChange() {
        guard let textView, !fades.isEmpty else { return }
        let origin = CGPoint(
            x: textView.textContainerInset.left - textView.bounds.minX,
            y: textView.textContainerInset.top - textView.bounds.minY
        )
        let everywhere = CGRect(origin: .zero, size: textView.bounds.size)
        var paths: [Int: CGPath] = [:]
        var later: CGPath = CGMutablePath()
        for fade in fades.reversed() {
            guard let rects = area(from: fade.start, in: textView, within: everywhere.offsetBy(dx: -origin.x, dy: -origin.y))
            else {
                stop()
                return
            }
            let path = CGMutablePath()
            path.addRects(rects.map { $0.offsetBy(dx: origin.x, dy: origin.y) })
            paths[fade.id] = path.subtracting(later)
            later = path.union(later)
        }
        let shown = CGPath(rect: everywhere, transform: nil).subtracting(later)
        let views = textView.subviews.filter { view in
            (view as? MarkdownDecorationView)?.pass != .background && !view.isHidden && view.alpha > 0
                && (view.layer.mask == nil || masks.contains { $0.layer === view.layer.mask })
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        masks.removeAll { mask in
            guard let view = mask.view, views.contains(view) else {
                mask.detach()
                return true
            }
            return false
        }
        for view in views {
            let mask = masks.first { $0.view === view } ?? {
                let mask = Mask(view: view, time: frozenTime)
                masks.append(mask)
                return mask
            }()
            mask.layer.frame = view.convert(textView.bounds, from: textView)
            mask.show(shown, fades: fades, paths: paths)
        }
        CATransaction.commit()
    }

    /// Keeps each mask over the text view after a subview moves without a layout pass, as a
    /// decoration tile does when an enclosing scroll view scrolls far.
    func subviewsDidMove() {
        guard let textView, !masks.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for mask in masks {
            guard let view = mask.view else { continue }
            mask.layer.frame = view.convert(textView.bounds, from: textView)
        }
        CATransaction.commit()
    }

    /// Where the text that `next` adds to `previous` starts, and where `positions` in
    /// `previous` moved to. Nil if `next` rewrote too much of `previous` to diff.
    static func change(
        from previous: NSString,
        to next: NSString,
        moving positions: [Int]
    ) -> (added: Int, positions: [Int])? {
        let common = commonPrefixLength(previous, next)
        guard common < previous.length else {
            return (characterBoundary(atOrAfter: previous.length, in: next), positions)
        }
        let rewritten = previous.length - common
        guard rewritten <= longestRewrite else { return nil }
        let old = Array(previous.substring(from: common).utf16)
        let new = Array(next.substring(with: NSRange(
            location: common,
            length: min(next.length - common, rewritten + mostRewriteEdits)
        )).utf16)
        guard let path = alignment(of: old, in: new), let end = path.last else { return nil }
        let moved = positions.map { position in
            position < common ? position : common + (path.first { $0.old >= position - common }?.new ?? end.new)
        }
        return (characterBoundary(atOrAfter: common + end.new, in: next), moved)
    }

    /// Whether `next` is `previous`, or `previous` with more at the end.
    ///
    /// Comparing characters took 43 ms for a 5 MB document, and bytes take 0.2 ms (2026-12-08).
    static func markdown(_ next: String?, continues previous: String?) -> Bool {
        guard var next, var previous else { return false }
        return next.withUTF8 { nextBytes in
            previous.withUTF8 { previousBytes in
                nextBytes.count >= previousBytes.count && (
                    previousBytes.isEmpty
                        || memcmp(nextBytes.baseAddress, previousBytes.baseAddress, previousBytes.count) == 0
                )
            }
        }
    }

    /// The first character boundary at or after `location`. An addition that extends a character
    /// already shown, such as a skin tone after a thumbs-up, shows with it instead of hiding it.
    private static func characterBoundary(atOrAfter location: Int, in text: NSString) -> Int {
        guard location < text.length else { return text.length }
        let character = text.rangeOfComposedCharacterSequence(at: location)
        return character.location == location ? location : NSMaxRange(character)
    }

    private static func commonPrefixLength(_ first: NSString, _ second: NSString) -> Int {
        let length = min(first.length, second.length)
        let chunk = 1_024
        var firstBuffer = [unichar](repeating: 0, count: chunk)
        var secondBuffer = [unichar](repeating: 0, count: chunk)
        var location = 0
        while location < length {
            let count = min(chunk, length - location)
            first.getCharacters(&firstBuffer, range: NSRange(location: location, length: count))
            second.getCharacters(&secondBuffer, range: NSRange(location: location, length: count))
            if memcmp(firstBuffer, secondBuffer, count * MemoryLayout<unichar>.size) != 0 {
                return location + ((0..<count).first { firstBuffer[$0] != secondBuffer[$0] } ?? count)
            }
            location += count
        }
        return length
    }

    /// The fewest insertions and deletions that turn `old` into the start of `new`, as the
    /// points that the edit path passes from `(0, 0)` to the end of `old`. What `new` has after
    /// the path's end is added text. Nil past ``mostRewriteEdits``.
    private static func alignment(of old: [UInt16], in new: [UInt16]) -> [(old: Int, new: Int)]? {
        let offset = mostRewriteEdits + 1
        var furthest = [Int](repeating: 0, count: 2 * offset + 1)
        var trace: [[Int]] = []
        for edits in 0...mostRewriteEdits {
            trace.append(furthest)
            for diagonal in stride(from: -edits, through: edits, by: 2) {
                var oldIndex = Self.movesDown(diagonal, edits, furthest, offset)
                    ? furthest[offset + diagonal + 1]
                    : furthest[offset + diagonal - 1] + 1
                var newIndex = oldIndex - diagonal
                guard oldIndex <= old.count else {
                    furthest[offset + diagonal] = oldIndex
                    continue
                }
                while oldIndex < old.count, newIndex < new.count, old[oldIndex] == new[newIndex] {
                    oldIndex += 1
                    newIndex += 1
                }
                furthest[offset + diagonal] = oldIndex
                if oldIndex == old.count, newIndex <= new.count {
                    return backtrack(from: (oldIndex, newIndex), trace: trace, offset: offset)
                }
            }
        }
        return nil
    }

    private static func movesDown(_ diagonal: Int, _ edits: Int, _ furthest: [Int], _ offset: Int) -> Bool {
        diagonal == -edits || (diagonal != edits && furthest[offset + diagonal - 1] < furthest[offset + diagonal + 1])
    }

    private static func backtrack(
        from end: (old: Int, new: Int),
        trace: [[Int]],
        offset: Int
    ) -> [(old: Int, new: Int)] {
        var (oldIndex, newIndex) = end
        var points = [end]
        for edits in stride(from: trace.count - 1, through: 0, by: -1) {
            let furthest = trace[edits]
            let diagonal = oldIndex - newIndex
            let previousDiagonal = movesDown(diagonal, edits, furthest, offset) ? diagonal + 1 : diagonal - 1
            let previousOld = furthest[offset + previousDiagonal]
            let previousNew = previousOld - previousDiagonal
            while oldIndex > previousOld, newIndex > previousNew, oldIndex > 0, newIndex > 0 {
                oldIndex -= 1
                newIndex -= 1
                points.append((oldIndex, newIndex))
            }
            if edits > 0 {
                oldIndex = previousOld
                newIndex = previousNew
                points.append((oldIndex, newIndex))
            }
        }
        return points.reversed()
    }

    private func startFade(at location: Int) {
        nextID += 1
        fades.append(Fade(id: nextID, start: location, beginTime: frozenTime ?? CACurrentMediaTime()))
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Self.duration + 0.05) * 1_000_000_000))
            self?.removeFinishedFades()
        }
    }

    private func removeFinishedFades() {
        let now = frozenTime ?? CACurrentMediaTime()
        let finished = fades.prefix { now - $0.beginTime >= Self.duration }.count
        guard finished > 0 else { return }
        fades.removeFirst(finished)
        if fades.isEmpty {
            stop()
        } else {
            layoutDidChange()
        }
    }

    /// Hides one subview's part of the fading text.
    private final class Mask {
        weak var view: UIView?
        let layer = CALayer()
        private let shownLayer = CAShapeLayer()
        private var fadeLayers: [Int: CAShapeLayer] = [:]

        init(view: UIView, time: CFTimeInterval?) {
            self.view = view
            layer.addSublayer(shownLayer)
            setTime(time)
            view.layer.mask = layer
        }

        func setTime(_ time: CFTimeInterval?) {
            layer.speed = time == nil ? 1 : 0
            layer.timeOffset = time ?? 0
        }

        func show(_ shown: CGPath, fades: [Fade], paths: [Int: CGPath]) {
            shownLayer.path = shown
            for (id, fadeLayer) in fadeLayers where !fades.contains(where: { $0.id == id }) {
                fadeLayer.removeFromSuperlayer()
                fadeLayers[id] = nil
            }
            for fade in fades {
                let fadeLayer = fadeLayers[fade.id] ?? makeFadeLayer(id: fade.id, beginTime: fade.beginTime)
                fadeLayer.path = paths[fade.id]
            }
        }

        func detach() {
            if view?.layer.mask === layer {
                view?.layer.mask = nil
            }
        }

        private func makeFadeLayer(id: Int, beginTime: CFTimeInterval) -> CAShapeLayer {
            let fadeLayer = CAShapeLayer()
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0
            animation.toValue = 1
            animation.beginTime = beginTime
            animation.duration = AppendedTextFade.duration
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 1 / 3, 2 / 3, 2 / 3, 1)
            animation.fillMode = .backwards
            fadeLayer.add(animation, forKey: "opacity")
            layer.addSublayer(fadeLayer)
            fadeLayers[id] = fadeLayer
            return fadeLayer
        }
    }

    /// The text from `location` on, in text container coordinates: the rest of its line, and
    /// everything from the first line that starts at or after it. Nil if glyphs there reach out
    /// of their line box, because old and new glyphs then overlap and no mask can hide only one.
    ///
    /// On a line that also holds older text only the new glyphs and the space after them are
    /// covered. Below that line everything is, so new list markers and attachments fade too.
    private func area(from location: Int, in textView: UITextView, within canvas: CGRect) -> [CGRect]? {
        guard let layoutManager = textView.textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              let start = contentManager.location(contentManager.documentRange.location, offsetBy: location),
              let fragment = Self.laidOutFragment(at: start, in: layoutManager)
        else { return [] }
        let paragraphStart = contentManager.offset(
            from: contentManager.documentRange.location,
            to: fragment.rangeInElement.location
        )
        let frame = fragment.layoutFragmentFrame
        let lines = fragment.textLineFragments
        var neighbors: [NSTextLineFragment] = []
        var top: CGFloat?
        var rects: [CGRect] = []
        for (index, line) in lines.enumerated() {
            let lineStart = paragraphStart + line.characterRange.location
            if lineStart >= location {
                neighbors += lines[max(index - 1, 0)...index]
                top = index == 0 ? frame.minY : frame.minY + line.typographicBounds.minY
                break
            }
            if location < lineStart + line.characterRange.length {
                neighbors += lines[max(index - 1, 0)...index]
                rects += Self.rest(
                    of: line,
                    in: line.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY),
                    from: (start, location - paragraphStart),
                    to: lineStart + line.characterRange.length - location,
                    layoutManager: layoutManager,
                    canvas: canvas
                )
            }
        }
        if top == nil {
            layoutManager.enumerateTextLayoutFragments(from: fragment.rangeInElement.endLocation) { following in
                neighbors += [lines.last, following.textLineFragments.first].compactMap { $0 }
                top = following.layoutFragmentFrame.minY
                return false
            }
        }
        guard neighbors.allSatisfy(Self.inkFits) else { return nil }
        if let top {
            rects.append(CGRect(x: canvas.minX, y: top, width: canvas.width, height: canvas.maxY - top))
        }
        return rects.map { $0.intersection(canvas) }.filter { !$0.isEmpty }
    }

    /// The new glyphs on `line`, which starts with older text, widened to the canvas edge where
    /// they reach the end of the line, so that an underline past the last glyph is covered too.
    ///
    /// If the carets along the line all move one way, the new glyphs lie past the caret where
    /// they start. A line that mixes directions needs text segments, which took 10 ms for the
    /// last characters of 5,000 paragraphs (2026-12-08).
    private static func rest(
        of line: NSTextLineFragment,
        in bounds: CGRect,
        from start: (location: NSTextLocation, index: Int),
        to length: Int,
        layoutManager: NSTextLayoutManager,
        canvas: CGRect
    ) -> [CGRect] {
        let range = line.characterRange
        let carets = (range.location..<NSMaxRange(range)).map { bounds.minX + line.locationForCharacter(at: $0).x }
        let steps = zip(carets, carets.dropFirst()).map { $1 - $0 }
        let caret = carets[start.index - range.location]
        if steps.allSatisfy({ $0 >= -0.5 }) {
            return [CGRect(x: caret, y: bounds.minY, width: canvas.maxX - caret, height: bounds.height)]
        }
        if steps.allSatisfy({ $0 <= 0.5 }) {
            return [CGRect(x: canvas.minX, y: bounds.minY, width: caret - canvas.minX, height: bounds.height)]
        }
        guard let contentManager = layoutManager.textContentManager,
              let end = contentManager.location(start.location, offsetBy: length),
              let segments = NSTextRange(location: start.location, end: end)
        else { return [] }
        var rects: [CGRect] = []
        layoutManager.enumerateTextSegments(in: segments, type: .standard, options: .rangeNotRequired) { _, segment, _, _ in
            let minX = segment.minX <= bounds.minX + 0.5 ? canvas.minX : segment.minX
            let maxX = segment.maxX >= bounds.maxX - 0.5 ? canvas.maxX : segment.maxX
            rects.append(CGRect(x: minX, y: segment.minY, width: maxX - minX, height: segment.height))
            return true
        }
        return rects
    }

    /// Whether every glyph of `line` stays inside its line box. A fixed line height below the
    /// font's own, as the default theme's 26 pt gives from 23 pt text up, pushes glyphs into the
    /// lines around them.
    private static func inkFits(_ line: NSTextLineFragment) -> Bool {
        let baseline = line.glyphOrigin.y
        let below = line.typographicBounds.height - baseline
        var fits = true
        line.attributedString.enumerateAttributes(in: line.characterRange) { attributes, _, stop in
            guard let font = attributes[.font] as? UIFont else { return }
            let raise = (attributes[.baselineOffset] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            if font.ascender + raise > baseline + 0.5 || -font.descender - raise > below + 0.5 {
                fits = false
                stop.pointee = true
            }
        }
        return fits
    }

    /// Lays out only the fragment at `location`. Enumerating with `.ensuresLayout` lays out
    /// everything before it too, which took 12 ms at 5,000 paragraphs (2026-12-08).
    private static func laidOutFragment(
        at location: NSTextLocation,
        in layoutManager: NSTextLayoutManager
    ) -> NSTextLayoutFragment? {
        var found: NSTextLayoutFragment?
        layoutManager.enumerateTextLayoutFragments(from: location) { fragment in
            found = fragment
            return false
        }
        guard let fragment = found, fragment.state != .layoutAvailable else { return found }
        layoutManager.ensureLayout(for: fragment.rangeInElement)
        return layoutManager.textLayoutFragment(for: fragment.rangeInElement.location) ?? fragment
    }
}
