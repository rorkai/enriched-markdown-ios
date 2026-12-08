import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class AppendedTextFadeTests: XCTestCase {
    private static let ink = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
    private static let linkInk = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

    private static let theme = MarkdownTheme {
        Paragraph().foregroundStyle(Color(uiColor: ink))
        Link().foregroundStyle(Color(uiColor: linkInk)).underline()
    }

    private static let config: MarkdownStyleConfiguration = {
        let traits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .large)
        return MarkdownStyleConfiguration.resolve(layers: [.default, theme], traitCollection: traits)
    }()

    /// Enough paragraphs to fill more than a window and to fade more than a frame paints whole.
    private static let manyParagraphs = (1...40)
        .map { "Paragraph \($0) adds a sentence that wraps onto a second line here." }
        .joined(separator: "\n\n")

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

    func testASameLookingReplacementShowsAtOnceAndTheNextAdditionFades() {
        let expected = drawnInk(of: installedTextView(showing: "A *B*"), near: Self.ink)
        let textView = installedTextView(showing: "A", fades: true)

        show("A *B*", in: textView)
        show("A _B_", in: textView)
        let replaced = drawnInk(of: textView, near: Self.ink)
        show("A _B_ C", in: textView)
        let added = drawnInk(of: textView, near: Self.ink)

        XCTAssertEqual(replaced, expected, accuracy: expected * 0.005, "the replaced text did not show at once")
        XCTAssertEqual(added, expected, accuracy: expected * 0.02, "the next addition showed on its first frame")
    }

    func testALongAdditionIsHiddenWhereTheWindowShowsItAndWhereItScrollsIntoView() {
        let markdown = "Prefix\n\n" + Self.manyParagraphs
        let before = drawnInk(of: installedTextView(showing: "Prefix"), near: Self.ink)
        let expected = installedTextView(showing: markdown, inScrollView: true)
        let textView = installedTextView(showing: "Prefix", fades: true, inScrollView: true)

        show(markdown, in: textView)
        let first = drawnInk(of: textView, near: Self.ink)
        scrollToTheEnd(of: textView)
        scrollToTheEnd(of: expected)
        let scrolled = drawnInk(of: textView, near: Self.ink)
        advance(by: AppendedTextFade.duration, in: textView)
        let last = drawnInk(of: textView, near: Self.ink)
        let shown = drawnInk(of: expected, near: Self.ink)

        XCTAssertGreaterThan(textView.frame.height, 1_200, "the added text does not reach past the window")
        XCTAssertEqual(first, before, accuracy: before * 0.02, "added lines below the old height showed")
        XCTAssertEqual(scrolled, 0, "lines that scrolled into view showed")
        XCTAssertEqual(last, shown, accuracy: shown * 0.005)
    }

    func testAFadeThroughTheModifierEndsOnItsOwnFrames() throws {
        let (_, reference) = try hostedTextView(showing: "Prefix Tail", fades: false)
        let expected = drawnInk(of: reference, near: Self.ink)
        let (host, textView) = try hostedTextView(showing: "Prefix", fades: true)
        let before = drawnInk(of: textView, near: Self.ink)
        textView.appendedTextFade.now = { [unowned self] in time }

        host.rootView = hostedText("Prefix Tail", fades: true)
        runMainLoop { textView.attributedText.string == "Prefix Tail" }
        let first = drawnInk(of: textView, near: Self.ink)
        time += AppendedTextFade.duration
        runMainLoop { abs(drawnInk(of: textView, near: Self.ink) - expected) <= expected * 0.005 }

        XCTAssertEqual(first, before, accuracy: (expected - before) * 0.02, "added text showed on its first frame")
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
    private func installedTextView(
        showing markdown: String,
        fades: Bool = false,
        inScrollView: Bool = false
    ) -> MarkdownTextView {
        let textView = MarkdownTextView()
        textView.backgroundColor = .clear
        textView.styleConfig = Self.config
        textView.appendedTextFade.now = { [unowned self] in time }
        textView.fadesInAppendedText = fades
        textView.frame = CGRect(x: 0, y: 0, width: 320, height: 10)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.overrideUserInterfaceStyle = .light
        if inScrollView {
            let scrollView = UIScrollView(frame: window.bounds)
            scrollView.addSubview(textView)
            window.addSubview(scrollView)
        } else {
            window.addSubview(textView)
        }
        window.makeKeyAndVisible()
        windows.append(window)
        show(markdown, in: textView)
        return textView
    }

    private func hostedText(_ markdown: String, fades: Bool) -> AnyView {
        AnyView(EnrichedMarkdownText(markdown).markdownTheme(Self.theme).markdownFadesInAppendedText(fades))
    }

    /// An `EnrichedMarkdownText` in its own window, once it shows `markdown`.
    private func hostedTextView(
        showing markdown: String,
        fades: Bool
    ) throws -> (UIHostingController<AnyView>, MarkdownTextView) {
        let host = UIHostingController(rootView: hostedText(markdown, fades: fades))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        windows.append(window)
        host.view.layoutIfNeeded()
        let textView = try XCTUnwrap(host.view.firstSubview(of: MarkdownTextView.self))
        runMainLoop { textView.attributedText.string == markdown }
        return (host, textView)
    }

    /// Runs the main run loop until `condition` holds, for at most two seconds.
    private func runMainLoop(until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 2)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    private func show(_ markdown: String, in textView: MarkdownTextView) {
        textView.setMarkdownAttributedText(MarkdownRenderer.render(markdown, config: Self.config), markdown: markdown)
        let fit = textView.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
        textView.frame.size.height = fit.height
    }

    private func scrollToTheEnd(of textView: MarkdownTextView) {
        guard let scrollView = textView.superview as? UIScrollView else { return }
        scrollView.contentSize = textView.frame.size
        scrollView.contentOffset.y = textView.frame.maxY - scrollView.bounds.height
    }

    private func advance(by interval: CFTimeInterval, in textView: MarkdownTextView) {
        time += interval
        textView.appendedTextFade.paintFrame()
    }

    /// The opacity summed over the pixels drawn in `color`'s hue, as the text view's layers
    /// show it in its window after a display pass.
    private func drawnInk(of textView: MarkdownTextView, near color: UIColor) -> Double {
        textView.layoutIfNeeded()
        func display(_ layer: CALayer) {
            layer.displayIfNeeded()
            layer.sublayers?.forEach(display)
        }
        display(textView.layer)
        guard let window = textView.window else { return 0 }
        let area = textView.bounds.intersection(textView.convert(window.bounds, from: window))
        guard !area.isEmpty else { return 0 }
        let image = UIGraphicsImageRenderer(bounds: area).image { context in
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
