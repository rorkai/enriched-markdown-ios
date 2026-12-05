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

    /// One installed text view, its attributed string never replaced, draws
    /// each appearance's colors as the window goes light, dark, then light.
    @MainActor
    func testInstalledTextViewRedrawsInEachAppearance() throws {
        let lightInk = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        let darkInk = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        let ink = UIColor { $0.userInterfaceStyle == .dark ? darkInk : lightInk }
        let theme = MarkdownTheme {
            Paragraph().foregroundStyle(Color(uiColor: ink))
            Code().foregroundStyle(Color(uiColor: ink))
            CodeBlock().foregroundStyle(Color(uiColor: ink))
            Table().foregroundStyle(Color(uiColor: ink)).headerForegroundStyle(Color(uiColor: ink))
        }
        let lightTraits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .large)
        let config = MarkdownStyleConfiguration.resolve(layers: [.default, theme], traitCollection: lightTraits)
        let markdown = "Plain and `code`\n\n```\nlet block = 1\n```\n\n| Head |\n| --- |\n| Cell |\n"
        let rendered = MarkdownRenderer.render(markdown, config: config)

        let textView = MarkdownTextView()
        textView.styleConfig = config
        textView.frame = CGRect(x: 0, y: 0, width: 320, height: 10)
        textView.setMarkdownAttributedText(rendered)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.overrideUserInterfaceStyle = .light
        window.addSubview(textView)
        window.makeKeyAndVisible()
        textView.frame.size.height = textView.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)).height

        func inkCounts() -> (light: Int, dark: Int) {
            textView.layoutIfNeeded()
            func display(_ layer: CALayer) {
                layer.displayIfNeeded()
                layer.sublayers?.forEach(display)
            }
            display(textView.layer)
            let image = UIGraphicsImageRenderer(bounds: textView.bounds).image { context in
                textView.layer.render(in: context.cgContext)
            }
            return (pixels(of: image, near: lightInk), pixels(of: image, near: darkInk))
        }

        let firstLight = inkCounts()
        window.overrideUserInterfaceStyle = .dark
        let dark = inkCounts()
        window.overrideUserInterfaceStyle = .light
        let secondLight = inkCounts()

        XCTAssertGreaterThan(firstLight.light, 0)
        XCTAssertEqual(firstLight.dark, 0)
        XCTAssertEqual(dark.light, 0, "light ink left after the switch to dark")
        XCTAssertGreaterThan(dark.dark, 0)
        XCTAssertEqual(secondLight.light, firstLight.light)
        XCTAssertEqual(secondLight.dark, 0, "dark ink left after the switch back to light")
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

    private func pixels(of image: UIImage, near color: UIColor) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width, height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        let target = [red, green, blue].map { Int($0 * 255) }
        return stride(from: 0, to: bytes.count, by: 4).filter { index in
            bytes[index + 3] > 200 && (0..<3).allSatisfy { abs(Int(bytes[index + $0]) - target[$0]) <= 40 }
        }.count
    }
}
