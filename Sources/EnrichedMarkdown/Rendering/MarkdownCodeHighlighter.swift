import UIKit

/// Colors the code of fenced blocks whose info string names a language;
/// install one with `.markdownCodeHighlighter(_:)`.
///
/// The renderer calls it on its background queue, once per block on every
/// render, so it has to be safe off the main thread and should cache what is
/// expensive to build. A view re-renders when the highlighter value changes,
/// so a highlighter with parameters should keep them in stored properties and
/// let `Equatable` synthesis compare them.
public protocol MarkdownCodeHighlighter: Equatable, Sendable {
    /// The colored ranges of `code`. Ranges are UTF-16 offsets into `code`,
    /// and a later range wins where two overlap. A range outside `code` or
    /// with a negative length is dropped. Text no range covers keeps
    /// the `CodeBlock()` color, and only the color changes, so a highlighted
    /// block measures exactly like a plain one.
    ///
    /// - Parameters:
    ///   - code: The block's text without its fences.
    ///   - language: The first word of the info string, as written.
    ///   - config: The style the document renders with.
    ///   - traitCollection: The interface style and content size category
    ///     `config` was resolved for. Return colors for these traits rather
    ///     than dynamic colors.
    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [MarkdownCodeHighlight]
}

/// A range of a code block's text and the color it takes.
public struct MarkdownCodeHighlight: Equatable, Sendable {
    /// UTF-16 offsets into the code passed to the highlighter.
    public var range: NSRange
    public var color: UIColor

    public init(range: NSRange, color: UIColor) {
        self.range = range
        self.color = color
    }
}

/// A highlighter that ships theme defaults, such as the bundled Tree-sitter
/// palette, layered the way a plugin's `defaultTheme` is.
package protocol DefaultThemedCodeHighlighter: MarkdownCodeHighlighter {
    var defaultTheme: MarkdownTheme { get }
}

/// Applies a `MarkdownCodeHighlighter` to every labeled code block.
package struct CodeHighlightingPlugin: MarkdownRenderPlugin, Equatable {
    package let highlighter: any MarkdownCodeHighlighter

    package init(highlighter: any MarkdownCodeHighlighter) {
        self.highlighter = highlighter
    }

    package var defaultTheme: MarkdownTheme? {
        (highlighter as? any DefaultThemedCodeHighlighter)?.defaultTheme
    }

    package func styleCodeBlock(
        in output: NSMutableAttributedString,
        range: NSRange,
        language: String,
        config: MarkdownStyleConfiguration
    ) {
        let code = (output.string as NSString).substring(with: range)
        let traitCollection = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: config.userInterfaceStyle),
            UITraitCollection(preferredContentSizeCategory: config.preferredContentSizeCategory)
        ])
        let highlights = highlighter.highlights(in: code, language: language, config: config, traitCollection: traitCollection)
        for highlight in highlights {
            let location = highlight.range.location
            let length = highlight.range.length
            guard location >= 0, length >= 0, location <= range.length, length <= range.length - location else { continue }
            output.addAttribute(
                .foregroundColor,
                value: highlight.color,
                range: NSRange(location: range.location + location, length: length)
            )
        }
    }

    package static func == (lhs: CodeHighlightingPlugin, rhs: CodeHighlightingPlugin) -> Bool {
        lhs.highlighter.isEqual(to: rhs.highlighter)
    }
}
