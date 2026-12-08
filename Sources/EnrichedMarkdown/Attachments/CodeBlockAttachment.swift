import UIKit
import UniformTypeIdentifiers

struct CodeBlockAttachmentStyle: Equatable {
    var font: UIFont = .monospacedSystemFont(ofSize: 14, weight: .regular)
    var textColor: UIColor = .label
    var backgroundColor: UIColor
    var borderColor: UIColor
    var borderWidth: CGFloat
    var cornerRadius: CGFloat
    var padding: CGFloat
    var lineHeight: CGFloat = 0
    var marginTop: CGFloat = 0
    var marginBottom: CGFloat = 0
    var headerForegroundColor: UIColor?

    static let headerLabelScale: CGFloat = 0.85
    static let headerIconScale: CGFloat = 0.72
    static let headerSecondaryAlpha: CGFloat = 0.6
    static let headerDividerAlpha: CGFloat = 0.2

    init(config: MarkdownStyleConfiguration) {
        let decoration = BlockDecorationConfig(styleConfig: config)
        backgroundColor = decoration.codeBlockBackgroundColor
        borderColor = decoration.codeBlockBorderColor
        borderWidth = decoration.codeBlockBorderWidth
        cornerRadius = decoration.codeBlockBorderRadius
        padding = decoration.codeBlockPadding

        let style = config.codeBlock
        if let value = style.font { font = value }
        if let value = style.foregroundColor { textColor = value }
        if let value = style.lineHeight { lineHeight = value }
        if let value = style.marginTop { marginTop = value }
        if let value = style.marginBottom { marginBottom = value }
        headerForegroundColor = style.headerForegroundColor
    }

    var headerFont: UIFont {
        .systemFont(ofSize: font.pointSize * Self.headerLabelScale, weight: .medium)
    }

    var headerTextColor: UIColor {
        headerForegroundColor ?? textColor.withAlphaComponent(Self.headerSecondaryAlpha)
    }

    var dividerColor: UIColor {
        headerForegroundColor?.withAlphaComponent(Self.headerDividerAlpha / Self.headerSecondaryAlpha)
            ?? textColor.withAlphaComponent(Self.headerDividerAlpha)
    }
}

struct CodeBlockAttachmentLayout: Equatable {
    let codeSize: CGSize
    let contentInset: CGFloat
    let headerHeight: CGFloat

    var dividerY: CGFloat { headerHeight + contentInset / 2 }
    var headerCenterY: CGFloat { (headerHeight + contentInset / 2) / 2 }
    var totalHeight: CGFloat { headerHeight + contentInset * 2 + codeSize.height }

    /// Measured: a themed line height's baseline offset shortens TextKit 2 fragments.
    ///
    /// Pass the code after highlighting. A color change can split a ligature
    /// and change the width.
    static func compute(attributedCode: NSAttributedString, style: CodeBlockAttachmentStyle) -> CodeBlockAttachmentLayout {
        let size = typographicSize(of: attributedCode)
        let height = attributedCode.length == 0 ? 0 : ceil(size.height)
        let contentInset = style.padding + style.borderWidth
        return CodeBlockAttachmentLayout(
            codeSize: CGSize(width: ceil(size.width), height: height),
            contentInset: contentInset,
            headerHeight: contentInset + ceil(style.headerFont.lineHeight)
        )
    }

    /// Before iOS 27, `boundingRect` takes seconds on long code. From iOS 27
    /// it is faster than TextKit 2 (measured 2026-12-08). Recheck on each new iOS.
    private static func typographicSize(of code: NSAttributedString) -> CGSize {
        if #available(iOS 27, *) {
            return code.boundingRect(
                with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            ).size
        }
        return CodeBlockTextLayout(attributedCode: code).size
    }
}

final class CodeBlockAttachment: NSTextAttachment, MarkdownPluginAttachment, HorizontallyScrollingAttachment {
    /// Must be a resolvable UTI — NSTextAttachment silently drops any other
    /// string, which breaks the provider-class lookup.
    static let fileType: String = UTType(
        filenameExtension: "enriched-markdown-code"
    )?.identifier ?? "public.data"

    /// UIKit installs the view only via this registration; overriding
    /// `viewProvider(for:...)` on the attachment breaks it.
    private static let providerRegistration: Void = {
        NSTextAttachment.registerViewProviderClass(
            CodeBlockAttachmentViewProvider.self,
            forFileType: CodeBlockAttachment.fileType
        )
    }()

    let code: String
    let language: String?
    let fenceCharacter: String
    let attributedCode: NSAttributedString
    let style: CodeBlockAttachmentStyle
    let layout: CodeBlockAttachmentLayout

    var preservedContentOffset: CGPoint = .zero

    /// Kept across provider recreations; a fresh view blanks the context-menu lift.
    var hostedView: CodeBlockAttachmentView?

    init(
        code: String,
        language: String?,
        fenceCharacter: String,
        attributedCode: NSAttributedString,
        style: CodeBlockAttachmentStyle,
        layout: CodeBlockAttachmentLayout
    ) {
        self.code = code
        self.language = language
        self.fenceCharacter = fenceCharacter
        self.attributedCode = attributedCode
        self.style = style
        self.layout = layout
        _ = Self.providerRegistration
        // fileType only persists with non-nil contents; the data is never read.
        super.init(data: Data("code".utf8), ofType: Self.fileType)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var displayLanguage: String? {
        language.map(CodeBlockLanguageNames.displayName)
    }

    var isBlock: Bool { true }

    var literalText: String { code }

    func markdownText() -> String {
        var fenceLength = 3
        var run = 0
        for character in code {
            run = String(character) == fenceCharacter ? run + 1 : 0
            fenceLength = max(fenceLength, run + 1)
        }
        let fence = String(repeating: fenceCharacter, count: fenceLength)
        let opening = fence + (language ?? "")
        return code.isEmpty ? "\(opening)\n\(fence)" : "\(opening)\n\(code)\n\(fence)"
    }

    /// Turns the line separators of a long paragraph into newlines. On iOS 26,
    /// TextKit 2 keeps about 23 bytes for each line and each character of its
    /// paragraph, so 3,000 one-digit lines joined by line separators took
    /// 426 MiB (measured 2026-12-08). A newline ends a line the same way, but
    /// it also ends the context that orders right-to-left text. So a paragraph
    /// keeps its separators while its lines times its length stay within
    /// 20,000, which costs under half a megabyte. The limit applies from
    /// iOS 27 too, so a block reads the same on every version. Call it after
    /// highlighting, so a highlighter reads the code as written. Copying uses
    /// `code`, which keeps the separators.
    static func endLongParagraphsAtLineSeparators(in attributedCode: NSMutableAttributedString) {
        let code = attributedCode.string as NSString
        var paragraphs: [(range: NSRange, separators: [Int])] = []
        var separator = code.range(of: "\u{2028}", options: .literal)
        while separator.location != NSNotFound {
            if let last = paragraphs.last, separator.location < NSMaxRange(last.range) {
                paragraphs[paragraphs.count - 1].separators.append(separator.location)
            } else {
                paragraphs.append((code.paragraphRange(for: separator), [separator.location]))
            }
            let rest = NSMaxRange(separator)
            separator = code.range(of: "\u{2028}", options: .literal, range: NSRange(location: rest, length: code.length - rest))
        }
        for paragraph in paragraphs where (paragraph.separators.count + 1) * paragraph.range.length > 20_000 {
            for location in paragraph.separators {
                attributedCode.replaceCharacters(in: NSRange(location: location, length: 1), with: "\n")
            }
        }
    }

    static func attributedCode(_ code: String, style: CodeBlockAttachmentStyle) -> NSMutableAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
        paragraphStyle.baseWritingDirection = .leftToRight
        paragraphStyle.lineBreakMode = .byClipping

        let output = NSMutableAttributedString(string: code, attributes: [
            .font: style.font,
            .foregroundColor: style.textColor,
            .paragraphStyle: paragraphStyle
        ])
        if style.lineHeight > 0 {
            ParagraphStyleHelpers.applyBlockLineHeight(
                to: output,
                range: NSRange(location: 0, length: output.length),
                lineHeight: style.lineHeight
            )
        }
        return output
    }
}
