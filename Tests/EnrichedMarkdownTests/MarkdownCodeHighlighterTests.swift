import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

/// Colors every occurrence of `word`, green in light mode and orange in dark
/// mode, and adds one range past the end of the code.
private struct WordHighlighter: MarkdownCodeHighlighter {
    var word: String

    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [MarkdownCodeHighlight] {
        let color: UIColor = traitCollection.userInterfaceStyle == .dark ? .systemOrange : .systemGreen
        let text = code as NSString
        var highlights: [MarkdownCodeHighlight] = []
        var searchRange = NSRange(location: 0, length: text.length)
        while true {
            let found = text.range(of: word, range: searchRange)
            guard found.location != NSNotFound else { break }
            highlights.append(MarkdownCodeHighlight(range: found, color: color))
            searchRange = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
        }
        highlights.append(MarkdownCodeHighlight(range: NSRange(location: text.length - 1, length: 5), color: .systemRed))
        return highlights
    }
}

/// Returns `ranges` as they are, colored red.
private struct FixedHighlighter: MarkdownCodeHighlighter {
    var ranges: [NSRange]

    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [MarkdownCodeHighlight] {
        ranges.map { MarkdownCodeHighlight(range: $0, color: .systemRed) }
    }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int { lock.withLock { value } }

    func increment() {
        lock.withLock { value += 1 }
    }
}

private struct CountingHighlighter: MarkdownCodeHighlighter {
    let calls: CallCounter

    func highlights(
        in code: String,
        language: String,
        config: MarkdownStyleConfiguration,
        traitCollection: UITraitCollection
    ) -> [MarkdownCodeHighlight] {
        calls.increment()
        return []
    }

    static func == (lhs: CountingHighlighter, rhs: CountingHighlighter) -> Bool {
        lhs.calls === rhs.calls
    }
}

private struct ParentHarness: View {
    let label: Int
    let store: MarkdownRenderStore
    let highlighter: CountingHighlighter
    let rendersFirstFrameSynchronously: Bool

    var body: some View {
        VStack {
            Text("Update \(label)")
            EnrichedMarkdownText("```swift\nlet a = 1\n```", renderStore: store)
                .markdownCodeHighlighter(highlighter)
                .markdownRendersFirstFrameSynchronously(rendersFirstFrameSynchronously)
                // A new closure on every update, as a chat row passes, makes SwiftUI evaluate the view again.
                .onMarkdownLinkLongPress { _ in _ = label }
        }
    }
}

final class MarkdownCodeHighlighterTests: XCTestCase {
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

    func testConfigsResolvedForTraitsNoStyleReadsAreEqual() {
        func config(_ sizeClass: UIUserInterfaceSizeClass) -> MarkdownStyleConfiguration {
            MarkdownStyleConfiguration.resolve(layers: [.default], traitCollection: UITraitCollection(traitsFrom: [
                UITraitCollection(userInterfaceStyle: .dark),
                UITraitCollection(preferredContentSizeCategory: .large),
                UITraitCollection(horizontalSizeClass: sizeClass)
            ]))
        }

        XCTAssertEqual(config(.compact), config(.regular))
    }

    func testMalformedRangesAreDropped() {
        let config = MarkdownStyleConfiguration.baseline()
        let malformed = [
            NSRange(location: 0, length: -1),
            NSRange(location: -1, length: 2),
            NSRange(location: Int.max - 1, length: 5),
            NSRange(location: 2, length: Int.max)
        ]

        let rendered = MarkdownRenderer.render(
            "```swift\nlet a\n```\n\nAfter",
            config: config,
            codeHighlighter: FixedHighlighter(ranges: malformed)
        )

        XCTAssertEqual(color(of: "let a", in: rendered), config.codeBlock.foregroundColor)
        XCTAssertEqual(color(of: "After", in: rendered), config.paragraph.foregroundColor)
    }

    /// Coloring the first letter of each `ffi` in a proportional font split
    /// its ligature and drew the line about 32 points wider than the block
    /// measured, so its end could not be scrolled into view.
    func testColoringPartOfALigatureKeepsTheMeasuredWidth() throws {
        var config = MarkdownStyleConfiguration.baseline()
        config.codeBlock.font = try XCTUnwrap(UIFont(name: "HoeflerText-Regular", size: 30))
        let words = 20
        let code = Array(repeating: "ffi", count: words).joined(separator: " ")
        let firstLetters = (0..<words).map { NSRange(location: $0 * 4, length: 1) }

        let rendered = MarkdownRenderer.render(
            "```swift\n\(code)\n```",
            config: config,
            codeBlockLayout: .scrollable,
            codeHighlighter: FixedHighlighter(ranges: firstLetters)
        )

        let attachment = try XCTUnwrap(codeAttachments(in: rendered).first)
        XCTAssertEqual(runs(of: .systemRed, in: attachment.attributedCode), words)
        let drawnWidth = laidOutWidth(of: attachment.attributedCode)
        XCTAssertGreaterThanOrEqual(attachment.layout.codeSize.width, drawnWidth)
        XCTAssertLessThan(attachment.layout.codeSize.width, drawnWidth + 1)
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
        let store = MarkdownRenderStore()
        let root = host(
            VStack {
                EnrichedMarkdownText(markdown, renderStore: store)
                    .markdownCodeHighlighter(WordHighlighter(word: "var"))
            }
            .markdownCodeHighlighter(WordHighlighter(word: "let"))
        )
        let codeColor = MarkdownStyleConfiguration.baseline(traitCollection: root.traitCollection).codeBlock.foregroundColor

        drainRenders(of: store)
        root.layoutIfNeeded()
        let rendered = textView(in: root)?.attributedText ?? NSAttributedString()
        XCTAssertNotEqual(color(of: "var b", in: rendered), codeColor)
        XCTAssertEqual(color(of: "let a", in: rendered), codeColor)
    }

    @MainActor
    func testUnrelatedParentUpdatesDoNotRenderAgain() throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Trait overrides need iOS 17") }
        for synchronous in [false, true] {
            let store = MarkdownRenderStore()
            let calls = CallCounter()
            func harness(_ label: Int) -> ParentHarness {
                ParentHarness(
                    label: label,
                    store: store,
                    highlighter: CountingHighlighter(calls: calls),
                    rendersFirstFrameSynchronously: synchronous
                )
            }
            let controller = UIHostingController(rootView: harness(0))
            let root = host(controller)
            drainRenders(of: store)
            XCTAssertEqual(calls.count, 1, "first render, synchronous: \(synchronous)")

            var published = 0
            let cancellable = store.objectWillChange.sink { published += 1 }
            for label in 1...10 {
                // The current traits also change in traits no theme reads, such as the size class.
                controller.traitOverrides.horizontalSizeClass = label.isMultiple(of: 2) ? .compact : .regular
                controller.rootView = harness(label)
                root.layoutIfNeeded()
            }
            drainRenders(of: store)
            cancellable.cancel()

            XCTAssertEqual(published, 0, "renders after unrelated updates, synchronous: \(synchronous)")
            XCTAssertEqual(calls.count, 1, "highlighter calls, synchronous: \(synchronous)")
        }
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
        host(UIHostingController(rootView: view))
    }

    @MainActor
    private func host<Content: View>(_ host: UIHostingController<Content>) -> UIView {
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

    /// Returns once every render scheduled so far has landed.
    @MainActor
    private func drainRenders(of store: MarkdownRenderStore) {
        store.coordinator.queue.sync {}
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    private func color(of substring: String, in text: NSAttributedString, offset: Int = 0) -> UIColor? {
        let location = (text.string as NSString).range(of: substring).location
        guard location != NSNotFound else { return nil }
        return text.attribute(.foregroundColor, at: location + offset, effectiveRange: nil) as? UIColor
    }

    private func runs(of color: UIColor, in text: NSAttributedString) -> Int {
        var count = 0
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value as? UIColor == color { count += 1 }
        }
        return count
    }

    /// The widest line TextKit 2 lays out for `text`, the way the code
    /// block's content view draws it.
    private func laidOutWidth(of text: NSAttributedString) -> CGFloat {
        let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byClipping
        let layoutManager = NSTextLayoutManager()
        layoutManager.textContainer = container
        let contentStorage = NSTextContentStorage()
        contentStorage.addTextLayoutManager(layoutManager)
        contentStorage.attributedString = text
        var width: CGFloat = 0
        layoutManager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            for line in fragment.textLineFragments {
                width = max(width, line.typographicBounds.maxX)
            }
            return true
        }
        return width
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
