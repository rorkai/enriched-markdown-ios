import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class AppendedTextFadeTests: XCTestCase {
    private static let ink = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
    private static let linkInk = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

    private static let config: MarkdownStyleConfiguration = {
        let theme = MarkdownTheme {
            Paragraph().foregroundStyle(Color(uiColor: ink))
            Link().foregroundStyle(Color(uiColor: linkInk)).underline()
        }
        let traits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .large)
        return MarkdownStyleConfiguration.resolve(layers: [.default, theme], traitCollection: traits)
    }()

    private var time: CFTimeInterval = 100
    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows.removeAll()
        super.tearDown()
    }

    // MARK: - Where a fade starts

    private func text(_ string: String) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: UIFont.systemFont(ofSize: 17),
            .foregroundColor: UIColor.black
        ])
    }

    func testTheFirstTextShowsAtOnce() {
        XCTAssertNil(AppendedTextFade.appendedLocation(
            from: text(""), markdown: "", to: text("Hello"), markdown: "Hello"
        ))
    }

    func testAddedTextFadesFromTheOldEnd() {
        XCTAssertEqual(AppendedTextFade.appendedLocation(
            from: text("Hello"), markdown: "Hello", to: text("Hello world"), markdown: "Hello world"
        ), 5)
    }

    func testRestyledTextFadesOnlyAsMuchAsTheDocumentGrew() {
        XCTAssertEqual(AppendedTextFade.appendedLocation(
            from: text("**Days"), markdown: "**Days", to: text("Days kept"), markdown: "**Days kept**"
        ), 6)
    }

    func testTextThatDoesNotGrowShowsAtOnce() {
        XCTAssertNil(AppendedTextFade.appendedLocation(
            from: text("Hello"), markdown: "Hello", to: text("Hello"), markdown: "Hello "
        ))
        XCTAssertNil(AppendedTextFade.appendedLocation(
            from: text("Hello world"), markdown: "Hello world", to: text("Hello"), markdown: "Hello"
        ))
    }

    func testReplacedMarkdownShowsAtOnce() {
        XCTAssertNil(AppendedTextFade.appendedLocation(
            from: text("x\nAlpha"), markdown: "x\nAlpha", to: text("y\nBravo"), markdown: "y\nBravo"
        ))
        XCTAssertNil(AppendedTextFade.appendedLocation(
            from: text("Alpha"), markdown: "Alpha", to: text("Bravo Charlie"), markdown: "Bravo Charlie"
        ))
    }

    func testTextWithoutItsMarkdownShowsAtOnce() {
        XCTAssertNil(AppendedTextFade.appendedLocation(
            from: text("Hello"), markdown: nil, to: text("Hello world"), markdown: nil
        ))
    }

    func testAFadeStartsAtTheStartOfACharacter() {
        XCTAssertEqual(AppendedTextFade.appendedLocation(
            from: text("*A"), markdown: "*A", to: text("A😀"), markdown: "*A*😀"
        ), 1)
    }

    // MARK: - What the text view draws

    func testAddedTextIsHiddenFirstThenShowsPartlyAndThenInFull() {
        let before = drawnInk(of: installedTextView(showing: "Prefix"), near: Self.ink)
        let after = drawnInk(of: installedTextView(showing: "Prefix Tail"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix Tail", in: textView)
        let first = drawnInk(of: textView, near: Self.ink)
        advance(by: AppendedTextFade.duration / 2, in: textView)
        let middle = drawnInk(of: textView, near: Self.ink)
        advance(by: AppendedTextFade.duration, in: textView)
        let last = drawnInk(of: textView, near: Self.ink)

        XCTAssertGreaterThan(after, before)
        XCTAssertEqual(first, before, accuracy: (after - before) * 0.02, "added text showed on its first frame")
        XCTAssertGreaterThan(middle, before + (after - before) * 0.4, "added text did not redraw mid-fade")
        XCTAssertLessThan(middle, before + (after - before) * 0.95, "added text showed in full mid-fade")
        XCTAssertEqual(last, after, accuracy: after * 0.005, "added text did not show in full after its fade")
    }

    func testAnAddedParagraphBelowTheOldHeightIsHiddenFirst() {
        let before = drawnInk(of: installedTextView(showing: "Prefix"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix\n\nA paragraph that starts below the old height", in: textView)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), before, accuracy: before * 0.02)
    }

    func testALinkUnderlineFadesInWithItsWords() {
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix [Tail](https://example.com)", in: textView)
        let first = drawnInk(of: textView, near: Self.linkInk)
        advance(by: AppendedTextFade.duration * 2, in: textView)
        let last = drawnInk(of: textView, near: Self.linkInk)

        XCTAssertEqual(first, 0, "the link or its underline showed before its fade")
        XCTAssertGreaterThan(last, 0)
    }

    func testReplacedTextShowsAtOnceAndEndsTheFade() {
        let expected = drawnInk(of: installedTextView(showing: "Bravo Charlie"), near: Self.ink)
        let textView = installedTextView(showing: "Alpha", fades: true)

        show("Alpha Beta", in: textView)
        advance(by: AppendedTextFade.duration / 4, in: textView)
        show("Bravo Charlie", in: textView)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    func testTurningTheFadeOffShowsFadingTextAtOnce() {
        let expected = drawnInk(of: installedTextView(showing: "Prefix Tail"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix Tail", in: textView)
        textView.fadesInAppendedText = false

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    func testAddedTextShowsAtOnceWithoutTheModifier() {
        let expected = drawnInk(of: installedTextView(showing: "Prefix Tail"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix")

        show("Prefix Tail", in: textView)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    // MARK: - Support

    /// A text view in its own window showing `markdown`, whose fades run on the test's clock.
    private func installedTextView(showing markdown: String, fades: Bool = false) -> MarkdownTextView {
        let textView = MarkdownTextView()
        textView.backgroundColor = .clear
        textView.styleConfig = Self.config
        textView.appendedTextFade.now = { [unowned self] in time }
        textView.fadesInAppendedText = fades
        textView.frame = CGRect(x: 0, y: 0, width: 320, height: 10)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.overrideUserInterfaceStyle = .light
        window.addSubview(textView)
        window.makeKeyAndVisible()
        windows.append(window)
        show(markdown, in: textView)
        return textView
    }

    private func show(_ markdown: String, in textView: MarkdownTextView) {
        textView.setMarkdownAttributedText(MarkdownRenderer.render(markdown, config: Self.config), markdown: markdown)
        let fit = textView.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
        textView.frame.size.height = fit.height
    }

    private func advance(by interval: CFTimeInterval, in textView: MarkdownTextView) {
        time += interval
        textView.appendedTextFade.paintFrame()
    }

    /// The opacity summed over the pixels drawn in `color`'s hue, as the text view's layers
    /// show it after a display pass.
    private func drawnInk(of textView: MarkdownTextView, near color: UIColor) -> Double {
        textView.layoutIfNeeded()
        func display(_ layer: CALayer) {
            layer.displayIfNeeded()
            layer.sublayers?.forEach(display)
        }
        display(textView.layer)
        let image = UIGraphicsImageRenderer(bounds: textView.bounds).image { context in
            textView.layer.render(in: context.cgContext)
        }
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
        let dominant = [red, green, blue].firstIndex(of: 1) ?? 2
        let others = (0..<3).filter { $0 != dominant }
        return stride(from: 0, to: bytes.count, by: 4).reduce(0.0) { total, index in
            let isHue = others.allSatisfy { Int(bytes[index + dominant]) > Int(bytes[index + $0]) + 8 }
            return isHue ? total + Double(bytes[index + 3]) : total
        }
    }
}
