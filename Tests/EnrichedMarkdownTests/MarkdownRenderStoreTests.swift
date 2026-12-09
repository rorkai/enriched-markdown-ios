import Combine
import SwiftUI
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class MarkdownRenderStoreTests: XCTestCase {
    private var config: MarkdownStyleConfiguration!
    private var window: UIWindow?

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    func testScheduleOfRenderedInputsKeepsResult() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "**hello**", config: config)
        render(store, inputs)
        let rendered = store.attributedText

        assertNoChange(in: store) {
            store.schedule(inputs)
        }

        XCTAssertIdentical(store.attributedText, rendered)
    }

    func testScheduleOfRenderedInputsDropsRenderItSupersedes() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "first", config: config)
        render(store, inputs)
        var restyled = inputs
        restyled.config.paragraph.foregroundColor = .systemRed

        assertNoChange(in: store) {
            store.schedule(restyled)
            store.schedule(inputs)
        }

        XCTAssertEqual(store.source?.markdown, "first")
    }

    func testScheduleBackToRenderedMarkdownRendersItAgain() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "- [ ] first", config: config)
        render(store, inputs)

        store.schedule(MarkdownRenderInputs(markdown: "- [ ] second", config: config))
        render(store, inputs)
        store.applyTaskListToggle(index: 0, checked: true, config: config)

        XCTAssertEqual(store.source?.markdown, "- [x] first")
    }

    func testToggleKeepsTheStyleOfTheRenderItDrops() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "- [ ] first\n- [ ] second", config: config)
        render(store, inputs)
        var restyled = inputs
        restyled.config.list.foregroundColor = .systemRed

        store.schedule(restyled)
        store.applyTaskListToggle(index: 1, checked: true, config: restyled.config)
        drainRenders(of: store)

        XCTAssertEqual(store.source?.markdown, "- [ ] first\n- [x] second")
        let text = store.attributedText.string as NSString
        let color = store.attributedText.attribute(
            .foregroundColor,
            at: text.range(of: "first").location,
            effectiveRange: nil
        ) as? UIColor
        XCTAssertEqual(color, .systemRed)
    }

    func testATaskTappedWhileARenderIsPendingCopiesTheShownMarkdown() {
        let store = MarkdownRenderStore()
        let shown = "\\# heading\n\n- [ ] task"
        render(store, MarkdownRenderInputs(markdown: shown, config: config))
        store.coordinator.blockAsyncRender = true
        store.schedule(MarkdownRenderInputs(markdown: shown + "\n\nmore", config: config))

        store.applyTaskListToggle(index: 0, checked: true, config: config)

        let text = store.attributedText
        func copy(_ range: NSRange) -> String? {
            SelectionMenuItems.build(
                config: MarkdownSelectionMenu(),
                selectedRange: range,
                attributedText: text,
                source: store.source
            ).first { $0.kind == .copyMarkdown }?.pasteboardString
        }
        XCTAssertEqual(copy(NSRange(location: 0, length: text.length)), "\\# heading\n\n- [x] task")
        XCTAssertEqual(copy((text.string as NSString).range(of: "# heading")), "\\# heading")
    }

    func testATaskTappedWhileATaskIsInsertedAboveLeavesBothAsTheNewMarkdownHasThem() {
        let store = MarkdownRenderStore()
        render(store, MarkdownRenderInputs(markdown: "- [ ] milk", config: config))
        store.schedule(MarkdownRenderInputs(markdown: "- [ ] call Sam\n- [ ] milk", config: config))

        store.applyTaskListToggle(index: 0, checked: true, config: config)
        XCTAssertEqual(store.source?.markdown, "- [x] milk")
        XCTAssertEqual(taskStates(in: store), [true])
        drainRenders(of: store)

        XCTAssertEqual(store.source?.markdown, "- [ ] call Sam\n- [ ] milk")
        XCTAssertEqual(taskStates(in: store), [false, false])
    }

    func testATaskTappedBelowACodeSampleLeavesTheSampleAlone() {
        let store = MarkdownRenderStore()
        let sample = "```\n- [ ] example\n```\n\n"
        render(store, MarkdownRenderInputs(markdown: sample + "- [ ] A", config: config))
        store.schedule(MarkdownRenderInputs(markdown: sample + "- [ ] B", config: config))

        store.applyTaskListToggle(index: 0, checked: true, config: config)
        XCTAssertEqual(store.source?.markdown, sample + "- [x] A")
        drainRenders(of: store)

        XCTAssertEqual(store.source?.markdown, sample + "- [ ] B")
        XCTAssertEqual(taskStates(in: store), [false])
    }

    func testATaskTappedAfterTheCallerResendsTheListChangesOnlyThatTask() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "- [ ] A\n- [ ] B", config: config)
        render(store, inputs)
        store.applyTaskListToggle(index: 0, checked: true, config: config)
        store.schedule(MarkdownRenderInputs(markdown: "other", config: config))
        var restyled = inputs
        restyled.config.list.foregroundColor = .systemRed
        store.schedule(restyled)

        store.applyTaskListToggle(index: 1, checked: true, config: config)
        drainRenders(of: store)

        XCTAssertEqual(store.source?.markdown, "- [ ] A\n- [x] B")
        XCTAssertEqual(taskStates(in: store), [false, true])
    }

    func testBlankMarkdownAfterATapDuringARestyleStaysBlank() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "- [ ] A", config: config)
        render(store, inputs)
        var restyled = inputs
        restyled.config.list.foregroundColor = .systemRed
        store.schedule(restyled)
        store.applyTaskListToggle(index: 0, checked: true, config: restyled.config)

        store.schedule(MarkdownRenderInputs(markdown: "", config: config))
        drainRenders(of: store)

        XCTAssertEqual(store.attributedText.length, 0)
        XCTAssertNil(store.source)
    }

    func testMarkdownThatDiffersOnlyInCanonicallyEqualBytesRendersAsTheCallerWroteIt() {
        let store = MarkdownRenderStore()
        let varia = String(repeating: "\u{1FEF}", count: 3)
        let greek = "- [ ] task\n\n\(varia)\ncode\n\(varia)"
        let fenced = "- [ ] task\n\n```\ncode\n```"
        XCTAssertEqual(greek, fenced)
        render(store, MarkdownRenderInputs(markdown: greek, config: config))
        let inputs = MarkdownRenderInputs(markdown: fenced, config: config)

        store.schedule(inputs)
        store.applyTaskListToggle(index: 0, checked: true, config: config)
        store.schedule(inputs)
        drainRenders(of: store)

        XCTAssertEqual(store.source.map { Array($0.markdown.utf8) }, Array(fenced.utf8))
        XCTAssertEqual(taskStates(in: store), [false])
        XCTAssertFalse(store.attributedText.string.unicodeScalars.contains("\u{1FEF}"))
    }

    func testFirstFrameRendersInPlaceAndSkipsTheScheduleThatFollows() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "**hello**", config: config)

        store.renderFirstFrameIfNeeded(inputs)

        XCTAssertEqual(store.attributedText.string, "hello")
        XCTAssertEqual(store.source?.markdown, "**hello**")
        let rendered = store.attributedText
        assertNoChange(in: store) {
            store.renderFirstFrameIfNeeded(inputs)
            store.schedule(inputs)
        }
        XCTAssertIdentical(store.attributedText, rendered)
    }

    func testModifierRendersInTheFirstBodyPass() {
        let plain = host(EnrichedMarkdownText("**hello**"))
        XCTAssertEqual(textView(in: plain)?.attributedText.string, "", "without the modifier the first pass is empty")

        let store = MarkdownRenderStore()
        let synchronous = host(
            EnrichedMarkdownText("**hello**", renderStore: store)
                .markdownRendersFirstFrameSynchronously()
        )

        XCTAssertEqual(textView(in: synchronous)?.attributedText.string, "hello")
        let rendered = store.attributedText
        assertNoChange(in: store) {}
        XCTAssertIdentical(store.attributedText, rendered)
    }

    /// The store used to render streamed code without the text it shows, so the code block
    /// shaped every line again.
    func testAStreamedRenderShapesOnlyTheNewLinesOfACodeBlock() {
        let store = MarkdownRenderStore()
        let lines = (0..<20).map { "let value\($0) = \($0)" }
        var inputs = MarkdownRenderInputs(markdown: "```\n" + lines.joined(separator: "\n") + "\n```", config: config)
        inputs.codeBlockLayout = .scrollable
        render(store, inputs)
        inputs.markdown = "```\n" + (lines + ["let more = 1"]).joined(separator: "\n") + "\n```"
        render(store, inputs)

        XCTAssertEqual(CodeBlockAttachment.lines(in: store.attributedText).first?.shapedLineCount, 1)
    }

    // MARK: - Helpers

    private func render(_ store: MarkdownRenderStore, _ inputs: MarkdownRenderInputs) {
        var published = 0
        let cancellable = store.objectWillChange.sink { published += 1 }
        store.schedule(inputs)
        drainRenders(of: store)
        cancellable.cancel()
        XCTAssertEqual(published, 1, "render applied")
    }

    /// Whether each task in the store's text is checked, in task index order.
    private func taskStates(in store: MarkdownRenderStore) -> [Bool] {
        let text = store.attributedText
        var states: [Int: Bool] = [:]
        text.enumerateAttribute(MarkdownAttribute.taskListIndex, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let index = MarkdownAttributeValue.intValue(from: value), states[index] == nil,
                  let checked = text.attribute(MarkdownAttribute.taskListItem, at: range.location, effectiveRange: nil)
            else { return }
            states[index] = MarkdownAttributeValue.boolValue(from: checked)
        }
        return states.keys.sorted().compactMap { states[$0] }
    }

    /// Fails if `body` makes the store publish, now or once every render it
    /// started has landed.
    private func assertNoChange(in store: MarkdownRenderStore, _ body: () -> Void) {
        var published = 0
        let cancellable = store.objectWillChange.sink { published += 1 }
        body()
        drainRenders(of: store)
        cancellable.cancel()
        XCTAssertEqual(published, 0, "store published")
    }

    /// Returns once every render scheduled so far has landed. A render posts
    /// its result to the main queue before its block on the render queue
    /// ends, so the result runs ahead of the block queued here.
    private func drainRenders(of store: MarkdownRenderStore) {
        store.coordinator.queue.sync {}
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    private func host<Content: View>(_ view: Content) -> UIView {
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 380, height: 800))
        self.window = window
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        return host.view
    }

    private func textView(in view: UIView) -> MarkdownTextView? {
        if let textView = view as? MarkdownTextView {
            return textView
        }
        return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }
}
