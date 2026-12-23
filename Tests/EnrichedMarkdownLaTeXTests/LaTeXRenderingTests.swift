import CoreText
import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown
@testable import EnrichedMarkdownLaTeX

final class LaTeXRenderingTests: XCTestCase {
    private var config: MarkdownStyleConfiguration!

    private var effectiveParsingOptions: MarkdownParsingOptions {
        MarkdownRenderer.effectiveParsingOptions(.commonMark, plugins: [LaTeXRenderPlugin()])
    }

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    // MARK: - Helpers

    private func renderWithStub(
        _ markdown: String,
        accessibilityLabel: @escaping (String) -> String = LaTeXRenderPlugin.label(
            template: LaTeXRenderPlugin.defaultAccessibilityLabel
        ),
        typeset: @escaping MathRenderer.Typeset
    ) -> RenderedMarkdown {
        MarkdownRenderer.render(
            markdown,
            config: config,
            options: .commonMark,
            imageRequestHeaders: [:],
            plugins: [LaTeXRenderPlugin(typeset: typeset, accessibilityLabel: accessibilityLabel)]
        )
    }

    /// Copy as Markdown for the rendered selection matching `substring`,
    /// rendered with stub typesetting.
    private func copyMarkdown(
        selecting substring: String,
        in source: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> String? {
        let rendered = renderWithStub(source) { _, _, _, _ in self.stubResult() }
        let range = (rendered.text.string as NSString).range(of: substring)
        XCTAssertNotEqual(range.location, NSNotFound, "'\(substring)' not rendered", file: file, line: line)
        guard range.location != NSNotFound else { return nil }
        return MarkdownExtractor.markdown(
            for: range, in: rendered.text, sourceMap: rendered.sourceMap, sourceMarkdown: source, options: effectiveParsingOptions
        )
    }

    // MARK: - Real engine

    // Guards the Fonts resource wiring (a symlink in the monorepo): an
    // unregistered font would make CoreText fall back to a different face.
    func testKaTeXFontsRegisterFromBundle() {
        _ = RaTeXFontLoader.ensureLoaded()

        let font = CTFontCreateWithName("KaTeX_Main-Regular" as CFString, 12, nil)
        XCTAssertEqual(CTFontCopyPostScriptName(font) as String, "KaTeX_Main-Regular")
    }

    func testDisplayModeTypesetsTallerThanInline() {
        let inline = MathRenderer.raTeXTypeset(#"\frac{1}{2}"#, displayMode: false, fontSize: 17, color: .black)
        let display = MathRenderer.raTeXTypeset(#"\frac{1}{2}"#, displayMode: true, fontSize: 17, color: .black)

        guard let inline, let display else {
            return XCTFail("expected both modes to typeset")
        }
        XCTAssertGreaterThan(display.ascent + display.descent, inline.ascent + inline.descent)
    }

    func testInvalidLatexReturnsNil() {
        XCTAssertNil(MathRenderer.raTeXTypeset(#"\frac{1}{"#, displayMode: false, fontSize: 17, color: .black))
    }

    /// UIKit reports the components of this white as 1.0000001, which the
    /// engine refuses, so the formula showed as its source.
    func testFormulaInTheDarkLabelColorTypesets() {
        let config = MarkdownStyleConfiguration.resolve(
            layers: [.default, MarkdownTheme {
                MathBlock().foregroundStyle(Color(uiColor: .label))
                InlineMath().foregroundStyle(Color(uiColor: .label))
            }],
            traitCollection: UITraitCollection(userInterfaceStyle: .dark)
        )

        let rendered = MarkdownRenderer.renderLaTeX("a $x^2$ b\n\n$$\\frac{1}{2}$$", config: config)

        XCTAssertEqual(mathAttachments(in: rendered).count, 2, "rendered as '\(rendered.string)'")
    }

    /// The same components are another color in another color space, so a
    /// formula in the Display P3 color must not fill the caches for the sRGB
    /// one. A SwiftUI color keeps its color space in the `UIColor` made from it.
    func testColorsWithEqualComponentsInTwoColorSpacesDrawApart() throws {
        let displayP3 = UIColor(Color(.displayP3, red: 0.375, green: 1, blue: 0))
        let sRGB = UIColor(red: 0.375, green: 1, blue: 0, alpha: 1)
        XCTAssertEqual(displayP3.cgColor.components, sRGB.cgColor.components)

        let reds = try [displayP3, sRGB].map { color -> [CGFloat] in
            let result = try XCTUnwrap(
                MathRenderer.raTeXTypeset("y^7", displayMode: false, fontSize: 120, color: color)
            )
            return try [result.image, result.rasterize()].map { image in
                try XCTUnwrap(redOfMostOpaquePixel(in: XCTUnwrap(image)))
            }
        }

        for red in reds[0] { XCTAssertEqual(red, 0, accuracy: 0.02) }
        for red in reds[1] { XCTAssertGreaterThan(red, 0.3) }
    }

    /// The red component in sRGB of the pixel with the highest alpha, or `nil`
    /// for a blank image.
    private func redOfMostOpaquePixel(in image: UIImage) -> CGFloat? {
        guard let cgImage = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let (width, height) = (cgImage.width, cgImage.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let starts = stride(from: 0, to: pixels.count, by: 4)
        guard let start = starts.max(by: { pixels[$0 + 3] < pixels[$1 + 3] }), pixels[start + 3] > 0 else { return nil }
        return CGFloat(pixels[start]) / CGFloat(pixels[start + 3])
    }

    func testTypesetFormulaDrawsNonBlankImage() {
        guard let result = MathRenderer.raTeXTypeset("x^2", displayMode: false, fontSize: 17, color: .black) else {
            return XCTFail("expected typeset result")
        }
        XCTAssertGreaterThan(result.width, 0)
        XCTAssertGreaterThan(result.ascent, 0)

        let size = CGSize(width: ceil(result.width), height: ceil(result.ascent + result.descent))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            result.draw(context.cgContext)
        }

        XCTAssertFalse(isBlank(image))
    }

    /// Streaming re-renders the document per token; the same formula must
    /// not be redrawn each time.
    func testRepeatedRendersShareOneRaster() {
        let config = MarkdownStyleConfiguration.baseline()
        let first = mathAttachments(in: MarkdownRenderer.renderLaTeX("$x^2$", config: config))
        let second = mathAttachments(in: MarkdownRenderer.renderLaTeX("$x^2$", config: config))
        guard let firstImage = first.first?.formulaImage, let secondImage = second.first?.formulaImage else {
            return XCTFail("expected rasterized formulas")
        }
        XCTAssertTrue(firstImage === secondImage)
    }

    func testDifferentFontSizesDoNotShareARaster() {
        let config = MarkdownStyleConfiguration.baseline()
        let body = mathAttachments(in: MarkdownRenderer.renderLaTeX("$x^2$", config: config))
        let heading = mathAttachments(in: MarkdownRenderer.renderLaTeX("# $x^2$", config: config))
        guard let bodyImage = body.first?.formulaImage, let headingImage = heading.first?.formulaImage else {
            return XCTFail("expected rasterized formulas")
        }
        XCTAssertFalse(bodyImage === headingImage)
        XCTAssertNotEqual(bodyImage.size, headingImage.size)
    }

    func testStubbedTypesetNeverSharesARaster() {
        let first = renderWithStub("$x^2$") { _, _, _, _ in self.stubResult() }
        let second = renderWithStub("$x^2$") { _, _, _, _ in self.stubResult() }
        guard let firstImage = mathAttachments(in: first.text).first?.formulaImage,
              let secondImage = mathAttachments(in: second.text).first?.formulaImage else {
            return XCTFail("expected rasterized formulas")
        }
        XCTAssertFalse(firstImage === secondImage)
    }

    func testRenderLaTeXProducesMathAttachmentWithoutFlagSetup() {
        let rendered = MarkdownRenderer.renderLaTeX("inline $x^2$ math", config: config)

        XCTAssertEqual(mathAttachments(in: rendered).count, 1)
        XCTAssertFalse(rendered.string.contains("$"))
    }

    // MARK: - Accessibility

    func testAccessibilityLabelTemplateReachesTheVoiceOverElement() {
        let label = LaTeXRenderPlugin.label(template: "Formel: {speech} ({latex})")
        let rendered = renderWithStub("$x^2$", accessibilityLabel: label) { _, _, _, _ in self.stubResult() }

        XCTAssertEqual(MarkdownAccessibilityElementBuilder.specs(for: rendered.text).first?.label, "Formel: x squared (x^2)")
    }

    func testAccessibilityLabelClosureReceivesTheSource() {
        let rendered = renderWithStub(
            "$x^2$",
            accessibilityLabel: { "custom " + $0 },
            typeset: { _, _, _, _ in self.stubResult() }
        )

        XCTAssertEqual(MarkdownAccessibilityElementBuilder.specs(for: rendered.text).first?.label, "custom x^2")
    }

    // MARK: - Renderer behavior (stubbed typesetting)

    func testInlineAttachmentMetricsAndDelimiters() {
        var typesetFontSize: CGFloat?
        let rendered = renderWithStub("before $x^2$ after") { _, _, fontSize, _ in
            typesetFontSize = fontSize
            return self.stubResult()
        }

        let attachments = mathAttachments(in: rendered.text)
        XCTAssertEqual(attachments.count, 1)
        guard let math = attachments.first else { return }

        XCTAssertEqual(math.latex, "x^2")
        XCTAssertFalse(math.isDisplay)
        XCTAssertFalse(math.isBlock)
        XCTAssertEqual(math.accessibilityLabel, "Math: x squared")
        XCTAssertEqual(math.markdownText(), "$x^2$")

        let expectedFontSize = (config.paragraph.font ?? UIFont.preferredFont(forTextStyle: .body)).pointSize
        XCTAssertEqual(typesetFontSize, expectedFontSize)

        let bounds = math.attachmentBounds(
            for: nil,
            proposedLineFragment: CGRect(x: 0, y: 0, width: 300, height: 20),
            glyphPosition: .zero,
            characterIndex: 0
        )
        XCTAssertEqual(bounds, CGRect(x: 0, y: -4, width: 40, height: 16))
    }

    func testRootLevelDisplayMathIsBlock() {
        let rendered = renderWithStub("before\n\n$$E=mc^2$$\n\nafter") { _, _, _, _ in self.stubResult() }

        let attachments = mathAttachments(in: rendered.text)
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments.first?.isDisplay, true)
        XCTAssertEqual(attachments.first?.isBlock, true)
        XCTAssertEqual(attachments.first?.markdownText(), "$$E=mc^2$$")
    }

    func testDisplayMathInsideParagraphStaysInline() {
        let rendered = renderWithStub("before $$x$$ after") { _, _, _, _ in self.stubResult() }

        let attachments = mathAttachments(in: rendered.text)
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments.first?.isDisplay, true)
        XCTAssertEqual(attachments.first?.isBlock, false)
        XCTAssertTrue(rendered.text.string.contains("before \u{FFFC} after"))
    }

    func testTypesetFailureFallsBackToDelimitedSource() {
        let rendered = renderWithStub("$x^2$") { _, _, _, _ in nil }

        XCTAssertTrue(mathAttachments(in: rendered.text).isEmpty)
        XCTAssertTrue(rendered.text.string.contains("$x^2$"))
    }

    // The core flattens breaks inside math spans to spaces, which TeX treats
    // the same as newlines; both lines must reach the typesetter.
    func testMultiLineDisplayMathKeepsAllContent() {
        var receivedLatex: String?
        _ = renderWithStub("$$\na + b\nc + d\n$$") { latex, _, _, _ in
            receivedLatex = latex
            return self.stubResult()
        }

        XCTAssertTrue(receivedLatex?.contains("a + b") ?? false)
        XCTAssertTrue(receivedLatex?.contains("c + d") ?? false)
    }

    // MARK: - Copy as Markdown integration

    func testPartialSelectionWithInlineMathCopiesVerbatim() {
        XCTAssertEqual(
            copyMarkdown(selecting: "before \u{FFFC} and", in: "before $x^2$ and more text after"),
            "before $x^2$ and"
        )
    }

    func testPartialSelectionKeepsMultiLineDisplayMathVerbatim() {
        let source = "before\n\n$$\na + b\nc + d\n$$\n\nafter"
        let rendered = renderWithStub(source) { _, _, _, _ in self.stubResult() }

        let afterLocation = (rendered.text.string as NSString).range(of: "after").location
        let copied = MarkdownExtractor.markdown(
            for: NSRange(location: 0, length: afterLocation),
            in: rendered.text,
            sourceMap: rendered.sourceMap,
            sourceMarkdown: source,
            options: effectiveParsingOptions
        )
        XCTAssertEqual(copied, "before\n\n$$\na + b\nc + d\n$$")
    }

    func testMathAtSelectionEdgeInsideEmphasisKeepsMarkers() {
        XCTAssertEqual(copyMarkdown(selecting: "\u{FFFC}", in: "**$x^2$** after"), "**$x^2$**")
    }

    func testExtractionRoundTripsMathAttachments() {
        let inline = renderWithStub("before $x^2$ after") { _, _, _, _ in self.stubResult() }
        XCTAssertEqual(
            MarkdownExtractor.extractMarkdown(
                from: inline.text,
                sourceMap: inline.sourceMap,
                in: NSRange(location: 0, length: inline.text.length)
            )?.trimmingCharacters(in: .whitespacesAndNewlines),
            "before $x^2$ after"
        )

        let block = renderWithStub("before\n\n$$E=mc^2$$\n\nafter") { _, _, _, _ in self.stubResult() }
        XCTAssertEqual(
            MarkdownExtractor.extractMarkdown(
                from: block.text,
                sourceMap: block.sourceMap,
                in: NSRange(location: 0, length: block.text.length)
            )?.trimmingCharacters(in: .whitespacesAndNewlines),
            "before\n\n$$E=mc^2$$\n\nafter"
        )
    }
}
