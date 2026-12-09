import CoreText
import UIKit

final class CodeBlockAttachmentViewProvider: NSTextAttachmentViewProvider {
    override init(
        textAttachment: NSTextAttachment,
        parentView: UIView?,
        textLayoutManager: NSTextLayoutManager?,
        location: NSTextLocation
    ) {
        super.init(
            textAttachment: textAttachment,
            parentView: parentView,
            textLayoutManager: textLayoutManager,
            location: location
        )
        tracksTextAttachmentViewBounds = true
    }

    override func loadView() {
        guard let attachment = textAttachment as? CodeBlockAttachment else {
            view = UIView()
            return
        }
        let hosted = attachment.hostedView ?? CodeBlockAttachmentView(attachment: attachment)
        attachment.hostedView = hosted
        view = hosted
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any],
        location: NSTextLocation,
        textContainer: NSTextContainer?,
        proposedLineFragment: CGRect,
        position: CGPoint
    ) -> CGRect {
        guard let attachment = textAttachment as? CodeBlockAttachment else { return .zero }
        return CGRect(x: 0, y: 0, width: proposedLineFragment.width, height: attachment.layout.totalHeight)
    }
}

final class CodeBlockAttachmentView: UIView, UIScrollViewDelegate, UIContextMenuInteractionDelegate {
    private weak var attachment: CodeBlockAttachment?
    private let style: CodeBlockAttachmentStyle
    private let layout: CodeBlockAttachmentLayout
    private let code: String
    private let language: String?
    private let markdown: String
    private let languageLabel = UILabel()
    private let copyButton = CodeBlockCopyButton(type: .system)
    private let divider = UIView()
    private let scrollView = HorizontalBlockScrollView()
    private let codeView: CodeBlockContentView
    private var didRestoreOffset = false
    private var codeOrigin = CGPoint.zero
    private var tile = CGRect.zero
    private weak var enclosingScrollView: UIScrollView?
    private var scrollObservation: NSKeyValueObservation?

    static let tileMargin: CGFloat = 400

    init(attachment: CodeBlockAttachment) {
        self.attachment = attachment
        style = attachment.style
        layout = attachment.layout
        code = attachment.code
        language = attachment.language
        markdown = attachment.markdownText()
        self.codeView = CodeBlockContentView(attributedCode: attachment.attributedCode)
        super.init(frame: .zero)

        backgroundColor = style.backgroundColor
        layer.cornerRadius = style.cornerRadius
        layer.borderWidth = style.borderWidth
        layer.masksToBounds = true

        languageLabel.font = style.headerFont
        languageLabel.textColor = style.headerTextColor
        languageLabel.text = attachment.displayLanguage
        addSubview(languageLabel)

        let symbolConfiguration = UIImage.SymbolConfiguration(
            pointSize: style.font.pointSize * CodeBlockAttachmentStyle.headerIconScale,
            weight: .regular
        )
        copyButton.setImage(UIImage(systemName: "doc.on.doc", withConfiguration: symbolConfiguration), for: .normal)
        copyButton.tintColor = style.headerTextColor
        copyButton.addTarget(self, action: #selector(copyCode), for: .touchUpInside)

        divider.backgroundColor = style.dividerColor
        addSubview(divider)

        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = true
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.delegate = self
        scrollView.addSubview(codeView)
        addSubview(scrollView)
        addSubview(copyButton)

        addInteraction(UIContextMenuInteraction(delegate: self))
        // VoiceOver reads the block through the text view's own element.
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let border = ceil(style.borderWidth)
        let inset = layout.contentInset
        let headerHeight = layout.headerHeight

        layer.borderColor = style.borderColor.resolvedColor(with: traitCollection).cgColor
        scrollView.indicatorStyle = Self.isDark(style.backgroundColor.resolvedColor(with: traitCollection)) ? .white : .default

        languageLabel.sizeToFit()
        languageLabel.frame.origin = CGPoint(x: inset, y: layout.headerCenterY - languageLabel.bounds.height / 2)

        var iconWidth = copyButton.intrinsicContentSize.width
        if iconWidth <= 0 || iconWidth > headerHeight {
            iconWidth = headerHeight
        }
        let iconSlack = (headerHeight - iconWidth) / 2
        copyButton.frame = CGRect(
            x: max(bounds.width - inset - headerHeight + iconSlack, 0),
            y: max(layout.headerCenterY - headerHeight / 2, 0),
            width: headerHeight,
            height: headerHeight
        )

        divider.frame = CGRect(x: border, y: layout.dividerY, width: max(bounds.width - border * 2, 0), height: 1)

        let pane = CGRect(
            x: border,
            y: headerHeight,
            width: max(bounds.width - border * 2, 0),
            height: max(bounds.height - headerHeight - border, 0)
        )
        scrollView.frame = pane
        let horizontalPadding = max(inset - border, 0)
        let contentWidth = max(layout.codeSize.width + horizontalPadding * 2, pane.width)
        codeOrigin = CGPoint(x: horizontalPadding, y: inset)
        scrollView.contentSize = CGSize(width: contentWidth, height: pane.height)
        scrollView.isScrollEnabled = contentWidth > pane.width
        updateTile()

        if !didRestoreOffset, bounds.width > 0 {
            didRestoreOffset = true
            if scrollView.isScrollEnabled {
                let maxOffset = contentWidth - pane.width
                let preserved = attachment?.preservedContentOffset.x ?? 0
                scrollView.contentOffset = CGPoint(x: min(max(preserved, 0), maxOffset), y: 0)
            }
        }
    }

    /// The border is a CGColor, which does not follow appearance changes on its own.
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsLayout()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateTile()
        guard didRestoreOffset else { return }
        attachment?.preservedContentOffset = scrollView.contentOffset
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let found = enclosingMarkdownTextView()?.enclosingScrollView
        guard found !== enclosingScrollView else { return }
        enclosingScrollView = found
        scrollObservation = found?.observe(\.contentOffset, options: []) { [weak self] _, _ in
            self?.updateTile()
        }
    }

    /// The code view covers only what the tile's lines paint. Glyphs that
    /// overhang their line still draw inside the block, and a narrow block
    /// keeps a small buffer.
    private func updateTile() {
        let content = CGRect(origin: .zero, size: scrollView.contentSize)
        guard !content.isEmpty else { return }
        var visible = scrollView.bounds
        if let window {
            visible = visible.intersection(scrollView.convert(window.bounds, from: window))
        }
        visible = visible.intersection(content)
        guard !visible.isEmpty else { return }

        let margin = Self.tileMargin
        if tile.contains(visible), tile.height <= visible.height + margin * 2, tile.width <= visible.width + margin * 2 {
            return
        }
        tile = visible.insetBy(dx: -margin, dy: -margin).intersection(content)
        let painted = codeView.textLayout.paintedArea(from: tile.minY - codeOrigin.y, to: tile.maxY - codeOrigin.y)
        let frame = painted.bounds.offsetBy(dx: codeOrigin.x, dy: codeOrigin.y).integral.intersection(tile)
        codeView.fragments = painted.fragments
        codeView.frame = frame.isNull ? CGRect(origin: tile.origin, size: .zero) : frame
        codeView.bounds.origin = CGPoint(x: codeView.frame.minX - codeOrigin.x, y: codeView.frame.minY - codeOrigin.y)
        codeView.setNeedsDisplay()
    }

    private static func isDark(_ color: UIColor) -> Bool {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var white: CGFloat = 0
        if color.getRed(&red, green: &green, blue: &blue, alpha: nil) {
            return 0.299 * red + 0.587 * green + 0.114 * blue < 0.5
        }
        return color.getWhite(&white, alpha: nil) && white < 0.5
    }

    // MARK: - Copy

    @objc private func copyCode() {
        if let host = enclosingMarkdownTextView() {
            host.copyCode(code, language: language)
        } else {
            UIPasteboard.general.string = code
        }
    }

    private func copyMarkdown() {
        (enclosingMarkdownTextView()?.pasteboard ?? UIPasteboard.general).string = markdown
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let copy = UIAction(
                title: "Copy",
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                self?.copyCode()
            }
            let copyMarkdown = UIAction(
                title: "Copy as Markdown",
                image: UIImage(systemName: "doc.text")
            ) { _ in
                self?.copyMarkdown()
            }
            return UIMenu(children: [copy, copyMarkdown])
        }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        liftPreview()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        liftPreview()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        alpha = 0
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        guard let animator else {
            alpha = 1
            return
        }
        animator.addAnimations { [weak self] in self?.alpha = 1 }
    }

    /// UIKit's own lift comes up blank while the text canvas re-lays out, so a leaf draws the visible part.
    private func liftPreview() -> UITargetedPreview? {
        guard let window else { return nil }
        let visible = convert(window.bounds, from: window).intersection(bounds)
        guard !visible.isEmpty else { return nil }

        let leaf = CodeBlockLiftView(panel: self, frame: visible)
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        if visible == bounds {
            parameters.visiblePath = UIBezierPath(roundedRect: leaf.bounds, cornerRadius: style.cornerRadius)
        }
        let target = UIPreviewTarget(container: self, center: CGPoint(x: visible.midX, y: visible.midY))
        return UITargetedPreview(view: leaf, parameters: parameters, target: target)
    }
}

final class CodeBlockCopyButton: UIButton {
    static let minimumTapTarget: CGFloat = 44

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let horizontalInset = min((bounds.width - Self.minimumTapTarget) / 2, 0)
        let verticalInset = min((bounds.height - Self.minimumTapTarget) / 2, 0)
        return bounds.insetBy(dx: horizontalInset, dy: verticalInset).contains(point)
    }
}

final class CodeBlockLiftView: UIView {
    private weak var panel: UIView?

    init(panel: UIView, frame: CGRect) {
        self.panel = panel
        super.init(frame: frame)
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let panel, let context = UIGraphicsGetCurrentContext() else { return }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        let alpha = panel.alpha
        panel.alpha = 1
        panel.layer.render(in: context)
        panel.alpha = alpha
    }
}

/// A code block's code laid out by TextKit 2 with wrapping disabled.
final class CodeBlockTextLayout {
    let layoutManager = NSTextLayoutManager()
    private let contentStorage = NSTextContentStorage()
    /// The measured lines of each paragraph, by the paragraph's offset in the
    /// code. The code and the container never change, so each paragraph is
    /// measured once.
    private var measuredParagraphs: [Int: [MeasuredLine]] = [:]

    /// What a line paints, in the coordinates of its layout fragment.
    private struct MeasuredLine {
        /// Where the line ends, not counting trailing whitespace that paints nothing.
        let maxX: CGFloat
        /// The bounds of what the glyphs paint, or `.null` if they paint nothing.
        let ink: CGRect
    }

    init(attributedCode: NSAttributedString) {
        let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byClipping
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        contentStorage.attributedString = Self.endingLongParagraphs(of: attributedCode)
    }

    /// The characters that end a line inside a paragraph. On iOS 26.1, 26.5
    /// and 27.2, TextKit 2 broke lines at these and drew them as it draws
    /// newlines, but not at a vertical tab or an information separator
    /// (checked 2026-12-08).
    private static let lineBreaks = CharacterSet(charactersIn: "\u{2028}\u{0085}\u{000C}")

    /// Letters and digits of right-to-left scripts, with the mark and the
    /// controls that start right-to-left text.
    private static let rightToLeft: CharacterSet = {
        var characters = CharacterSet(charactersIn: "\u{200F}\u{202B}\u{202E}\u{2067}")
        let scripts: [ClosedRange<Unicode.Scalar>] = [
            "\u{0590}"..."\u{08FF}", "\u{FB1D}"..."\u{FDFF}", "\u{FE70}"..."\u{FEFF}",
            "\u{10800}"..."\u{10FFF}", "\u{1E800}"..."\u{1EFFF}"
        ]
        for script in scripts {
            characters.insert(charactersIn: script)
        }
        return characters
    }()

    /// Puts a newline in place of each line break inside a paragraph, unless
    /// the paragraph has right-to-left text and its lines times its length stay
    /// within 100,000. On iOS 26, TextKit 2 keeps about 23 bytes for each line
    /// and each character of a paragraph of plain text, and more for colored
    /// text (measured 2026-12-08). 3,000 one-digit lines joined by line
    /// separators took 426 MiB. A newline ends the line the same way, and
    /// without right-to-left text it changes nothing else. With right-to-left
    /// text a newline also ends the context that orders that text, so such a
    /// paragraph stays whole up to the limit, an estimated 2 MiB of plain
    /// text. The rule applies from iOS 27 too, where it keeps Core Text from
    /// setting every line of a long paragraph for one tile.
    private static func endingLongParagraphs(of code: NSAttributedString) -> NSAttributedString {
        let string = code.string as NSString
        var paragraphs: [(range: NSRange, lineBreaks: [Int])] = []
        var lineBreak = string.rangeOfCharacter(from: lineBreaks, options: .literal)
        while lineBreak.location != NSNotFound {
            if let last = paragraphs.last, lineBreak.location < NSMaxRange(last.range) {
                paragraphs[paragraphs.count - 1].lineBreaks.append(lineBreak.location)
            } else {
                paragraphs.append((string.paragraphRange(for: lineBreak), [lineBreak.location]))
            }
            let rest = NSMaxRange(lineBreak)
            lineBreak = string.rangeOfCharacter(from: lineBreaks, options: .literal, range: NSRange(location: rest, length: string.length - rest))
        }
        let ending = paragraphs.filter { paragraph in
            (paragraph.lineBreaks.count + 1) * paragraph.range.length > 100_000
                || string.rangeOfCharacter(from: rightToLeft, options: .literal, range: paragraph.range).location == NSNotFound
        }
        guard !ending.isEmpty else { return code }
        let ended = NSMutableAttributedString(attributedString: code)
        for location in ending.flatMap(\.lineBreaks) {
            ended.replaceCharacters(in: NSRange(location: location, length: 1), with: "\n")
        }
        return ended
    }

    /// The width of the widest line and the bottom of the last one.
    var size: CGSize {
        var size = CGSize.zero
        layoutManager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            // Leaving out trailing whitespace only narrows a line, so a paragraph
            // no wider than the widest line so far needs no Core Text.
            if fragment.textLineFragments.contains(where: { frame.minX + $0.typographicBounds.maxX > size.width }) {
                for line in measuredLines(of: fragment) {
                    size.width = max(size.width, frame.minX + line.maxX)
                }
            }
            size.height = max(size.height, frame.maxY)
            return true
        }
        return size
    }

    /// The fragments whose glyphs paint between `minY` and `maxY`, and the area
    /// they paint there with a point to spare for antialiasing. A glyph can
    /// paint outside its own fragment, so whoever draws the area draws these
    /// fragments rather than the ones whose frames meet it.
    func paintedArea(from minY: CGFloat, to maxY: CGFloat) -> (fragments: [NSTextLayoutFragment], bounds: CGRect) {
        let start = layoutManager.textLayoutFragment(for: CGPoint(x: 0, y: minY))?.rangeInElement.location
        var fragments: [NSTextLayoutFragment] = []
        var painted = CGRect.null
        layoutManager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            guard frame.minY < maxY else { return false }
            var paints = false
            for line in measuredLines(of: fragment) where !line.ink.isNull {
                let ink = line.ink.offsetBy(dx: frame.minX, dy: frame.minY)
                if ink.maxY > minY, ink.minY < maxY {
                    painted = painted.union(ink)
                    paints = true
                }
            }
            if paints {
                fragments.append(fragment)
            }
            return true
        }
        return (fragments, painted.isNull ? painted : painted.insetBy(dx: -1, dy: -1))
    }

    private func measuredLines(of fragment: NSTextLayoutFragment) -> [MeasuredLine] {
        let offset = contentStorage.offset(from: contentStorage.documentRange.location, to: fragment.rangeInElement.location)
        if let lines = measuredParagraphs[offset] {
            return lines
        }
        let lines = Self.measure(fragment.textLineFragments)
        measuredParagraphs[offset] = lines
        return lines
    }

    /// TextKit 2 reports neither trailing whitespace nor what glyphs paint, so
    /// Core Text sets the same lines again. One typesetter per paragraph keeps
    /// the bidirectional context of its lines. Trailing whitespace adds width
    /// only as far as its glyphs paint.
    private static func measure(_ lines: [NSTextLineFragment]) -> [MeasuredLine] {
        guard let paragraph = lines.first?.attributedString else { return [] }
        let typesetter = CTTypesetterCreateWithAttributedString(paragraph)
        return lines.map { line in
            let range = CFRange(location: line.characterRange.location, length: line.characterRange.length)
            let coreTextLine = CTTypesetterCreateLine(typesetter, range)
            let bounds = line.typographicBounds
            let image = CTLineGetImageBounds(coreTextLine, nil)
            let trailingWhitespace = CTLineGetTrailingWhitespaceWidth(coreTextLine)
            var width = bounds.width
            if trailingWhitespace > 0 {
                width = max(bounds.width - trailingWhitespace, image.isEmpty ? 0 : min(image.maxX, bounds.width))
            }
            var ink = CGRect.null
            if !image.isEmpty {
                let origin = CGPoint(x: bounds.minX + line.glyphOrigin.x, y: bounds.minY + line.glyphOrigin.y)
                ink = CGRect(x: origin.x + image.minX, y: origin.y - image.maxY, width: image.width, height: image.height)
            }
            if paintsInAnotherFont(coreTextLine, in: paragraph) {
                ink = ink.union(CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width - trailingWhitespace, height: bounds.height))
            }
            return MeasuredLine(maxX: bounds.minX + width, ink: ink)
        }
    }

    /// Whether a run of the line paints in a font that substitutes for the code's
    /// own. Core Text picks such a font for characters the code's fonts lack, or
    /// the renderer wrote it into the text, where it shows as a proportional font
    /// among monospaced ones. TextKit 2 can draw another glyph there than Core
    /// Text measures, as the iOS 26.1 simulator did for `你` in Menlo on
    /// 2026-12-08. Asking TextKit where each such run sits is slow on a long
    /// line, so the whole line up to its trailing whitespace counts as painted
    /// instead.
    private static func paintsInAnotherFont(_ line: CTLine, in paragraph: NSAttributedString) -> Bool {
        (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).contains { run in
            guard let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as? UIFont,
                  !CTRunGetImageBounds(run, nil, CFRange()).isEmpty
            else { return false }
            let requested = paragraph.attribute(.font, at: CTRunGetStringRange(run).location, effectiveRange: nil) as? UIFont
            return font.fontName != requested?.fontName || !CTFontGetSymbolicTraits(font).contains(.traitMonoSpace)
        }
    }
}

/// Its own TextKit 2 stack: the text view's lazily committed layers snapshot blank on the first lift.
final class CodeBlockContentView: UIView {
    let textLayout: CodeBlockTextLayout
    /// The fragments that paint inside the view, as the tile last found them.
    var fragments: [NSTextLayoutFragment] = []

    init(attributedCode: NSAttributedString) {
        textLayout = CodeBlockTextLayout(attributedCode: attributedCode)
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        for fragment in fragments {
            fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
        }
    }
}
