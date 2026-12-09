import EnrichedMarkdown
import SwiftUI
import UIKit

/// The bundled Tree-sitter grammars, colored by the `SyntaxToken` theme elements.
struct TreeSitterHighlighter: DefaultThemedCodeHighlighter {
    var defaultTheme: MarkdownTheme { .syntaxHighlightingDefault }

    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [MarkdownCodeHighlight] {
        let colors = config.syntaxHighlight.colors
        guard !colors.isEmpty else { return [] }

        return SyntaxHighlighter.tokens(in: Array(code.utf8), language: language).compactMap { token in
            colors[token.type].map { MarkdownCodeHighlight(range: token.range, color: $0) }
        }
    }
}

public extension View {
    /// Colors fenced code blocks by their info string's language; `false` turns code highlighting off for a subtree,
    /// including a highlighter set with `.markdownCodeHighlighter(_:)` further out.
    func markdownSyntaxHighlighting(_ isEnabled: Bool = true) -> some View {
        markdownCodeHighlighting(isEnabled ? .treeSitter : nil)
    }
}

private extension MarkdownRenderPlugin where Self == CodeHighlightingPlugin {
    static var treeSitter: Self {
        CodeHighlightingPlugin(highlighter: TreeSitterHighlighter())
    }
}

public extension MarkdownRenderer {
    /// `MarkdownRenderer.render` with syntax highlighting; resolve `config` with `.syntaxHighlightingDefault` among its layers.
    static func renderSyntaxHighlighted(
        _ markdown: String,
        config: MarkdownStyleConfiguration,
        options: MarkdownParsingOptions = .commonMark,
        imageRequestHeaders: [String: String] = [:],
        imageSourceResolver: (any MarkdownImageSourceResolver)? = nil,
        writingDirection: MarkdownWritingDirection = .firstStrong,
        layoutDirection: UIUserInterfaceLayoutDirection = .leftToRight,
        codeBlockLayout: MarkdownCodeBlockLayout = .wrapping
    ) -> NSAttributedString {
        render(
            markdown,
            config: config,
            options: options,
            imageRequestHeaders: imageRequestHeaders,
            imageSourceResolver: imageSourceResolver,
            plugins: [.treeSitter],
            writingDirection: writingDirection,
            layoutDirection: layoutDirection,
            codeBlockLayout: codeBlockLayout
        ).text
    }
}
