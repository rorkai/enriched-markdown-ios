import UIKit

/// The part of a text view that its decoration views cover while it sits in
/// a scroll view.
///
/// Two full-height decoration bitmaps cost hundreds of megabytes on a long
/// document and a full repaint per display, so the decorations cover a tile
/// around the visible region instead. A tile is kept until the region leaves
/// it or the tile outgrows its budget.
struct DecorationTile {
    /// Points drawn beyond the visible region on each side, so ordinary
    /// scrolling reuses a tile and a re-tile happens once per margin.
    static let margin: CGFloat = 600

    /// The frame both decoration views have.
    private(set) var frame: CGRect = .zero

    /// Moves the tile to cover the visible region of a text view.
    ///
    /// - Parameters:
    ///   - visible: The part of the text view that its scroll view shows, or
    ///     nil when it is in no scroll view.
    ///   - bounds: The text view's bounds.
    /// - Returns: Whether the frame changed.
    mutating func move(showing visible: CGRect?, in bounds: CGRect) -> Bool {
        let next = nextFrame(showing: visible, in: bounds)
        guard next != frame else { return false }
        frame = next
        return true
    }

    private func nextFrame(showing visible: CGRect?, in bounds: CGRect) -> CGRect {
        guard let visible else { return bounds }
        // Off screen, or not laid out yet: nothing to show until that changes.
        guard !visible.isEmpty else { return frame }
        if frame.contains(visible), frame.height <= visible.height + Self.margin * 2 {
            return frame.intersection(bounds)
        }
        return visible.insetBy(dx: 0, dy: -Self.margin).integral.intersection(bounds)
    }
}
