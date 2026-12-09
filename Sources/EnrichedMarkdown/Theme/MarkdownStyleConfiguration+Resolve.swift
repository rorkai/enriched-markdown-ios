import UIKit

extension MarkdownStyleConfiguration {
    /// Resolves the theme layers for the traits, from the lowest layer to the highest.
    ///
    /// A theme's line heights are for the default text size. At another text size, each line
    /// height scales as the font of its element does, so lines of text that grows with Dynamic
    /// Type never overlap. If an element's font has a fixed size, its line height stays as the
    /// theme sets it.
    public static func resolve(
        layers: [MarkdownTheme],
        traitCollection: UITraitCollection
    ) -> MarkdownStyleConfiguration {
        var config = resolved(layers: layers, traitCollection: traitCollection)
        let category = traitCollection.preferredContentSizeCategory
        if category != .large, category != .unspecified {
            let defaultSize = UITraitCollection(traitsFrom: [
                traitCollection,
                UITraitCollection(preferredContentSizeCategory: .large)
            ])
            config.scaleLineHeights(from: resolved(layers: layers, traitCollection: defaultSize))
        }
        return config
    }

    public static func baseline(traitCollection: UITraitCollection = .current) -> MarkdownStyleConfiguration {
        resolve(layers: [.default], traitCollection: traitCollection)
    }

    private static func resolved(
        layers: [MarkdownTheme],
        traitCollection: UITraitCollection
    ) -> MarkdownStyleConfiguration {
        var config = MarkdownStyleConfiguration()
        config.userInterfaceStyle = traitCollection.userInterfaceStyle
        config.accessibilityContrast = traitCollection.accessibilityContrast
        config.preferredContentSizeCategory = traitCollection.preferredContentSizeCategory
        for layer in layers {
            layer.apply(to: &config, traitCollection: traitCollection)
        }
        return config
    }

    /// Scales each line height by how much larger its font is than in `standard`, which holds
    /// the same layers resolved at the default text size.
    private mutating func scaleLineHeights(from standard: MarkdownStyleConfiguration) {
        scaleLineHeight(\.paragraph, from: standard)
        scaleLineHeight(\.heading1, from: standard)
        scaleLineHeight(\.heading2, from: standard)
        scaleLineHeight(\.heading3, from: standard)
        scaleLineHeight(\.heading4, from: standard)
        scaleLineHeight(\.heading5, from: standard)
        scaleLineHeight(\.heading6, from: standard)
        scaleLineHeight(\.link, from: standard)
        scaleLineHeight(\.strong, from: standard)
        scaleLineHeight(\.emphasis, from: standard)
        scaleLineHeight(\.strikethrough, from: standard)
        scaleLineHeight(\.underline, from: standard)
        scaleLineHeight(\.highlight, from: standard)
        scaleLineHeight(\.code, from: standard)
        scaleLineHeight(\.codeBlock, from: standard)
        scaleLineHeight(\.blockquote, from: standard)
        scaleLineHeight(\.list, from: standard)
        scaleLineHeight(\.table, from: standard)
    }

    private mutating func scaleLineHeight<Style: TextStyleRecord>(
        _ style: WritableKeyPath<MarkdownStyleConfiguration, Style>,
        from standard: MarkdownStyleConfiguration
    ) {
        guard let lineHeight = self[keyPath: style].lineHeight,
              let size = self[keyPath: style].font?.pointSize,
              let standardSize = standard[keyPath: style].font?.pointSize,
              standardSize > 0
        else { return }
        self[keyPath: style].lineHeight = lineHeight * size / standardSize
    }
}
