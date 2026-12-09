import UIKit

extension MarkdownStyleConfiguration {
    public static func resolve(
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
        if traitCollection.preferredContentSizeCategory != .large {
            let standardTraits = UITraitCollection(traitsFrom: [
                traitCollection,
                UITraitCollection(preferredContentSizeCategory: .large)
            ])
            let standard = resolve(layers: layers, traitCollection: standardTraits)
            config.standardSize = StandardSizeStyles(standard: standard, resolved: config)
        }
        return config
    }

    public static func baseline(traitCollection: UITraitCollection = .current) -> MarkdownStyleConfiguration {
        resolve(layers: [.default], traitCollection: traitCollection)
    }
}
