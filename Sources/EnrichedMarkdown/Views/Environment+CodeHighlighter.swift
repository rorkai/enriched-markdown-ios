import SwiftUI

public extension View {
    /// Colors fenced code blocks with `highlighter`, or leaves them in the
    /// `CodeBlock()` color when it is nil. One highlighter applies at a time,
    /// so the innermost modifier wins, `.markdownSyntaxHighlighting()`
    /// included.
    func markdownCodeHighlighter(_ highlighter: (any MarkdownCodeHighlighter)?) -> some View {
        markdownCodeHighlighting(highlighter.map { CodeHighlightingPlugin(highlighter: $0) })
    }
}

package extension View {
    /// Installs `plugin` in place of any highlighter set further out.
    func markdownCodeHighlighting(_ plugin: CodeHighlightingPlugin?) -> some View {
        transformEnvironment(\.markdownRenderPlugins) { plugins in
            plugins.removeAll { $0 is CodeHighlightingPlugin }
            if let plugin {
                plugins.append(plugin)
            }
        }
    }
}
