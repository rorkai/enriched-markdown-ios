import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

final class TraitCollectionTests: XCTestCase {
    func testConfigsDifferAcrossColorSchemes() {
        let lightTraits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .large)
        let darkTraits = ThemeResolver.traitCollection(colorScheme: .dark, dynamicTypeSize: .large)

        let lightConfig = MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: lightTraits)
        let darkConfig = MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: darkTraits)

        XCTAssertNotEqual(lightConfig, darkConfig)
    }

    /// Text rendered while the view was light draws in the dark colors once
    /// the view is dark, so a render that never lands for the new appearance
    /// cannot leave text in the old one's colors.
    func testRenderedTextFollowsTheAppearanceItDrawsIn() throws {
        let ink = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        let theme = MarkdownTheme {
            Paragraph().foregroundStyle(Color(uiColor: ink))
            Code().foregroundStyle(Color(uiColor: ink))
        }
        let lightTraits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .large)
        let config = MarkdownStyleConfiguration.resolve(layers: [.default, theme], traitCollection: lightTraits)

        let text = MarkdownRenderer.render("Plain and `code`", config: config)

        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        for location in [0, text.length - 2] {
            let color = try XCTUnwrap(text.attribute(.foregroundColor, at: location, effectiveRange: nil) as? UIColor)
            XCTAssertEqual(color.resolvedColor(with: darkTraits), UIColor.white.resolvedColor(with: darkTraits))
        }
    }

    func testTraitCollectionMapsDynamicTypeSize() {
        let smallTraits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .small)
        let largeTraits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .xxxLarge)

        let smallConfig = MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: smallTraits)
        let largeConfig = MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: largeTraits)

        let smallSize = smallConfig.paragraph.font?.pointSize ?? 0
        let largeSize = largeConfig.paragraph.font?.pointSize ?? 0
        XCTAssertGreaterThan(largeSize, smallSize)
    }
}
