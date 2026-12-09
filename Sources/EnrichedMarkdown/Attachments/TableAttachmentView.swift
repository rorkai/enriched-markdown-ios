import UIKit

/// TextKit 2 creates and destroys providers with viewport layout, so all
/// state lives on the attachment.
final class TableAttachmentViewProvider: NSTextAttachmentViewProvider {
    override init(
        textAttachment: NSTextAttachment,
        parentView: UIView?,
        textLayoutManager: NSTextLayoutManager?,
        location: NSTextLocation
    ) {
        super.init(
            textAttachment: textAttachment,
            parentView: parentView,
            textLayoutManager: textLayoutManager,
            location: location
        )
        tracksTextAttachmentViewBounds = true
    }

    override func loadView() {
        guard let attachment = textAttachment as? TableAttachment else {
            view = UIView()
            return
        }
        view = TableAttachmentView(attachment: attachment)
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any],
        location: NSTextLocation,
        textContainer: NSTextContainer?,
        proposedLineFragment: CGRect,
        position: CGPoint
    ) -> CGRect {
        guard let attachment = textAttachment as? TableAttachment else { return .zero }
        return CGRect(x: 0, y: 0, width: proposedLineFragment.width, height: attachment.layout.totalHeight)
    }
}

final class TableAttachmentView: UIView, UIScrollViewDelegate, UIContextMenuInteractionDelegate {
    private let scrollView = HorizontalBlockScrollView()
    let gridView: TableGridView
    private let attachment: TableAttachment
    private var didRestoreOffset = false

    init(attachment: TableAttachment) {
        self.attachment = attachment
        self.gridView = TableGridView(attachment: attachment)
        super.init(frame: .zero)

        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = true
        scrollView.alwaysBounceVertical = false
        scrollView.delegate = self
        addSubview(scrollView)

        gridView.backgroundColor = .clear
        gridView.layer.cornerRadius = attachment.style.cornerRadius
        gridView.layer.masksToBounds = true
        scrollView.addSubview(gridView)

        gridView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        )
        gridView.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        attachment.view = self
        if let textView = enclosingMarkdownTextView(), textView.fadesInAppendedText {
            textView.appendedTextFade.tableViewDidMoveToWindow()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = attachment.layout
        scrollView.frame = bounds

        let fits = layout.totalWidth <= bounds.width
        let alignOffset: CGFloat
        if fits {
            switch attachment.style.alignment {
            case .leading: alignOffset = 0
            case .center: alignOffset = (bounds.width - layout.totalWidth) / 2
            case .trailing: alignOffset = bounds.width - layout.totalWidth
            }
        } else {
            alignOffset = 0
        }

        gridView.frame = CGRect(
            x: alignOffset,
            y: 0,
            width: layout.totalWidth,
            height: layout.totalHeight
        )
        scrollView.contentSize = CGSize(
            width: max(layout.totalWidth, bounds.width),
            height: layout.totalHeight
        )
        scrollView.isScrollEnabled = !fits

        if !didRestoreOffset, bounds.width > 0 {
            didRestoreOffset = true
            if !fits {
                let maxOffset = layout.totalWidth - bounds.width
                let restored = min(max(attachment.preservedContentOffset.x, 0), maxOffset)
                scrollView.contentOffset = CGPoint(x: restored, y: 0)
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard didRestoreOffset else { return }
        attachment.preservedContentOffset = scrollView.contentOffset
    }

    // MARK: - Link taps

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard let url = gridView.linkURL(at: recognizer.location(in: gridView)) else { return }
        openLink(url)
    }

    /// Routes a tapped cell link through the host text view's handler,
    /// which the SwiftUI view sets to its `onLinkPress` or `openURL`; a
    /// text view outside SwiftUI with no handler opens the URL directly.
    func openLink(_ url: URL) {
        if let onLinkPress = enclosingMarkdownTextView()?.onLinkPress {
            onLinkPress(url)
        } else {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Copy menu

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        let attachment = self.attachment
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copy = UIAction(
                title: "Copy",
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                UIPasteboard.general.string = attachment.plainText()
            }
            let copyMarkdown = UIAction(
                title: "Copy as Markdown",
                image: UIImage(systemName: "doc.text")
            ) { _ in
                UIPasteboard.general.string = attachment.markdownText()
            }
            return UIMenu(children: [copy, copyMarkdown])
        }
    }
}

/// Shows a table's grid as two layers, its backgrounds and borders below and its cells' text
/// above, so the fade of appended text can mask new text without the backgrounds around it.
/// Cell rects overlap by one border width so adjacent strokes coincide.
final class TableGridView: UIView {
    private let model: TableModel
    private let layout: TableAttachmentLayout
    private let style: TableAttachmentStyle
    private var cellLayouts: [CellIndex: TableCellLayout] = [:]
    /// Draws each cell's background and border.
    let backgroundView: UIView
    /// Draws each cell's text.
    let cellTextView: UIView

    init(attachment: TableAttachment) {
        model = attachment.model
        layout = attachment.layout
        style = attachment.style
        backgroundView = TableGridLayerView { [model, layout, style] rect in
            Self.drawBackgrounds(in: rect, model: model, layout: layout, style: style)
        }
        cellTextView = TableGridLayerView { [model, layout, style] rect in
            Self.drawText(in: rect, model: model, layout: layout, style: style)
        }
        super.init(frame: .zero)
        isOpaque = false
        addSubview(backgroundView)
        addSubview(cellTextView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backgroundView.frame = bounds
        cellTextView.frame = bounds
    }

    private static func drawBackgrounds(
        in rect: CGRect,
        model: TableModel,
        layout: TableAttachmentLayout,
        style: TableAttachmentStyle
    ) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        var bodyRowIndex = 0
        for (rowIndex, row) in model.rows.enumerated() {
            let rowHeight = layout.rowHeights[rowIndex]
            let yOffset = layout.rowOrigins[rowIndex]
            let isHeaderRow = row.first?.isHeader ?? false
            let background = rowBackground(isHeader: isHeaderRow, bodyRowIndex: bodyRowIndex, style: style)
            if !isHeaderRow {
                bodyRowIndex += 1
            }

            var xOffset: CGFloat = 0
            for column in 0..<model.columnCount {
                let columnWidth = layout.columnWidths[column]
                let cellRect = CGRect(
                    x: xOffset,
                    y: yOffset,
                    width: columnWidth + style.borderWidth,
                    height: rowHeight + style.borderWidth
                )

                context.setFillColor(background.cgColor)
                context.fill(cellRect)
                context.setStrokeColor(style.borderColor.cgColor)
                context.setLineWidth(style.borderWidth)
                context.stroke(cellRect)
                xOffset += columnWidth
            }
        }
    }

    private static func drawText(
        in rect: CGRect,
        model: TableModel,
        layout: TableAttachmentLayout,
        style: TableAttachmentStyle
    ) {
        for (rowIndex, row) in model.rows.enumerated() {
            let yOffset = layout.rowOrigins[rowIndex]
            let rowHeight = layout.rowHeights[rowIndex]
            guard yOffset < rect.maxY, yOffset + rowHeight > rect.minY else { continue }
            var xOffset: CGFloat = 0
            for column in 0..<model.columnCount {
                if column < row.count {
                    row[column].attributedText.draw(
                        with: textRect(column: column, xOffset: xOffset, yOffset: yOffset, rowHeight: rowHeight, layout: layout, style: style),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        context: nil
                    )
                }
                xOffset += layout.columnWidths[column]
            }
        }
    }

    /// Resolves a tap on the grid to a `.link` attribute in the tapped cell.
    func linkURL(at point: CGPoint) -> URL? {
        guard let cell = cell(at: point) else { return nil }
        let layout = cellLayout(at: cell.index)
        let local = CGPoint(x: point.x - cell.textRect.minX, y: point.y - cell.textRect.minY)
        let ink = layout.paintedExtent
        guard local.x >= 0, local.x <= cell.textRect.width,
              local.y >= min(ink?.top ?? 0, 0), local.y <= max(ink?.bottom ?? 0, cell.textRect.height) else {
            return nil
        }
        return layout.link(near: local)
    }

    /// The parts of the grid that show the table from `position` on, for the fade of appended text.
    /// In `cellTextView` that is the cell text from `position` on, and in `backgroundView` it is the
    /// rows after `position`'s row, below that row's bottom border. The next row draws its top
    /// border inside that row's rectangle, so that border stays shown. Returns nil if the ink of a
    /// cell reaches out of its row next to the edge between shown and new text, or across an edge
    /// between shown and new lines inside the cell, because no mask can then hide only the new ink.
    func fadeAreas(from position: TablePosition) -> (text: [CGRect], background: [CGRect])? {
        guard position.row < model.rows.count else { return ([], []) }
        let rows = position.row..<min(position.row + 2, model.rows.count)
        guard rows.allSatisfy(inkStaysInside(row:)) else { return nil }
        let top = layout.rowOrigins[position.row]
        let rowHeight = layout.rowHeights[position.row]
        var text: [CGRect] = []
        var xOffset: CGFloat = 0
        for column in 0..<model.columnCount {
            let columnWidth = layout.columnWidths[column]
            if column > position.column {
                text.append(CGRect(x: xOffset, y: top, width: columnWidth, height: rowHeight))
            } else if column == position.column, column < model.rows[position.row].count {
                let textRect = textRect(column: column, xOffset: xOffset, yOffset: top, rowHeight: rowHeight)
                guard let area = cellLayout(at: CellIndex(row: position.row, column: column)).area(
                    from: position.offset,
                    left: xOffset - textRect.minX,
                    right: xOffset + columnWidth - textRect.minX,
                    bottom: top + rowHeight - textRect.minY
                ) else { return nil }
                text += area.map { $0.offsetBy(dx: textRect.minX, dy: textRect.minY) }
            }
            xOffset += columnWidth
        }
        let below = top + rowHeight
        guard below < layout.totalHeight else { return (text, []) }
        text.append(CGRect(x: 0, y: below, width: layout.totalWidth, height: layout.totalHeight - below))
        let belowBorder = below + style.borderWidth
        let background = belowBorder < layout.totalHeight
            ? [CGRect(x: 0, y: belowBorder, width: layout.totalWidth, height: layout.totalHeight - belowBorder)]
            : []
        return (text, background)
    }

    /// The grid's bounds once the table view lays it out, which can come after the text view's
    /// own layout pass.
    var laidOutBounds: CGRect {
        CGRect(x: 0, y: 0, width: layout.totalWidth, height: layout.totalHeight)
    }

    /// Whether the ink of each cell in `row` stays between the row's top and bottom border.
    private func inkStaysInside(row: Int) -> Bool {
        let top = layout.rowOrigins[row]
        let bottom = top + layout.rowHeights[row]
        let textTop = top + style.cellPaddingVertical
        return model.rows[row].indices.allSatisfy { column in
            guard let ink = cellLayout(at: CellIndex(row: row, column: column)).inkExtent else { return true }
            return textTop + ink.top >= top && textTop + ink.bottom <= bottom
        }
    }

    /// The layout of the text of the cell at `index`, laid out the first time a tap or a fade
    /// needs it, which spares a table that is only drawn.
    private func cellLayout(at index: CellIndex) -> TableCellLayout {
        if let cached = cellLayouts[index] { return cached }
        let width = layout.columnWidths[index.column] - style.cellPaddingHorizontal * 2
        let cellLayout = TableCellLayout(text: model.rows[index.row][index.column].attributedText, width: width)
        cellLayouts[index] = cellLayout
        return cellLayout
    }

    private func cell(at point: CGPoint) -> (index: CellIndex, textRect: CGRect)? {
        for (rowIndex, row) in model.rows.enumerated() {
            let yOffset = layout.rowOrigins[rowIndex]
            let rowHeight = layout.rowHeights[rowIndex]
            guard point.y >= yOffset, point.y < yOffset + rowHeight else { continue }
            var xOffset: CGFloat = 0
            for column in 0..<model.columnCount {
                let columnWidth = layout.columnWidths[column]
                if point.x >= xOffset, point.x < xOffset + columnWidth {
                    guard column < row.count else { return nil }
                    return (
                        CellIndex(row: rowIndex, column: column),
                        textRect(column: column, xOffset: xOffset, yOffset: yOffset, rowHeight: rowHeight)
                    )
                }
                xOffset += columnWidth
            }
            return nil
        }
        return nil
    }

    private func textRect(column: Int, xOffset: CGFloat, yOffset: CGFloat, rowHeight: CGFloat) -> CGRect {
        Self.textRect(column: column, xOffset: xOffset, yOffset: yOffset, rowHeight: rowHeight, layout: layout, style: style)
    }

    private static func textRect(
        column: Int,
        xOffset: CGFloat,
        yOffset: CGFloat,
        rowHeight: CGFloat,
        layout: TableAttachmentLayout,
        style: TableAttachmentStyle
    ) -> CGRect {
        CGRect(
            x: xOffset + style.cellPaddingHorizontal,
            y: yOffset + style.cellPaddingVertical,
            width: layout.columnWidths[column] - style.cellPaddingHorizontal * 2,
            height: rowHeight - style.cellPaddingVertical * 2
        )
    }

    private static func rowBackground(isHeader: Bool, bodyRowIndex: Int, style: TableAttachmentStyle) -> UIColor {
        if isHeader {
            return style.headerBackground
        }
        return bodyRowIndex.isMultiple(of: 2) ? style.rowEvenBackground : style.rowOddBackground
    }
}

private struct CellIndex: Hashable {
    let row: Int
    let column: Int
}

/// Draws one layer of a table's grid.
private final class TableGridLayerView: UIView {
    private let drawLayer: (CGRect) -> Void

    init(draw: @escaping (CGRect) -> Void) {
        drawLayer = draw
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        drawLayer(rect)
    }
}
