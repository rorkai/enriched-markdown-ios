import UIKit
import UniformTypeIdentifiers

struct CodeBlockAttachmentStyle: Equatable {
    var font = Self.defaultFont
    var textColor: UIColor = .label
    var backgroundColor: UIColor
    var borderColor: UIColor
    var borderWidth: CGFloat
    var cornerRadius: CGFloat
    var padding: CGFloat
    /// How the theme sets the lines, or nil to leave them to the font.
    var lineLayout: LineHeightLayout?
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
        lineLayout = config.codeBlockLayout
        if let value = style.marginTop { marginTop = value }
        if let value = style.marginBottom { marginBottom = value }
        headerForegroundColor = style.headerForegroundColor
    }

    /// The theme's height for a line of the block's font, or 0 if the theme gives none.
    var lineHeight: CGFloat {
        lineLayout?.minimum ?? 0
    }

    static var defaultFont: UIFont {
        .monospacedSystemFont(ofSize: 14, weight: .regular)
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

    static func compute(codeSize: CGSize, style: CodeBlockAttachmentStyle) -> CodeBlockAttachmentLayout {
        let contentInset = style.padding + style.borderWidth
        return CodeBlockAttachmentLayout(
            codeSize: CGSize(width: ceil(codeSize.width), height: ceil(codeSize.height)),
            contentInset: contentInset,
            headerHeight: contentInset + ceil(style.headerFont.lineHeight)
        )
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
    let lines: CodeBlockLines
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
        lines: CodeBlockLines,
        style: CodeBlockAttachmentStyle,
        layout: CodeBlockAttachmentLayout
    ) {
        self.code = code
        self.language = language
        self.fenceCharacter = fenceCharacter
        self.attributedCode = attributedCode
        self.lines = lines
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

    /// The blocks of the code block attachments in `text`, in the order the code blocks appear.
    static func lines(in text: NSAttributedString) -> [CodeBlockLines] {
        var blocks: [CodeBlockLines] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? CodeBlockAttachment {
                blocks.append(attachment.lines)
            }
        }
        return blocks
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
        if let layout = style.lineLayout {
            ParagraphStyleHelpers.applyCodeLineHeight(to: output, range: NSRange(location: 0, length: output.length), layout: layout)
        }
        return output
    }
}
