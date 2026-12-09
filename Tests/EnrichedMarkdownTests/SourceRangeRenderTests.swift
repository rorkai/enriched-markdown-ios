import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class SourceRangeRenderTests: XCTestCase {
    private let config = MarkdownStyleConfiguration.baseline()
    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    private static let fadeOptions: MarkdownParsingOptions = {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true
        return options
    }()

    private func render(
        _ markdown: String,
        options: MarkdownParsingOptions,
        layout: MarkdownCodeBlockLayout,
        withSourceRanges: Bool
    ) -> NSAttributedString {
        MarkdownRenderer.render(
            markdown,
            config: config,
            options: options,
            imageRequestHeaders: [:],
            plugins: [],
            codeBlockLayout: layout,
            withSourceRanges: withSourceRanges
        )
    }

    private func hasSourceRanges(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(MarkdownAttribute.sourceRange, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            found = value != nil
            stop.pointee = ObjCBool(found)
        }
        return found
    }

    /// Every selection of a short text, and for a longer one every selection between offsets four
    /// apart and the text's ends.
    private func selections(in length: Int) -> [NSRange] {
        let offsets = length <= 48 ? Array(0...length) : Array(stride(from: 0, through: length, by: 4)) + [length]
        return offsets.flatMap { start in
            offsets.filter { $0 > start }.map { NSRange(location: start, length: $0 - start) }
        }
    }

    func testCopiesMatchARenderWithSourceRangesForEverySelection() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "md4c-event-logs", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        let documents = cases.compactMap { $0["markdown"] as? String } + [
            "intro\n\n~~~\n  x\n~~~\n\nend", "\\# not a heading", "```\ncode\n```\n", "a &amp; **&copy;**",
            "# Title\n\nSome *styled* text with a [link](https://example.com) and `code`.\n\n- one\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |"
        ]
        var compared = 0
        var differences: [String] = []
        for document in documents {
            for layout in [MarkdownCodeBlockLayout.wrapping, .scrollable] {
                for options in [MarkdownParsingOptions.commonMark, Self.fadeOptions] {
                    let ranged = render(document, options: options, layout: layout, withSourceRanges: true)
                    let shown = render(document, options: options, layout: layout, withSourceRanges: false)
                    let sourceRanges = SourceRangeRender {
                        self.render(document, options: options, layout: layout, withSourceRanges: true)
                    }
                    XCTAssertFalse(hasSourceRanges(shown), document.debugDescription)
                    for selection in selections(in: ranged.length) {
                        let expected = MarkdownExtractor.markdown(
                            for: selection, in: ranged, sourceMarkdown: document, options: options
                        )
                        let copied = MarkdownExtractor.markdown(
                            for: selection, in: shown, sourceMarkdown: document, options: options, sourceRanges: sourceRanges
                        )
                        compared += 1
                        if copied != expected {
                            differences.append("\(document.debugDescription) \(layout) \(selection): \(String(describing: copied))")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(compared, 70_000)
        XCTAssertEqual(differences, [], "\(differences.count) of \(compared) copies differ")
    }

    func testTheViewShowsARenderWithoutSourceRangesAndCopiesFromOneRenderedOffTheMainThread() throws {
        let markdown = "# Title\n\nSome *styled* text with a [link](https://example.com).\n\n- one\n- two\n\n```\nlet x = 1\n```"
        let store = MarkdownRenderStore()
        let host = UIHostingController(
            rootView: EnrichedMarkdownText(markdown, renderStore: store).markdownRendersFirstFrameSynchronously()
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 380, height: 800))
        self.window = window
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        drainRenders(of: store)

        let textView = try XCTUnwrap(textView(in: host.view))
        let coordinator = try XCTUnwrap(textView.delegate as? MarkdownTextViewRepresentable.Coordinator)
        let sourceRanges = try XCTUnwrap(coordinator.source?.sourceRanges)
        let shown = textView.attributedText ?? NSAttributedString()
        XCTAssertFalse(hasSourceRanges(shown))
        XCTAssertTrue(sourceRanges.isRendered)
        XCTAssertTrue(hasSourceRanges(sourceRanges.text))

        for selection in selections(in: shown.length) where selection.length < shown.length {
            let copied = SelectionMenuItems.build(
                config: MarkdownSelectionMenu(),
                selectedRange: selection,
                attributedText: shown,
                source: coordinator.source
            ).first { $0.kind == .copyMarkdown }?.pasteboardString
            let expected = MarkdownExtractor.markdown(for: selection, in: sourceRanges.text, sourceMarkdown: markdown)
            XCTAssertEqual(copied, expected, "\(selection)")
        }
    }

    func testARenderScheduledBeforeTheCopyRenderStartsCancelsIt() throws {
        let store = MarkdownRenderStore()
        store.coordinator.followUpQueue.suspend()
        store.schedule(MarkdownRenderInputs(markdown: "first", config: config))
        store.coordinator.queue.sync {}
        drainMainQueue()
        let first = try XCTUnwrap(store.source?.sourceRanges)

        store.schedule(MarkdownRenderInputs(markdown: "second", config: config))
        store.coordinator.followUpQueue.resume()
        drainRenders(of: store)

        XCTAssertEqual(store.source?.markdown, "second")
        XCTAssertFalse(first.isRendered)
        XCTAssertEqual(store.source?.sourceRanges?.isRendered, true)
    }

    func testTheFirstFrameKeepsItsCopyRenderThroughTheScheduleThatFollows() throws {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "first", config: config)
        store.coordinator.followUpQueue.suspend()
        store.renderFirstFrameIfNeeded(inputs)
        store.schedule(inputs)
        store.coordinator.followUpQueue.resume()
        drainRenders(of: store)

        XCTAssertEqual(store.source?.sourceRanges?.isRendered, true)
    }

    func testAToggledTaskCopiesFromARenderOfTheToggledSource() throws {
        let store = MarkdownRenderStore()
        store.schedule(MarkdownRenderInputs(markdown: "- [ ] first\n- [ ] second", config: config))
        drainRenders(of: store)

        store.applyTaskListToggle(index: 1, checked: true, config: config)
        drainRenders(of: store)

        let source = try XCTUnwrap(store.source)
        let text = store.attributedText
        let ranged = MarkdownRenderer.render(source.markdown, config: config)
        XCTAssertEqual(source.markdown, "- [ ] first\n- [x] second")
        XCTAssertEqual(ranged.string, text.string)
        for selection in selections(in: text.length) {
            XCTAssertEqual(
                MarkdownExtractor.markdown(
                    for: selection, in: text, sourceMarkdown: source.markdown, sourceRanges: source.sourceRanges
                ),
                MarkdownExtractor.markdown(for: selection, in: ranged, sourceMarkdown: source.markdown),
                "\(selection)"
            )
        }
    }

    private func drainRenders(of store: MarkdownRenderStore) {
        store.coordinator.queue.sync {}
        drainMainQueue()
        store.coordinator.followUpQueue.sync {}
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    private func textView(in view: UIView) -> MarkdownTextView? {
        if let textView = view as? MarkdownTextView {
            return textView
        }
        return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }
}
