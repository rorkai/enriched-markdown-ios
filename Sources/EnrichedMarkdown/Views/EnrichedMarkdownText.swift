import SwiftUI
import UIKit

public struct EnrichedMarkdownText: View {
    private let markdown: String
    private let options: MarkdownParsingOptions

    @Environment(\.markdownThemeLayers) private var themeLayers
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.openURL) private var openURL
    @Environment(\.markdownLinkPressHandler) private var onLinkPress
    @Environment(\.markdownLinkLongPressHandler) private var onLinkLongPress
    @Environment(\.markdownSelectionMenu) private var selectionMenuConfig
    @Environment(\.markdownSelectable) private var isSelectionEnabled
    @Environment(\.markdownSelectionColor) private var selectionColor
    @Environment(\.markdownImageRequestHeaders) private var imageRequestHeaders
    @Environment(\.markdownImageSourceResolver) private var imageSourceResolver
    @Environment(\.markdownRenderPlugins) private var renderPlugins
    @Environment(\.markdownTaskListItemToggleHandler) private var onTaskListItemToggle
    @Environment(\.markdownTaskListItemToggleEnabled) private var isTaskListToggleEnabled
    @Environment(\.markdownSpoilerOverlay) private var spoilerOverlay
    @Environment(\.markdownAccessibilityLabels) private var accessibilityLabels
    @Environment(\.markdownWritingDirection) private var writingDirection
    @Environment(\.markdownCodeBlockLayout) private var codeBlockLayout
    @Environment(\.markdownCodeBlockCopyHandler) private var onCodeBlockCopy
    @Environment(\.markdownBottomMarginVisibility) private var bottomMarginVisibility
    @Environment(\.markdownRendersFirstFrameSynchronously) private var rendersFirstFrameSynchronously
    @Environment(\.markdownFadesInAppendedText) private var fadesInAppendedText
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    // The fallback for paragraphs with no strong directional character.
    @Environment(\.layoutDirection) private var layoutDirection
    @StateObject private var renderStore: MarkdownRenderStore

    public init(_ markdown: String, options: MarkdownParsingOptions = .commonMark) {
        self.init(markdown, options: options, renderStore: MarkdownRenderStore())
    }

    init(
        _ markdown: String,
        options: MarkdownParsingOptions = .commonMark,
        renderStore: @autoclosure @escaping () -> MarkdownRenderStore
    ) {
        self.markdown = markdown
        self.options = options
        _renderStore = StateObject(wrappedValue: renderStore())
    }

    private var styleConfig: MarkdownStyleConfiguration {
        let traitCollection = ThemeResolver.traitCollection(
            colorScheme: colorScheme,
            dynamicTypeSize: dynamicTypeSize,
            contrast: colorSchemeContrast
        )
        // Plugin defaults go above `MarkdownTheme.default` (the environment's
        // first layer) and below the app's themes.
        var layers = themeLayers
        layers.insert(contentsOf: renderPlugins.compactMap(\.defaultTheme), at: min(1, layers.count))
        return MarkdownStyleConfiguration.resolve(layers: layers, traitCollection: traitCollection)
    }

    public var body: some View {
        // Resolved once: `styleConfig` rebuilds the whole config on each read.
        let config = styleConfig
        let fades = fadesInAppendedText && !reducesMotion
        var options = options
        options.sourceSpans = fades
        let inputs = MarkdownRenderInputs(
            markdown: markdown,
            config: config,
            options: options,
            imageRequestHeaders: imageRequestHeaders,
            imageSourceResolver: MarkdownImageSourceResolverReference(resolver: imageSourceResolver),
            plugins: RenderPluginList(values: renderPlugins),
            writingDirection: writingDirection,
            layoutDirection: layoutDirection,
            codeBlockLayout: codeBlockLayout
        )
        if rendersFirstFrameSynchronously {
            renderStore.renderFirstFrameIfNeeded(inputs)
        }
        return MarkdownTextViewRepresentable(
            attributedText: renderStore.attributedText,
            source: renderStore.source,
            isBottomMarginEnabled: bottomMarginVisibility == .visible,
            fadesInAppendedText: fades,
            styleConfig: config,
            openURL: { openURL($0) },
            onLinkPress: onLinkPress,
            onLinkLongPress: onLinkLongPress,
            selectionMenuConfig: selectionMenuConfig,
            isSelectionEnabled: isSelectionEnabled,
            selectionColor: selectionColor,
            onTaskListItemTap: isTaskListToggleEnabled ? { hit in
                let checked = !hit.checked
                renderStore.applyTaskListToggle(index: hit.index, checked: checked, config: config)
                onTaskListItemToggle?(
                    TaskListItemToggle(index: hit.index, isChecked: checked, text: hit.itemText)
                )
            } : nil,
            spoilerOverlay: spoilerOverlay,
            onSpoilerTap: { range in
                renderStore.revealSpoiler(in: range)
            },
            onCodeBlockCopy: onCodeBlockCopy,
            accessibilityLabels: accessibilityLabels
        )
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            renderStore.schedule(inputs)
        }
        // Runs against the previous view value, so the render takes the
        // closure's inputs; the view's would be one update behind.
        .onChange(of: inputs) { newValue in
            renderStore.schedule(newValue)
        }
        .onDisappear {
            renderStore.invalidate()
        }
    }
}

#if DEBUG
private let previewMarkdown = """
# Enriched Markdown

Paragraphs support **bold**, *italic*, `inline code`, and [links](https://swmansion.com).

## Lists

- First item
- Second item
  1. Nested ordered item
  2. Another one

> Blockquotes render with a border and background.

```swift
let answer = 42
```

---

Final paragraph after a thematic break.
"""

#Preview("Default theme") {
    ScrollView {
        EnrichedMarkdownText(previewMarkdown)
            .padding()
    }
}

#Preview("Default theme, dark") {
    ScrollView {
        EnrichedMarkdownText(previewMarkdown)
            .padding()
    }
    .preferredColorScheme(.dark)
}

#Preview("Custom theme") {
    ScrollView {
        EnrichedMarkdownText(previewMarkdown)
            .padding()
    }
    .markdownTheme(
        MarkdownTheme {
            Heading(1)
                .foregroundStyle(.purple)
            Link()
                .foregroundStyle(.teal)
                .underline(true)
            Blockquote()
                .border(.orange, width: 4)
        }
    )
}
#endif
