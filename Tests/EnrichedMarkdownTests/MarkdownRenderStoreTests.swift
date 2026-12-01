import Combine
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class MarkdownRenderStoreTests: XCTestCase {
    private var config: MarkdownStyleConfiguration!

    override func setUp() {
        super.setUp()
        config = MarkdownStyleConfiguration.baseline()
    }

    func testScheduleOfRenderedInputsKeepsResult() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "**hello**", config: config)
        renderSynchronously(store, inputs)
        let rendered = store.attributedText

        assertNoChange(in: store) {
            store.schedule(inputs)
        }

        XCTAssertIdentical(store.attributedText, rendered)
    }

    func testScheduleOfRenderedInputsDropsRenderItSupersedes() {
        let store = MarkdownRenderStore()
        let inputs = MarkdownRenderInputs(markdown: "first", config: config)
        renderSynchronously(store, inputs)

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
        renderSynchronously(store, inputs)

        store.schedule(MarkdownRenderInputs(markdown: "- [ ] second", config: config))
        renderSynchronously(store, inputs)
        store.applyTaskListToggle(index: 0, checked: true, config: config)

        XCTAssertEqual(store.source?.markdown, "- [x] first")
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

    // MARK: - Helpers

    private func renderSynchronously(_ store: MarkdownRenderStore, _ inputs: MarkdownRenderInputs) {
        let rendered = expectation(description: "render applied")
        let cancellable = store.objectWillChange.sink { rendered.fulfill() }
        store.schedule(inputs)
        wait(for: [rendered], timeout: 2)
        cancellable.cancel()
    }

    /// Fails if `body` makes the store publish, now or once a render it
    /// started would have landed.
    private func assertNoChange(in store: MarkdownRenderStore, _ body: () -> Void) {
        let changed = expectation(description: "store published")
        changed.isInverted = true
        let cancellable = store.objectWillChange.sink { changed.fulfill() }
        body()
        wait(for: [changed], timeout: 0.2)
        cancellable.cancel()
    }
}
