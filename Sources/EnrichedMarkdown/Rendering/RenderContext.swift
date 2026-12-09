import UIKit

enum BlockType {
    case none
    case paragraph
    case heading
    case codeBlock
    case blockquote
    case orderedList
    case unorderedList
}

enum ListType: Int {
    case unordered = 0
    case ordered = 1
}

package struct BlockStyle {
    package var font: UIFont
    /// The block's font at the default text size.
    var standardFont: UIFont
    package var color: UIColor
    var headingLevel: Int

    var fonts: BlockFonts {
        BlockFonts(font: font, standardFont: standardFont)
    }
}

enum MarkdownAttribute {
    static let inlineCode = NSAttributedString.Key("EnrichedMarkdownInlineCode")
    static let codeBlock = NSAttributedString.Key("EnrichedMarkdownCodeBlock")
    static let codeBlockLanguage = NSAttributedString.Key("EnrichedMarkdownCodeBlockLanguage")
    static let headingLevel = NSAttributedString.Key("EnrichedMarkdownHeadingLevel")
    static let strong = NSAttributedString.Key("EnrichedMarkdownStrong")
    static let emphasis = NSAttributedString.Key("EnrichedMarkdownEmphasis")
    static let superscript = NSAttributedString.Key("EnrichedMarkdownSuperscript")
    static let `subscript` = NSAttributedString.Key("EnrichedMarkdownSubscript")
    static let highlight = NSAttributedString.Key("EnrichedMarkdownHighlight")
    /// `true` on concealed `||spoiler||` text, `false` once revealed.
    static let spoiler = NSAttributedString.Key("EnrichedMarkdownSpoiler")
    /// Colors a concealed run had, restored on reveal.
    static let spoilerOriginalColors = NSAttributedString.Key("EnrichedMarkdownSpoilerOriginalColors")
    /// The `.link` value of a concealed run. Removed from `.link` so UIKit,
    /// VoiceOver, and menus see no link until the spoiler is revealed.
    static let spoilerLink = NSAttributedString.Key("EnrichedMarkdownSpoilerLink")
    static let blockquoteDepth = NSAttributedString.Key("EnrichedMarkdownBlockquoteDepth")
    static let blockquoteBackgroundColor = NSAttributedString.Key("EnrichedMarkdownBlockquoteBackgroundColor")
    /// Leading inset of a quote's bars and fill, set on quote paragraphs
    /// that sit inside a list item (the item's text column).
    static let blockquoteBarOffset = NSAttributedString.Key("EnrichedMarkdownBlockquoteBarOffset")
    /// Present on blockquote paragraphs inside a GitHub admonition: the bar
    /// color of each nesting level, outermost first.
    static let blockquoteBarColors = NSAttributedString.Key("EnrichedMarkdownBlockquoteBarColors")
    /// Present on an admonition's title paragraph; the value is the type's
    /// raw string. The title's head indent reserves the icon column.
    static let admonitionHeader = NSAttributedString.Key("EnrichedMarkdownAdmonitionHeader")
    static let listDepth = NSAttributedString.Key("EnrichedMarkdownListDepth")
    static let listType = NSAttributedString.Key("EnrichedMarkdownListType")
    static let listItemNumber = NSAttributedString.Key("EnrichedMarkdownListItemNumber")
    /// Present on the first paragraph of a GFM task-list item; the value is
    /// the checked state as a boolean.
    static let taskListItem = NSAttributedString.Key("EnrichedMarkdownTaskListItem")
    /// Present on every own paragraph of a GFM task-list item; the value is
    /// the item's 0-based index in document order.
    static let taskListIndex = NSAttributedString.Key("EnrichedMarkdownTaskListIndex")
    static let trailingSpacing = NSAttributedString.Key("EnrichedMarkdownTrailingSpacing")
}

package final class RenderContext {
    private(set) var currentBlockType: BlockType = .none
    private(set) var currentBlockStyle: BlockStyle?

    /// The enclosing blockquotes, outermost first: each level's admonition
    /// type, or nil for a plain quote.
    private(set) var blockquoteLevels: [AdmonitionType?] = []
    var blockquoteDepth: Int { blockquoteLevels.count }
    var listDepth = 0
    var listType: ListType = .unordered
    var listItemNumber = 0
    var rendersBlockImage = false
    /// Set once a superscript or subscript run is rendered, so the post-pass
    /// that scales them runs only on documents that have any.
    var hasBaselineShifts = false
    /// Set while rendering the synthetic paragraph around a bare root-level
    /// plugin block node (see `MarkdownRenderPlugin.rootBlockNodeTypes`).
    var pluginBlockMargins: BlockMargins?
    /// The code blocks of the previous render, in order. The nth scrollable code block of this
    /// render takes what did not change from the nth of these.
    var previousCodeBlocks: [CodeBlockLines] = []
    /// How many scrollable code blocks this render has made.
    var scrollableCodeBlockCount = 0
    package var rendersPluginBlock: Bool { pluginBlockMargins != nil }
    /// Where the text of each node appended with `append(_:attributes:of:to:)` came from.
    private(set) var sourceMap = SourceMap()
    private var lineHeights = PendingLineHeights()

    /// Appends `string` to `output` as the text that `node` rendered, and records where it came from.
    package func append(
        _ string: String,
        attributes: [NSAttributedString.Key: Any],
        of node: MarkdownASTNode,
        to output: NSMutableAttributedString
    ) {
        let location = output.length
        output.append(NSAttributedString(string: string, attributes: attributes))
        sourceMap.record(node, in: NSRange(location: location, length: output.length - location))
    }

    /// Records the task list item that `node` renders, and returns its index in document order.
    func recordTaskItem(_ node: MarkdownASTNode) -> Int {
        sourceMap.recordTaskItem(node)
    }

    /// Inserts `string` into `output` at `location` and shifts the recorded runs after it.
    /// `location` must not be inside a node's text.
    func insert(_ string: NSAttributedString, into output: NSMutableAttributedString, at location: Int) {
        output.insert(string, at: location)
        sourceMap.insertCharacters(string.length, at: location)
        lineHeights.insertCharacters(string.length, at: location)
    }

    /// Deletes the end of `output` from `location` on, and cuts the recorded runs there.
    func deleteCharacters(of output: NSMutableAttributedString, from location: Int) {
        output.deleteCharacters(in: NSRange(location: location, length: output.length - location))
        sourceMap.removeCharacters(from: location)
        lineHeights.removeCharacters(from: location)
    }

    /// Sets the paragraphs of `range` in `output` to take their line height from `layout` once
    /// `resolveLineHeights(in:)` runs. A later call for the same paragraphs replaces this one.
    func setLineHeight(_ layout: LineHeightLayout, ofParagraphsIn range: NSRange, of output: NSMutableAttributedString) {
        lineHeights.record(layout, forParagraphsIn: range, of: output.mutableString)
    }

    /// Sets every line of the code in `range` to one height from `layout` once
    /// `resolveLineHeights(in:)` runs.
    func setCodeLineHeight(_ layout: LineHeightLayout, in range: NSRange) {
        lineHeights.recordCode(layout, in: range)
    }

    /// Sets the line heights that the rendered blocks asked for, from the fonts that `output`
    /// holds. Call it once, after the last change to the fonts and baseline offsets of `output`.
    func resolveLineHeights(in output: NSMutableAttributedString) {
        lineHeights.resolve(in: output)
    }

    func setBlockStyle(
        fonts: BlockFonts,
        color: UIColor,
        blockType: BlockType = .paragraph,
        headingLevel: Int = 0
    ) {
        currentBlockType = blockType
        currentBlockStyle = BlockStyle(
            font: fonts.font,
            standardFont: fonts.standardFont,
            color: color,
            headingLevel: headingLevel
        )
    }

    func enterBlockquote(admonition: AdmonitionType?) {
        blockquoteLevels.append(admonition)
    }

    func exitBlockquote() {
        blockquoteLevels.removeLast()
    }

    func clearBlockStyle() {
        currentBlockType = .none
        currentBlockStyle = nil
    }

    package func getBlockStyle() -> BlockStyle? {
        currentBlockStyle
    }

    package func getTextAttributes() -> [NSAttributedString.Key: Any] {
        guard let blockStyle = currentBlockStyle else {
            return [:]
        }
        return [
            .font: blockStyle.font,
            .foregroundColor: blockStyle.color
        ]
    }

    static func shouldPreserveColors(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        MarkdownAttributeValue.sourceLink(in: attributes) != nil || attributes[MarkdownAttribute.inlineCode] != nil
    }

    /// Recolors `range` to `color`, leaving links and inline code on their own colors.
    static func applyForegroundColor(_ color: UIColor, to output: NSMutableAttributedString, in range: NSRange) {
        output.enumerateAttributes(in: range, options: []) { attributes, subrange, _ in
            guard !shouldPreserveColors(attributes) else { return }
            if (attributes[.foregroundColor] as? UIColor) != color {
                output.addAttribute(.foregroundColor, value: color, range: subrange)
            }
        }
    }

    static func rangeForRenderedContent(in output: NSMutableAttributedString, start: Int) -> NSRange {
        let length = output.length - start
        guard length > 0 else { return NSRange(location: start, length: 0) }
        return NSRange(location: start, length: length)
    }
}
