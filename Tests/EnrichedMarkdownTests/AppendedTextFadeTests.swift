import SwiftUI
import UIKit
import XCTest
@testable import EnrichedMarkdown

@MainActor
final class AppendedTextFadeTests: XCTestCase {
    private static let ink = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
    private static let linkInk = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
    private static let codeInk = UIColor(red: 0, green: 1, blue: 0, alpha: 1)

    private static let theme = MarkdownTheme {
        Paragraph().foregroundStyle(Color(uiColor: ink))
        Link().foregroundStyle(Color(uiColor: linkInk)).underline()
        CodeBlock().foregroundStyle(Color(uiColor: codeInk)).backgroundStyle(Color(white: 0.5))
        Table().foregroundStyle(Color(uiColor: linkInk)).headerForegroundStyle(Color(uiColor: linkInk))
    }

    private static let config: MarkdownStyleConfiguration = {
        let traits = ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .large)
        return MarkdownStyleConfiguration.resolve(layers: [.default, theme], traitCollection: traits)
    }()

    /// The options that the view parses with while it fades appended text.
    private static let options: MarkdownParsingOptions = {
        var options = MarkdownParsingOptions.commonMark
        options.sourceSpans = true
        return options
    }()

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows.removeAll()
        super.tearDown()
    }

    // MARK: - What a render adds

    private static func render(
        _ markdown: String,
        options: MarkdownParsingOptions = AppendedTextFadeTests.options,
        config: MarkdownStyleConfiguration = AppendedTextFadeTests.config,
        writingDirection: MarkdownWritingDirection = .firstStrong
    ) -> RenderedMarkdown {
        MarkdownRenderer.render(
            markdown,
            config: config,
            options: options,
            imageRequestHeaders: [:],
            plugins: [],
            writingDirection: writingDirection
        )
    }

    /// Where each fade that began in `previous` starts once `next` renders, followed by where the
    /// text that `next` adds starts.
    private func starts(
        _ previous: String,
        _ next: String,
        fades: [(start: Int, sourceStart: Int)] = [],
        options: MarkdownParsingOptions = AppendedTextFadeTests.options
    ) -> [Int] {
        let previousText = Self.render(previous, options: options).text
        let nextRender = Self.render(next, options: options)
        return AppendedTextFade.starts(
            of: fades + [(previousText.length, previous.utf8.count)],
            from: previousText,
            to: nextRender.text,
            sourceMap: nextRender.sourceMap
        ).map(\.start)
    }

    func testAddedTextStartsAtTheOldEnd() {
        XCTAssertEqual(starts("Hello", "Hello world"), [5])
    }

    func testTextThatDoesNotGrowAddsNothing() {
        XCTAssertEqual(starts("Hello", "Hello"), [5])
    }

    func testRestyledTextAddsOnlyTheNewWords() {
        XCTAssertEqual(starts("**Days", "**Days** kept"), [4])
    }

    func testAReparseLeavesShownLettersOutOfTheAddition() {
        XCTAssertEqual(starts("Prefix _word_", "Prefix _word_s", fades: [(7, 7)]), [7, 13])
    }

    func testAFadeKeepsItsLettersThroughAReparse() {
        XCTAssertEqual(starts("Start **bold", "Start **bold** next", fades: [(10, 10)]), [8, 10])
    }

    func testCompletingAnEscapeAddsOnlyTheEscapedCharacter() {
        var options = Self.options
        options.admonitions = true
        let previous = "[r]\n\n> [!NOTE]\n> \\"
        XCTAssertEqual(starts(previous, previous + "#\n\n[r]: /url", options: options), [7])
    }

    func testClosingALinkAddsOnlyTheWordsAfterIt() {
        let link = "See [the guide](https://example.org/guide"
        XCTAssertEqual(starts(link, link + ") for guidance."), [13])
        XCTAssertEqual(starts("Look ![alt](https://example.org/a.png", "Look ![alt](https://example.org/a.png) here"), [6])
    }

    func testEscapesAndEntitiesInARestyledRunKeepTheirLettersShown() {
        XCTAssertEqual(starts("**a \\* b", "**a \\* bc**"), [5])
        XCTAssertEqual(starts("**a &amp; b", "**a &amp; bc**"), [4])
    }

    func testARestyleFarBeforeTheEndKeepsItsTextShown() {
        let long = String(repeating: "a", count: 3_000)
        XCTAssertEqual(starts("*" + long, "*" + long + "* more"), [3_000])
    }

    func testAnAdditionStartsAtTheStartOfACharacter() {
        XCTAssertEqual(starts("*A", "*A*😀"), [1])
    }

    func testAnAdditionThatExtendsAShownCharacterStartsAfterIt() {
        XCTAssertEqual(starts("Like 👍", "Like 👍🏽 more"), [9])
        XCTAssertEqual(starts("Flag 🇺", "Flag 🇺🇸"), [9])
    }

    func testAnAdditionInsideARestyledRunStartsAtItsCharacter() {
        XCTAssertEqual(starts("**é😀x", "**é😀xy**"), [4])
    }

    func testClosingALinkBeforePunctuationAddsOnlyThePunctuation() {
        XCTAssertEqual(starts("See [go](https://example.org", "See [go](https://example.org)."), [6])
    }

    func testALateReferenceDefinitionKeepsTheBlocksAfterItShown() {
        let list = "[r]\n\n- ```\n  one\n  two\n  ```\n"
        let listText = MarkdownRenderer.render(list + "\n[r]: /url", config: Self.config, options: Self.options).string as NSString
        XCTAssertGreaterThanOrEqual(starts(list, list + "\n[r]: /url")[0], NSMaxRange(listText.range(of: "two")))

        let image = "[r]\n\n![](pic.png)\n"
        let imageText = MarkdownRenderer.render(image + "\n[r]: /url", config: Self.config, options: Self.options).string as NSString
        XCTAssertGreaterThan(starts(image, image + "\n[r]: /url")[0], imageText.range(of: "\u{FFFC}").location)
    }

    func testClosingAFenceKeepsItsLastLineShown() {
        let fence = "[r]\n\n```\nold"
        let next = fence + "\n```\n\n[r]: /url"
        let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
        XCTAssertGreaterThanOrEqual(starts(fence, next)[0], NSMaxRange(text.range(of: "old")))
    }

    func testTextTheParserRewritesKeepsItsShownLetters() {
        XCTAssertEqual(starts("`a\r\nb", "`a\r\nbc`"), [3])
        XCTAssertEqual(starts("**a &amp;&", "**a &amp;&b**"), [3])
    }

    func testAFadeAtTheFirstChangedCharacterFollowsItsText() {
        XCTAssertEqual(starts("Prefix _word_", "Prefix _word_s", fades: [(7, 8)]), [8, 13])
    }

    func testNewTextThatRepeatsShownCharactersStillFades() {
        XCTAssertEqual(starts("See [](url", "See [](url)[raw]"), [4])
    }

    func testAnImageBelongsToTheMarkdownWhereItStarts() {
        XCTAssertEqual(starts("[p]: /pic.png\n\nHello", "[p]: /pic.png\n\nHello world ![][p]"), [5])

        let image = "[r]\n\n![](a&b.png)\n"
        let text = MarkdownRenderer.render(image + "\n[r]: /url", config: Self.config, options: Self.options).string as NSString
        XCTAssertGreaterThan(starts(image, image + "\n[r]: /url")[0], text.range(of: "\u{FFFC}").location)
    }

    func testALateReferenceDefinitionKeepsARuleAndAnEmptyTableShown() {
        for block in ["---", "| |\r\n|-|\r\n| |"] {
            let previous = "[r]\r\n\r\n" + block
            let next = previous + "\r\n\r\n[r]: /url"
            let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
            XCTAssertGreaterThan(starts(previous, next)[0], text.range(of: "\u{FFFC}").location, block)
        }
    }

    func testEachEmptyTableFadesFromWhereItOpens() {
        let table = "| |\n|-|\n| |"
        let next = table + "\n\n" + table
        let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
        let start = starts(table, next)[0]
        XCTAssertGreaterThan(start, text.range(of: "\u{FFFC}").location)
        XCTAssertLessThanOrEqual(start, text.range(of: "\u{FFFC}", options: .backwards).location)
    }

    func testATableStaysShownWhenItsCellsGainText() {
        let table = "| |\n|-|\n| |"
        let text = MarkdownRenderer.render(table + "\n| word |", config: Self.config, options: Self.options).string as NSString
        XCTAssertGreaterThan(starts(table, table + "\n| word |")[0], text.range(of: "\u{FFFC}").location)
    }

    func testAnImageFadesFromItsOwnOpeningMark() {
        for previous in ["| old |\n|-|\n| old | ![ignored](x) |", "``` ![\n```"] {
            let next = previous + "\n\n![](good.png)"
            let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
            let image = text.range(of: "\u{FFFC}", options: .backwards).location
            XCTAssertLessThanOrEqual(starts(previous, next)[0], image, previous)
        }
    }

    func testATableAfterRemovedReferenceDefinitionsFadesIn() {
        let previous = "intro\n\n[r]: /url"
        let next = previous + "\n---\n|---|"
        let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
        XCTAssertLessThanOrEqual(starts(previous, next)[0], text.range(of: "\u{FFFC}").location)
    }

    func testATableAfterATaskCheckboxFadesIn() {
        let previous = "intro\n\n- [x] "
        let next = previous + "| new |\n  |---|"
        let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
        XCTAssertLessThanOrEqual(starts(previous, next)[0], text.range(of: "\u{FFFC}").location)
    }

    func testATableWhoseHeaderRowATaskCheckboxLeftEmptyFadesIn() {
        let previous = "intro\n\n- [x]\n"
        let next = previous + "  |---|"
        let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
        XCTAssertLessThanOrEqual(starts(previous, next)[0], text.range(of: "\u{FFFC}", options: .backwards).location)
    }

    func testARuleAfterASetextHeadingFadesIn() {
        let previous = "Title\r\n---"
        let next = previous + "\r\n\r\n***"
        let text = MarkdownRenderer.render(next, config: Self.config, options: Self.options).string as NSString
        XCTAssertLessThanOrEqual(starts(previous, next)[0], text.range(of: "\u{FFFC}", options: .backwards).location)
    }

    func testFindingWhereFadesStartInALongRestyledRunIsQuick() {
        for unit in ["word", "xéxxx"] {
            let words = Array(repeating: unit, count: 400_000).joined(separator: " ")
            let previous = Self.render("*" + words).text
            let next = Self.render("*" + words + "* more")
            let fades = (1...4).map { index in
                (start: index * 80_000 * (unit.utf16.count + 1), sourceStart: index * 80_000 * (unit.utf8.count + 1) + 1)
            }

            let started = threadTime()
            let starts = AppendedTextFade.starts(
                of: fades + [(previous.length, words.utf8.count + 1)],
                from: previous,
                to: next.text,
                sourceMap: next.sourceMap
            ).map(\.start)
            let elapsed = threadTime() - started

            XCTAssertEqual(starts, fades.map(\.start) + [words.utf16.count], unit)
            XCTAssertLessThan(elapsed, 0.005, "finding where 5 fades start in a run of \(unit) took \(elapsed) s")
        }
    }

    private func threadTime() -> TimeInterval {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000
    }

    func testOnlyMarkdownThatGrowsOrStaysContinues() {
        XCTAssertTrue(AppendedTextFade.markdown("Hello world", continues: "Hello"))
        XCTAssertTrue(AppendedTextFade.markdown("Hello", continues: "Hello"))
        XCTAssertFalse(AppendedTextFade.markdown("Bravo", continues: "Alpha"))
        XCTAssertFalse(AppendedTextFade.markdown("Hello", continues: nil))
    }

    // MARK: - What the text view shows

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
        XCTAssertGreaterThan(middle, before + (after - before) * 0.4, "added text did not show mid-fade")
        XCTAssertLessThan(middle, before + (after - before) * 0.95, "added text showed in full mid-fade")
        XCTAssertEqual(last, after, accuracy: after * 0.005, "added text did not show in full after its fade")
    }

    func testAFadeFrameRedrawsNoText() {
        let textView = installedTextView(showing: "Prefix", fades: true)
        show("Prefix Tail", in: textView)
        _ = drawnInk(of: textView, near: Self.ink)

        advance(by: AppendedTextFade.duration / 2, in: textView)

        XCTAssertFalse(needsDisplay(textView.layer), "a fade frame redrew text")
    }

    func testRecoloringFadingTextKeepsTheFadeAndRedrawsNoFrame() {
        let words = (0..<80).map { "w\($0)" }.joined(separator: " ")
        let textView = installedTextView(showing: "Prefix", fades: true)
        show("Prefix " + words, in: textView)
        advance(by: AppendedTextFade.duration / 2, in: textView)
        let middle = drawnAlpha(of: textView)

        let recolored = NSMutableAttributedString(attributedString: textView.attributedText)
        var location = 7
        for (index, word) in words.split(separator: " ").enumerated() {
            let color: UIColor = index.isMultiple(of: 2) ? .red : .green
            recolored.addAttribute(.foregroundColor, value: color, range: NSRange(location: location, length: word.count))
            location += word.count + 1
        }
        textView.setMarkdownAttributedText(
            recolored,
            markdown: "Prefix " + words + "\n",
            sourceMap: Self.render("Prefix " + words).sourceMap
        )
        resize(textView, width: textView.frame.width)
        let recoloredMiddle = drawnAlpha(of: textView)
        advance(by: AppendedTextFade.duration / 4, in: textView)

        XCTAssertEqual(recoloredMiddle, middle, accuracy: middle * 0.01, "the recolor restarted or ended the fade")
        XCTAssertFalse(needsDisplay(textView.layer), "a fade frame redrew text")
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

    func testColorEmojiFadeLikeText() {
        let before = drawnAlpha(of: installedTextView(showing: "Prefix"))
        let after = drawnAlpha(of: installedTextView(showing: "Prefix 😀🌙"))
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix 😀🌙", in: textView)
        let first = drawnAlpha(of: textView)
        advance(by: AppendedTextFade.duration / 2, in: textView)
        let middle = drawnAlpha(of: textView)

        XCTAssertEqual(first, before, accuracy: (after - before) * 0.02, "the emoji showed on their first frame")
        XCTAssertGreaterThan(middle, before + (after - before) * 0.4, "the emoji did not show mid-fade")
        XCTAssertLessThan(middle, before + (after - before) * 0.95, "the emoji showed in full mid-fade")
    }

    func testAReparseKeepsShownLettersShown() {
        let expected = drawnInk(of: installedTextView(showing: "Prefix \\_word\\_"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix _word_", fades: true)

        show("Prefix _word_s", in: textView)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.02)
    }

    func testAReparseKeepsAFadeOnItsLetters() {
        let shown = drawnInk(of: installedTextView(showing: "Start **bo**"), near: Self.ink)
        let added = drawnInk(of: installedTextView(showing: "Start **bold**"), near: Self.ink) - shown
        let expected = drawnInk(of: installedTextView(showing: "Start **bold** next"), near: Self.ink)
        let textView = installedTextView(showing: "Start **bo", fades: true)

        show("Start **bold", in: textView)
        advance(by: AppendedTextFade.duration / 2, in: textView)
        show("Start **bold** next", in: textView)
        let first = drawnInk(of: textView, near: Self.ink)
        advance(by: AppendedTextFade.duration, in: textView)

        XCTAssertGreaterThan(first, shown + added * 0.4, "the fading letters went back to hidden")
        XCTAssertLessThan(first, shown + added * 0.95, "the fading letters jumped to full opacity")
        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    func testClosingALinkFadesOnlyTheWordsAfterIt() {
        let link = "See [the guide](https://example.org/guide"
        let closed = installedTextView(showing: link + ")")
        let shown = drawnInk(of: closed, near: Self.ink)
        let linkShown = drawnInk(of: closed, near: Self.linkInk)
        let textView = installedTextView(showing: link, fades: true)

        show(link + ") for guidance.", in: textView)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), shown, accuracy: shown * 0.02, "new words showed on their first frame")
        XCTAssertEqual(drawnInk(of: textView, near: Self.linkInk), linkShown, accuracy: linkShown * 0.02, "the link text hid")
    }

    func testATableHeaderStaysShownWhenItsDelimiterRowArrives() {
        let header = "Intro\n\n| Name | Value |"
        let table = header + "\n|------|-------|"
        let expected = drawnAlpha(of: installedTextView(showing: table))
        let textView = installedTextView(showing: header, fades: true)

        show(table, in: textView)

        XCTAssertEqual(drawnAlpha(of: textView), expected, accuracy: expected * 0.01, "the header hid when the table formed")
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

    func testATrailingNewlineAfterABreakKeepsTheFadeOnItsClock() {
        let start = "Prefix\n\n---\n\nA"
        let after = drawnInk(of: installedTextView(showing: start + " Tail"), near: Self.ink)
        let textView = installedTextView(showing: start, fades: true)

        show(start + " Tail", in: textView)
        advance(by: AppendedTextFade.duration / 2, in: textView)
        let middle = drawnInk(of: textView, near: Self.ink)
        show(start + " Tail\n", in: textView)
        let newline = drawnInk(of: textView, near: Self.ink)
        advance(by: AppendedTextFade.duration / 2, in: textView)

        XCTAssertLessThan(middle, after * 0.98)
        XCTAssertEqual(newline, middle, accuracy: after * 0.01, "the trailing newline changed the fade")
        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), after, accuracy: after * 0.005, "the fade ran late")
    }

    func testAWidthChangeKeepsTheFadeOnItsText() {
        let start = "Prefix words that fit on one line"
        let before = drawnInk(of: installedTextView(showing: start, width: 200), near: Self.ink)
        let textView = installedTextView(showing: start, fades: true)
        let oneLine = textView.frame.height

        show(start + " and tail words after them", in: textView)
        _ = drawnInk(of: textView, near: Self.ink)
        resize(textView, width: 200)

        XCTAssertLessThan(oneLine, installedTextView(showing: start, width: 200).frame.height, "the text did not rewrap")
        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), before, accuracy: before * 0.02)
    }

    func testADynamicTypeChangeKeepsTheFadeOnItsText() {
        let large = MarkdownStyleConfiguration.resolve(
            layers: [.default, Self.theme],
            traitCollection: ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .xLarge)
        )
        let reference = installedTextView(showing: "")
        reference.styleConfig = large
        show("Prefix words", in: reference, config: large)
        let before = drawnInk(of: reference, near: Self.ink)
        let textView = installedTextView(showing: "Prefix words", fades: true)

        show("Prefix words and a tail", in: textView)
        textView.styleConfig = large
        show("Prefix words and a tail", in: textView, config: large)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), before, accuracy: before * 0.02)
    }

    func testGlyphsTallerThanTheirLinesShowAtOnce() {
        let huge = MarkdownStyleConfiguration.resolve(
            layers: [.default, Self.theme],
            traitCollection: ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .accessibility4)
        )
        let start = "Prefix words that fit on one line"
        let expected = drawnInk(of: installedTextView(showing: start + " and some tail words", config: huge), near: Self.ink)
        let textView = installedTextView(showing: start, fades: true, config: huge)

        show(start + " and some tail words", in: textView, config: huge)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    func testAnImageThatLoadsAboveKeepsTheFadeOnItsText() {
        let downloader = DeferredImageDownloader()
        let attachment = MarkdownImageAttachment.attachment(
            for: "https://example.invalid/\(#function).png",
            config: imageSizingConfig(BlockImage().maxHeight(150)),
            isInline: false,
            altText: "",
            downloader: downloader
        )
        func document(_ text: String) -> NSAttributedString {
            let document = NSMutableAttributedString(string: "\u{FFFC}", attributes: [.attachment: attachment])
            document.append(NSAttributedString(string: "\n" + text, attributes: [
                .font: UIFont.systemFont(ofSize: 17),
                .foregroundColor: Self.ink
            ]))
            return document
        }
        let textView = installedTextView(showing: "", fades: true)
        textView.setMarkdownAttributedText(document("Prefix"), markdown: "![](image)\nPrefix")
        resize(textView, width: 320)
        let before = drawnInk(of: textView, near: Self.ink)
        let placeholderHeight = textView.frame.height

        textView.setMarkdownAttributedText(document("Prefix Tail"), markdown: "![](image)\nPrefix Tail")
        resize(textView, width: 320)
        let first = drawnInk(of: textView, near: Self.ink)
        downloader.complete(with: makeImage(width: 300, height: 100))
        runMainLoop { textView.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)).height != placeholderHeight }
        resize(textView, width: 320)

        XCTAssertNotEqual(textView.frame.height, placeholderHeight, "the image did not move the text")
        XCTAssertEqual(first, before, accuracy: before * 0.02)
        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), before, accuracy: before * 0.02)
    }

    func testScrollingAnEnclosingScrollViewKeepsTheFadeOnItsText() {
        let before = drawnInk(of: installedTextView(showing: "Prefix"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix", fades: true)
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        textView.superview?.addSubview(scrollView)
        scrollView.addSubview(textView)
        textView.frame.origin.y = 100
        scrollView.contentSize = CGSize(width: 320, height: 1_000)

        show("Prefix\n\nTail", in: textView)
        scrollView.contentOffset.y = 60
        scrollView.layoutIfNeeded()

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), before, accuracy: before * 0.02)
    }

    func testScrollingFarKeepsTheFadeOnANewListMarker() throws {
        let lines = (1...30).map { "Line \($0)" }.joined(separator: "\n\n")
        let textView = installedTextView(showing: lines, fades: true)
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let container = UIView()
        textView.superview?.addSubview(scrollView)
        scrollView.addSubview(container)
        container.addSubview(textView)
        show(lines + "\n\n- item", in: textView)
        container.frame = textView.frame
        let markers = { (view: UIView) in (view as? MarkdownDecorationView)?.pass == .foreground }
        let tile = textView.subviews.first(where: markers)?.frame

        scrollView.contentSize = textView.bounds.size
        scrollView.contentOffset.y = textView.bounds.height - scrollView.bounds.height
        let decoration = try XCTUnwrap(textView.subviews.first(where: markers))
        XCTAssertEqual(decoration.layer.mask?.frame, decoration.convert(textView.bounds, from: textView), "the mask stayed behind")
        let first = drawnAlpha(of: textView, in: markers)
        advance(by: AppendedTextFade.duration, in: textView)

        XCTAssertNotEqual(textView.subviews.first(where: markers)?.frame, tile, "the scroll kept the tile in place")
        XCTAssertEqual(first, 0, "the new marker showed on its first frame")
        XCTAssertGreaterThan(drawnAlpha(of: textView, in: markers), 0)
    }

    func testAnAppendedTableFadesIn() {
        let before = drawnAlpha(of: installedTextView(showing: "Prefix"))
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix\n\n| Name | Value |\n|------|-------|\n| one | 1 |\n| two | 2 |", in: textView)
        let first = drawnAlpha(of: textView)
        advance(by: AppendedTextFade.duration, in: textView)

        XCTAssertEqual(first, before, accuracy: before * 0.02, "the table showed on its first frame")
        XCTAssertGreaterThan(drawnAlpha(of: textView), before * 1.5)
    }

    func testARowAddedToATableFadesIn() throws {
        let table = "| Name | Value |\n|------|-------|\n| one | 1 |"
        let shown = installedTextView(showing: table)
        let before = drawnInk(of: shown, near: Self.linkInk)
        let shownPixels = drawnPixels(of: shown)
        let grid = try XCTUnwrap(shown.firstSubview(of: TableGridView.self))
        let tableBottom = grid.convert(grid.bounds, to: shown).maxY
        let full = installedTextView(showing: table + "\n| two | 2 |")
        let after = drawnInk(of: full, near: Self.linkInk)
        let rowAlpha = alpha(of: drawnPixels(of: full), below: tableBottom, in: full)
        let textView = installedTextView(showing: table, fades: true)

        show(table + "\n| two | 2 |", in: textView)
        let first = drawnInk(of: textView, near: Self.linkInk)
        let firstPixels = drawnPixels(of: textView)
        advance(by: AppendedTextFade.duration / 2, in: textView)
        let middle = drawnInk(of: textView, near: Self.linkInk)
        advance(by: AppendedTextFade.duration, in: textView)

        XCTAssertGreaterThan(after, before)
        XCTAssertGreaterThan(rowAlpha, 0)
        XCTAssertEqual(first, before, accuracy: (after - before) * 0.05, "the new row's text showed on its first frame")
        let firstRowAlpha = alpha(of: firstPixels, below: tableBottom, in: textView)
        XCTAssertEqual(firstRowAlpha, 0, accuracy: rowAlpha * 0.01, "the new row showed on its first frame")
        XCTAssertEqual(droppedAlpha(from: shownPixels, to: firstPixels), 0, accuracy: rowAlpha * 0.01, "the table that showed hid in part")
        XCTAssertGreaterThan(middle, before + (after - before) * 0.4, "the new row did not show mid-fade")
        XCTAssertLessThan(middle, before + (after - before) * 0.95, "the new row showed in full mid-fade")
        XCTAssertEqual(drawnInk(of: textView, near: Self.linkInk), after, accuracy: after * 0.005)
    }

    func testATableCellThatGrowsKeepsItsShownLetters() {
        let start = "| Name | Value |\n|------|-------|\n| one | tw"
        let shown = drawnInk(of: installedTextView(showing: start), near: Self.linkInk)
        let full = drawnInk(of: installedTextView(showing: start + "o |"), near: Self.linkInk)
        let textView = installedTextView(showing: start, fades: true)

        show(start + "o |", in: textView)

        XCTAssertGreaterThan(full, shown)
        XCTAssertEqual(drawnInk(of: textView, near: Self.linkInk), shown, accuracy: (full - shown) * 0.1)
    }

    /// TextKit can put a new table view in the window after the text view's layout pass. A later
    /// layout pass masks it, but the frame before it would show the new text.
    func testATableThatKeepsItsSizeMasksItsNewTextInTheRendersLayoutPass() throws {
        let table = "| Name | Value |\n|------|-------|\n| one | 1 |"
        let textView = installedTextView(showing: table, fades: true)

        show(table + "\n| two | 2", in: textView)
        show(table + "\n| two | 22", in: textView)

        XCTAssertNotNil(try XCTUnwrap(textView.firstSubview(of: TableGridView.self)).layer.mask)
    }

    func testAFadingRowKeepsItsOpacityWhenTheNextRowArrives() {
        let table = "| Name | Value |\n|------|-------|\n| one | 1 |"
        let after = drawnInk(of: installedTextView(showing: table + "\n| two | 2 |\n| six | 6 |"), near: Self.linkInk)
        let textView = installedTextView(showing: table, fades: true)

        show(table + "\n| two | 2 |", in: textView)
        advance(by: AppendedTextFade.duration / 2, in: textView)
        let middle = drawnInk(of: textView, near: Self.linkInk)
        show(table + "\n| two | 2 |\n| six | 6 |", in: textView)
        let next = drawnInk(of: textView, near: Self.linkInk)
        advance(by: AppendedTextFade.duration, in: textView)

        XCTAssertEqual(next, middle, accuracy: middle * 0.01, "the next row restarted, ended or showed with the fading one")
        XCTAssertEqual(drawnInk(of: textView, near: Self.linkInk), after, accuracy: after * 0.005)
    }

    func testAnAppendedListItemFadesInWithItsMarker() {
        let before = drawnAlpha(of: installedTextView(showing: "Prefix"))
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix\n\n- item", in: textView)
        let first = drawnAlpha(of: textView)
        advance(by: AppendedTextFade.duration, in: textView)

        XCTAssertEqual(first, before, accuracy: before * 0.02, "the item or its marker showed on its first frame")
        XCTAssertGreaterThan(drawnAlpha(of: textView), before * 1.2)
    }

    func testAnAppendedCodeBlockFadesInItsText() {
        let after = drawnInk(of: installedTextView(showing: "Prefix\n\n```\nlet total = items.count\n```"), near: Self.codeInk)
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix\n\n```\nlet total = items.count\n```", in: textView)
        let first = drawnInk(of: textView, near: Self.codeInk)
        advance(by: AppendedTextFade.duration, in: textView)

        XCTAssertGreaterThan(after, 0)
        XCTAssertEqual(first, 0, accuracy: after * 0.02, "the code showed on its first frame")
        XCTAssertEqual(drawnInk(of: textView, near: Self.codeInk), after, accuracy: after * 0.005)
    }

    func testALineAddedToACodeBlockKeepsTheOldBackgroundShown() {
        let shownBefore = drawnAlpha(of: installedTextView(showing: "```\nlet a = 1"))
        let codeBefore = drawnInk(of: installedTextView(showing: "```\nlet a = 1"), near: Self.codeInk)
        let textView = installedTextView(showing: "```\nlet a = 1", fades: true)

        show("```\nlet a = 1\nlet b = 2", in: textView)

        XCTAssertGreaterThanOrEqual(drawnAlpha(of: textView), shownBefore, "part of the old code block hid")
        XCTAssertEqual(drawnInk(of: textView, near: Self.codeInk), codeBefore, accuracy: codeBefore * 0.02)
    }

    func testARightToLeftAdditionKeepsTheOldWordsShown() {
        let before = drawnInk(of: installedTextView(showing: "שלום"), near: Self.ink)
        let textView = installedTextView(showing: "שלום", fades: true)

        show("שלום עולם ומלואו", in: textView)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), before, accuracy: before * 0.02)
    }

    func testAnAdditionInsideARunOfTheOtherDirectionHidesOnlyTheNewLetters() {
        for (start, next) in [
            ("Build של", "Build שלום"), ("Build ש", "Build של"), ("שלום Bui", "שלום Build"),
            ("Build \u{F882}", "Build \u{F882}\u{F883}")
        ] {
            let hidden = drawnPixels(of: next, hidingWhatItAddsTo: start)
            let full = drawnPixels(of: installedTextView(showing: next))
            let textView = installedTextView(showing: start, fades: true)

            show(next, in: textView)

            XCTAssertLessThan(distance(drawnPixels(of: textView), hidden), distance(full, hidden) * 0.1, next)
        }
    }

    func testAnAdditionToLatinTextInARightToLeftParagraphHidesOnlyItself() {
        let render = { Self.render($0, writingDirection: .rightToLeft) }
        let hiddenText = NSMutableAttributedString(attributedString: render("Build it.").text)
        hiddenText.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: 8, length: 1))
        let hidden = drawnPixels(of: installedTextView(showing: hiddenText, markdown: "Build it."))
        let full = drawnPixels(of: installedTextView(showing: render("Build it.").text, markdown: "Build it."))
        let textView = installedTextView(showing: render("Build it").text, markdown: "Build it", fades: true)

        let next = render("Build it.")
        textView.setMarkdownAttributedText(next.text, markdown: "Build it.", sourceMap: next.sourceMap)
        resize(textView, width: textView.frame.width)

        XCTAssertLessThan(distance(drawnPixels(of: textView), hidden), distance(full, hidden) * 0.1)
    }

    func testAGlyphThatJoinsShownAndAddedLettersStaysShown() {
        let start = "هذا هو ال", next = "هذا هو الأمر المهم"
        let ligatureShown = drawnPixels(of: next, hidingWhatItAddsTo: "هذا هو الأ")
        let full = drawnPixels(of: installedTextView(showing: next))
        let textView = installedTextView(showing: start, fades: true)

        show(next, in: textView)

        XCTAssertLessThan(distance(drawnPixels(of: textView), ligatureShown), distance(full, ligatureShown) * 0.01)
    }

    func testThaiAndDevanagariFadeAtTheDefaultSize() {
        for (start, added) in [
            ("ตอนนี้ฉันกำลังเรียนรู้เรื่องกุ้ง", " และเกี๊ยวที่กรุงเทพฯ"),
            ("दृष्टि कृषि गृह हृदय पृथ्वी", " और कुछ नए शब्द")
        ] {
            let next = start + added
            let hidden = drawnPixels(of: next, hidingWhatItAddsTo: start, width: 300)
            let full = drawnPixels(of: installedTextView(showing: next, width: 300))
            let span = distance(full, hidden)
            let textView = installedTextView(showing: start, fades: true, width: 300)

            show(next, in: textView)
            let first = drawnPixels(of: textView)
            advance(by: AppendedTextFade.duration / 2, in: textView)
            let middle = drawnPixels(of: textView)

            XCTAssertLessThan(distance(first, hidden), span * 0.01, "\(start) showed on its first frame")
            XCTAssertGreaterThan(distance(middle, hidden), span * 0.3, "\(start) did not show mid-fade")
            XCTAssertGreaterThan(distance(middle, full), span * 0.05, "\(start) showed in full mid-fade")
        }
    }

    func testMarksThatReachAcrossALineKeepTheirOwnOpacity() {
        let large = MarkdownStyleConfiguration.resolve(
            layers: [.default, Self.theme],
            traitCollection: ThemeResolver.traitCollection(colorScheme: .light, dynamicTypeSize: .xxLarge)
        )
        for (start, added) in [
            ("ตอนนี้ฉันกำลังเรียนรู้เรื่องกุ้ง", " และเกี๊ยวที่กรุงเทพฯ"),
            ("दृष्टि कृषि गृह हृदय पृथ्वी", " and more Latin words to wrap below")
        ] {
            let next = start + added
            let hidden = drawnPixels(of: next, hidingWhatItAddsTo: start, width: 300, config: large)
            let full = drawnPixels(of: installedTextView(showing: next, width: 300, config: large))
            let textView = installedTextView(showing: start, fades: true, width: 300, config: large)

            show(next, in: textView, config: large)
            let drawn = drawnPixels(of: textView)

            XCTAssertLessThan(min(distance(drawn, hidden), distance(drawn, full)), distance(full, hidden) * 0.001, start)
        }
    }

    func testAFadeRunsOnTheLiveClock() {
        let textView = installedTextView(showing: "Prefix", fades: true)
        textView.appendedTextFade.frozenTime = nil

        show("Prefix Tail", in: textView)
        CATransaction.flush()
        let fading = textView.subviews.compactMap { $0.layer.mask?.sublayers }.joined()
            .filter { $0.animation(forKey: "opacity") != nil }
        Thread.sleep(forTimeInterval: AppendedTextFade.duration / 3)
        let opacities = fading.compactMap { $0.presentation()?.opacity }

        XCTAssertFalse(opacities.isEmpty, "no fade ran")
        XCTAssert(opacities.allSatisfy { $0 > 0 && $0 < 1 }, "the fade was not partway at a third of its time: \(opacities)")
    }

    func testALayoutPassAfterTheFadeEndsShowsTheTextWithoutAMask() {
        let textView = installedTextView(showing: "Prefix", fades: true)
        show("Prefix Tail", in: textView)
        XCTAssertTrue(isMasked(textView))

        advance(by: AppendedTextFade.duration * 2, in: textView)
        textView.setNeedsLayout()
        textView.layoutIfNeeded()

        XCTAssertFalse(isMasked(textView))
    }

    func testReduceMotionShowsAddedTextAtOnce() throws {
        let (host, textView) = try hostedTextView(showing: "Prefix", fades: true, reducesMotion: true)

        host.rootView = hostedText("Prefix Tail", fades: true, reducesMotion: true)
        runMainLoop { textView.attributedText.string == "Prefix Tail" }

        XCTAssertEqual(textView.attributedText.string, "Prefix Tail")
        XCTAssertFalse(isMasked(textView))
    }

    func testAFadeThroughTheModifierEndsOnItsOwn() throws {
        let (_, reference) = try hostedTextView(showing: "Prefix Tail", fades: false)
        let expected = drawnInk(of: reference, near: Self.ink)
        let (host, textView) = try hostedTextView(showing: "Prefix", fades: true)
        let before = drawnInk(of: textView, near: Self.ink)
        textView.appendedTextFade.frozenTime = CACurrentMediaTime()

        host.rootView = hostedText("Prefix Tail", fades: true)
        runMainLoop { textView.attributedText.string == "Prefix Tail" }
        let first = drawnInk(of: textView, near: Self.ink)
        textView.appendedTextFade.frozenTime = nil
        runMainLoop { !isMasked(textView) }

        XCTAssertEqual(first, before, accuracy: (expected - before) * 0.02, "added text showed on its first frame")
        XCTAssertFalse(isMasked(textView), "the fade did not end")
        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    func testTurningTheFadeOffShowsFadingTextAtOnce() {
        let expected = drawnInk(of: installedTextView(showing: "Prefix Tail"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix", fades: true)

        show("Prefix Tail", in: textView)
        textView.fadesInAppendedText = false

        XCTAssertFalse(isMasked(textView))
        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    func testAViewWithoutTheFadeMakesNoFadeController() throws {
        let textView = installedTextView(showing: "Prefix")

        textView.fadesInAppendedText = false
        show("Prefix Tail", in: textView)

        let storage = try XCTUnwrap(Mirror(reflecting: textView).children.first { $0.label == "$__lazy_storage_$_appendedTextFade" })
        XCTAssertNil(storage.value as? AppendedTextFade)
    }

    func testTheViewParsesSourceSpansOnlyWhileItFades() throws {
        func hasSpans(_ textView: MarkdownTextView) -> Bool {
            let source = (textView.delegate as? MarkdownTextViewRepresentable.Coordinator)?.source
            return source?.sourceMap.runs.contains { $0.position != nil } ?? false
        }
        let (host, textView) = try hostedTextView(showing: "Prefix", fades: false)
        XCTAssertFalse(hasSpans(textView))

        host.rootView = hostedText("Prefix", fades: true)
        runMainLoop { hasSpans(textView) }
        XCTAssertTrue(hasSpans(textView))

        host.rootView = hostedText("Prefix", fades: true, reducesMotion: true)
        runMainLoop { !hasSpans(textView) }
        XCTAssertFalse(hasSpans(textView))
    }

    func testAddedTextShowsAtOnceWithoutTheModifier() {
        let expected = drawnInk(of: installedTextView(showing: "Prefix Tail"), near: Self.ink)
        let textView = installedTextView(showing: "Prefix")

        show("Prefix Tail", in: textView)

        XCTAssertEqual(drawnInk(of: textView, near: Self.ink), expected, accuracy: expected * 0.005)
    }

    // MARK: - Support

    /// The fade's clock stands still until `advance(by:in:)` moves it.
    private func installedTextView(
        showing markdown: String,
        fades: Bool = false,
        width: CGFloat = 320,
        config: MarkdownStyleConfiguration = AppendedTextFadeTests.config
    ) -> MarkdownTextView {
        let textView = MarkdownTextView()
        textView.backgroundColor = .clear
        textView.styleConfig = config
        textView.fadesInAppendedText = fades
        if fades {
            textView.appendedTextFade.frozenTime = 100
        }
        textView.frame = CGRect(x: 0, y: 0, width: width, height: 10)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.overrideUserInterfaceStyle = .light
        window.addSubview(textView)
        window.makeKeyAndVisible()
        windows.append(window)
        show(markdown, in: textView, config: config)
        return textView
    }

    private func installedTextView(
        showing text: NSAttributedString,
        markdown: String,
        fades: Bool = false
    ) -> MarkdownTextView {
        let textView = installedTextView(showing: "", fades: fades)
        textView.setMarkdownAttributedText(text, markdown: markdown)
        resize(textView, width: textView.frame.width)
        return textView
    }

    /// `markdown`'s pixels with the text it adds to `start` drawn clear, as a fade's first frame
    /// should show it.
    private func drawnPixels(
        of markdown: String,
        hidingWhatItAddsTo start: String,
        width: CGFloat = 320,
        config: MarkdownStyleConfiguration = AppendedTextFadeTests.config
    ) -> [UInt8] {
        let rendered = NSMutableAttributedString(attributedString: MarkdownRenderer.render(markdown, config: config))
        let added = (rendered.string as NSString).range(of: String(markdown.dropFirst(start.count)), options: .backwards)
        rendered.addAttribute(.foregroundColor, value: UIColor.clear, range: added)
        let reference = installedTextView(showing: markdown, width: width, config: config)
        reference.setMarkdownAttributedText(rendered, markdown: markdown)
        return drawnPixels(of: reference)
    }

    private func hostedText(_ markdown: String, fades: Bool, reducesMotion: Bool = false) -> AnyView {
        AnyView(
            EnrichedMarkdownText(markdown)
                .markdownTheme(Self.theme)
                .markdownFadesInAppendedText(fades)
                .environment(\._accessibilityReduceMotion, reducesMotion)
        )
    }

    /// Returns once the view shows `markdown`.
    private func hostedTextView(
        showing markdown: String,
        fades: Bool,
        reducesMotion: Bool = false
    ) throws -> (UIHostingController<AnyView>, MarkdownTextView) {
        let host = UIHostingController(rootView: hostedText(markdown, fades: fades, reducesMotion: reducesMotion))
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

    /// Gives up after two seconds.
    private func runMainLoop(until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 2)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    private func show(
        _ markdown: String,
        in textView: MarkdownTextView,
        config: MarkdownStyleConfiguration = AppendedTextFadeTests.config
    ) {
        let rendered = Self.render(markdown, options: textView.fadesInAppendedText ? Self.options : .commonMark, config: config)
        textView.setMarkdownAttributedText(rendered.text, markdown: markdown, sourceMap: rendered.sourceMap)
        resize(textView, width: textView.frame.width)
    }

    private func resize(_ textView: MarkdownTextView, width: CGFloat) {
        let fit = textView.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        textView.frame.size = CGSize(width: width, height: fit.height)
        textView.layoutIfNeeded()
    }

    private func advance(by interval: CFTimeInterval, in textView: MarkdownTextView) {
        textView.appendedTextFade.frozenTime = (textView.appendedTextFade.frozenTime ?? 0) + interval
    }

    private func isMasked(_ textView: MarkdownTextView) -> Bool {
        textView.layer.mask != nil || textView.subviews.contains { $0.layer.mask != nil }
    }

    private func needsDisplay(_ layer: CALayer) -> Bool {
        layer.needsDisplay() || (layer.sublayers ?? []).contains { needsDisplay($0) }
    }

    /// The text view's pixels as the screen shows them.
    private func drawnPixels(
        of textView: MarkdownTextView,
        in views: (UIView) -> Bool = { _ in true }
    ) -> [UInt8] {
        textView.layoutIfNeeded()
        CATransaction.flush()
        let bounds = textView.bounds
        var result = bitmap(of: bounds) { _ in }
        for subview in textView.subviews where !subview.isHidden && views(subview) {
            let origin = subview.convert(CGPoint.zero, to: textView)
            result = composited(pixels(of: subview.layer, at: origin, in: bounds), over: result)
        }
        return result
    }

    /// The pixels of `layer` and its sublayers, with the bounds origin of `layer` at `origin`.
    /// `render(in:)` skips masks, so a layer that has a mask, or holds one that does, is drawn
    /// apart from its sublayers, and each mask multiplies its layer at the mask's animated opacity.
    /// A layer drawn on its own loses its opacity, so each sublayer is multiplied by it here.
    private func pixels(of layer: CALayer, at origin: CGPoint, in bounds: CGRect) -> [UInt8] {
        let sublayers = (layer.sublayers ?? []).filter { !$0.isHidden }
        var result: [UInt8]
        if sublayers.contains(where: hasMask) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sublayers.forEach { $0.isHidden = true }
            result = bitmap(of: bounds) { context in
                context.translateBy(x: origin.x, y: origin.y)
                layer.render(in: context)
            }
            sublayers.forEach { $0.isHidden = false }
            CATransaction.commit()
            let clip = layer.masksToBounds
                ? CGRect(origin: CGPoint(x: origin.x + layer.bounds.minX, y: origin.y + layer.bounds.minY), size: layer.bounds.size)
                : nil
            for sublayer in sublayers {
                let childOrigin = CGPoint(
                    x: origin.x + sublayer.frame.minX - sublayer.bounds.minX,
                    y: origin.y + sublayer.frame.minY - sublayer.bounds.minY
                )
                var drawn = pixels(of: sublayer, at: childOrigin, in: bounds)
                if let clip {
                    clear(drawn: &drawn, outside: clip, in: bounds)
                }
                let opacity = Int(((sublayer.presentation() ?? sublayer).opacity * 255).rounded())
                drawn = drawn.map { UInt8(Int($0) * opacity / 255) }
                result = composited(drawn, over: result)
            }
        } else {
            result = bitmap(of: bounds) { context in
                context.translateBy(x: origin.x, y: origin.y)
                layer.render(in: context)
            }
        }
        if let mask = layer.mask.map({ $0.presentation() ?? $0 }) {
            let coverage = bitmap(of: bounds) { context in
                context.translateBy(x: origin.x + mask.frame.minX, y: origin.y + mask.frame.minY)
                context.clip(to: CGRect(origin: .zero, size: mask.frame.size))
                for case let shape as CAShapeLayer in mask.sublayers ?? [] {
                    guard let path = shape.path else { continue }
                    context.setAlpha(CGFloat(shape.opacity))
                    context.addPath(path)
                    context.fillPath()
                }
            }
            for index in result.indices {
                result[index] = UInt8(Int(result[index]) * Int(coverage[index - index % 4 + 3]) / 255)
            }
        }
        return result
    }

    private func hasMask(_ layer: CALayer) -> Bool {
        layer.mask != nil || (layer.sublayers ?? []).contains { !$0.isHidden && hasMask($0) }
    }

    private func composited(_ top: [UInt8], over bottom: [UInt8]) -> [UInt8] {
        var result = bottom
        for index in stride(from: 0, to: result.count, by: 4) {
            let remaining = 255 - Int(top[index + 3])
            for channel in 0..<4 {
                result[index + channel] = UInt8(Int(top[index + channel]) + Int(bottom[index + channel]) * remaining / 255)
            }
        }
        return result
    }

    private func clear(drawn pixels: inout [UInt8], outside rect: CGRect, in bounds: CGRect) {
        let scale: CGFloat = 2
        let width = Int(bounds.width * scale)
        let visible = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let pixel = index / 4
            let point = CGPoint(x: (CGFloat(pixel % width) + 0.5) / scale, y: (CGFloat(pixel / width) + 0.5) / scale)
            if !visible.contains(point) {
                pixels.replaceSubrange(index..<index + 4, with: [0, 0, 0, 0])
            }
        }
    }

    private func bitmap(of bounds: CGRect, drawing draw: (CGContext) -> Void) -> [UInt8] {
        let scale: CGFloat = 2
        let width = Int(bounds.width * scale), height = Int(bounds.height * scale)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            draw(context)
        }
        return bytes
    }

    /// Sums the alpha of the pixels in `color`'s hue.
    private func drawnInk(of textView: MarkdownTextView, near color: UIColor) -> Double {
        let bytes = drawnPixels(of: textView)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        let dominant = [red, green, blue].firstIndex(of: 1) ?? 2
        let others = (0..<3).filter { $0 != dominant }
        return stride(from: 0, to: bytes.count, by: 4).reduce(0.0) { total, index in
            let isHue = others.allSatisfy { Int(bytes[index + dominant]) > Int(bytes[index + $0]) + 8 }
            return isHue ? total + Double(bytes[index + 3]) : total
        }
    }

    /// Sums how far the alpha of each pixel differs between `first` and `second`.
    private func distance(_ first: [UInt8], _ second: [UInt8]) -> Double {
        stride(from: 3, to: min(first.count, second.count), by: 4).reduce(0.0) { total, index in
            total + Double(abs(Int(first[index]) - Int(second[index])))
        }
    }

    /// Sums how much alpha the pixels of `first` lose in `second`. Pixels that only `first` has
    /// are left out, as are pixels that gain alpha.
    private func droppedAlpha(from first: [UInt8], to second: [UInt8]) -> Double {
        stride(from: 3, to: min(first.count, second.count), by: 4).reduce(0.0) { total, index in
            total + Double(max(0, Int(first[index]) - Int(second[index])))
        }
    }

    /// Sums the alpha of the pixel rows of `pixels` that lie wholly below `edge`, in the
    /// coordinates of the text view that `pixels` shows.
    private func alpha(of pixels: [UInt8], below edge: CGFloat, in textView: MarkdownTextView) -> Double {
        let scale: CGFloat = 2
        let rowBytes = Int(textView.bounds.width * scale) * 4
        let firstRow = Int((edge * scale).rounded(.up))
        return stride(from: min(firstRow * rowBytes, pixels.count) + 3, to: pixels.count, by: 4).reduce(0.0) {
            $0 + Double(pixels[$1])
        }
    }

    private func drawnAlpha(of textView: MarkdownTextView, in views: (UIView) -> Bool = { _ in true }) -> Double {
        let bytes = drawnPixels(of: textView, in: views)
        return stride(from: 3, to: bytes.count, by: 4).reduce(0.0) { $0 + Double(bytes[$1]) }
    }
}
