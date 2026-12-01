import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

/// Colors every occurrence of `word`, green in light mode and orange in dark
/// mode, and adds one range past the end of the code.
private struct WordHighlighter: CodeHighlighter {
    var word: String

    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [CodeHighlight] {
        let color: UIColor = traitCollection.userInterfaceStyle == .dark ? .systemOrange : .systemGreen
        let text = code as NSString
        var highlights: [CodeHighlight] = []
        var searchRange = NSRange(location: 0, length: text.length)
        while true {
            let found = text.range(of: word, range: searchRange)
            guard found.location != NSNotFound else { break }
            highlights.append(CodeHighlight(range: found, color: color))
            searchRange = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
        }
        highlights.append(CodeHighlight(range: NSRange(location: text.length - 1, length: 5), color: .systemRed))
        return highlights
    }
}

final class CodeHighlighterTests: XCTestCase {
    private let markdown = "Say let\n\n```swift\nlet a = 1\nvar b = 2\n```\n\n```\nlet plain\n```"

    func testHighlightsColorTheirRangesInBothLayouts() throws {
        let config = MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: UITraitCollection(userInterfaceStyle: .light))

        let wrapping = MarkdownRenderer.render(markdown, config: config, codeHighlighter: WordHighlighter(word: "let"))
        XCTAssertEqual(color(of: "let a", in: wrapping), .systemGreen)
        XCTAssertEqual(color(of: "var b", in: wrapping), config.codeBlock.foregroundColor)
        XCTAssertNotEqual(color(of: "let plain", in: wrapping), .systemGreen, "a block without a language stays plain")
        XCTAssertNotEqual(color(of: "Say let", in: wrapping, offset: 4), .systemGreen, "text outside code stays plain")

        let scrollable = MarkdownRenderer.render(
            markdown,
            config: config,
            codeBlockLayout: .scrollable,
            codeHighlighter: WordHighlighter(word: "let")
        )
        let code = try XCTUnwrap(codeAttachments(in: scrollable).first?.attributedCode)
        XCTAssertEqual(color(of: "let a", in: code), .systemGreen)
        XCTAssertEqual(color(of: "var b", in: code), config.codeBlock.foregroundColor)
    }

    func testHighlightsPastTheCodeAreDropped() {
        let config = MarkdownStyleConfiguration.baseline()

        let rendered = MarkdownRenderer.render("```swift\nlet a\n```\n\nAfter", config: config, codeHighlighter: WordHighlighter(word: "let"))

        XCTAssertEqual(color(of: "After", in: rendered), config.paragraph.foregroundColor)
    }

    func testHighlighterGetsTheTraitsTheConfigWasResolvedFor() {
        let dark = MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: UITraitCollection(userInterfaceStyle: .dark))

        let rendered = MarkdownRenderer.render(markdown, config: dark, codeHighlighter: WordHighlighter(word: "let"))

        XCTAssertEqual(color(of: "let a", in: rendered), .systemOrange)
    }

    func testConfigsResolvedForEqualTraitsAreEqual() {
        let traits = { UITraitCollection(traitsFrom: [.init(userInterfaceStyle: .dark), .init(preferredContentSizeCategory: .large)]) }

        XCTAssertEqual(
            MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: traits()),
            MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: traits())
        )
    }

    func testRenderInputsCompareHighlighters() {
        let config = MarkdownStyleConfiguration.baseline()
        func inputs(_ word: String) -> MarkdownRenderInputs {
            MarkdownRenderInputs(
                markdown: markdown,
                config: config,
                plugins: RenderPluginList(values: [CodeHighlightingPlugin(highlighter: WordHighlighter(word: word))])
            )
        }

        XCTAssertEqual(inputs("let"), inputs("let"))
        XCTAssertNotEqual(inputs("let"), inputs("var"), "a different highlighter has to schedule a re-render")
    }

    @MainActor
    func testInnermostModifierWins() {
        let root = host(
            VStack {
                EnrichedMarkdownText(markdown)
                    .markdownCodeHighlighter(WordHighlighter(word: "var"))
            }
            .markdownCodeHighlighter(WordHighlighter(word: "let"))
        )
        let codeColor = MarkdownStyleConfiguration.baseline(traitCollection: root.traitCollection).codeBlock.foregroundColor

        XCTAssertTrue(waitForText(in: root))
        let rendered = textView(in: root)?.attributedText ?? NSAttributedString()
        XCTAssertNotEqual(color(of: "var b", in: rendered), codeColor)
        XCTAssertEqual(color(of: "let a", in: rendered), codeColor)
    }

    // MARK: - Helpers

    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    @MainActor
    private func host<Content: View>(_ view: Content) -> UIView {
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 380, height: 800))
        self.window = window
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        return host.view
    }

    @MainActor
    private func textView(in view: UIView) -> MarkdownTextView? {
        if let textView = view as? MarkdownTextView {
            return textView
        }
        return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    @MainActor
    private func waitForText(in root: UIView) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while textView(in: root)?.attributedText?.length ?? 0 == 0, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return textView(in: root)?.attributedText?.length ?? 0 > 0
    }

    private func color(of substring: String, in text: NSAttributedString, offset: Int = 0) -> UIColor? {
        let location = (text.string as NSString).range(of: substring).location
        guard location != NSNotFound else { return nil }
        return text.attribute(.foregroundColor, at: location + offset, effectiveRange: nil) as? UIColor
    }

    private func codeAttachments(in text: NSAttributedString) -> [CodeBlockAttachment] {
        var attachments: [CodeBlockAttachment] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? CodeBlockAttachment {
                attachments.append(attachment)
            }
        }
        return attachments
    }
}
