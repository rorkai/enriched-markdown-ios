import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class AppendedTextFadeTests: XCTestCase {
    private func text(_ string: String) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: UIFont.systemFont(ofSize: 17),
            .foregroundColor: UIColor.black
        ])
    }

    func testTheFirstTextShowsAtOnce() {
        XCTAssertNil(AppendedTextFade.appendedLocation(from: text(""), to: text("Hello")))
    }

    func testAddedTextFadesFromTheOldEnd() {
        XCTAssertEqual(AppendedTextFade.appendedLocation(from: text("Hello"), to: text("Hello world")), 5)
    }

    func testRestyledTextFadesOnlyAsMuchAsTheDocumentGrew() {
        XCTAssertEqual(AppendedTextFade.appendedLocation(from: text("**Days"), to: text("Days kept")), 6)
    }

    func testTextThatDoesNotGrowShowsAtOnce() {
        XCTAssertNil(AppendedTextFade.appendedLocation(from: text("Hello"), to: text("Hallo")))
        XCTAssertNil(AppendedTextFade.appendedLocation(from: text("Hello world"), to: text("Hello")))
    }

    func testAddedTextIsTransparentWhenItFirstShows() throws {
        let textView = MarkdownTextView()
        textView.fadesInAppendedText = true
        textView.setMarkdownAttributedText(text("Hello"))
        textView.setMarkdownAttributedText(text("Hello world"))

        XCTAssertNil(try renderedAlpha(in: textView, at: 2))
        XCTAssertEqual(try XCTUnwrap(renderedAlpha(in: textView, at: 7)), 0, accuracy: 0.01)
    }

    func testTextShowsAtOnceWithoutTheModifier() throws {
        let textView = MarkdownTextView()
        textView.setMarkdownAttributedText(text("Hello"))
        textView.setMarkdownAttributedText(text("Hello world"))

        XCTAssertNil(try renderedAlpha(in: textView, at: 7))
    }

    func testTurningTheFadeOffShowsFadingTextAtOnce() throws {
        let textView = MarkdownTextView()
        textView.fadesInAppendedText = true
        textView.setMarkdownAttributedText(text("Hello"))
        textView.setMarkdownAttributedText(text("Hello world"))

        textView.fadesInAppendedText = false

        XCTAssertNil(try renderedAlpha(in: textView, at: 7))
    }

    /// The opacity of the color that the layout manager draws the character at `offset` in,
    /// or nil when it draws the text's own color.
    private func renderedAlpha(in textView: MarkdownTextView, at offset: Int) throws -> CGFloat? {
        let layoutManager = try XCTUnwrap(textView.textLayoutManager)
        let documentStart = layoutManager.documentRange.location
        let location = try XCTUnwrap(layoutManager.location(documentStart, offsetBy: offset))
        let character = try XCTUnwrap(NSTextRange(
            location: location,
            end: layoutManager.location(location, offsetBy: 1)
        ))
        var alpha: CGFloat?
        layoutManager.enumerateRenderingAttributes(from: documentStart, reverse: false) { _, attributes, range in
            guard range.intersects(character) else { return true }
            alpha = (attributes[.foregroundColor] as? UIColor)?.cgColor.alpha
            return false
        }
        return alpha
    }
}
