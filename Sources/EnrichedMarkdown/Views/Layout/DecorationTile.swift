import UIKit

/// The part of a text view that its decoration views cover while it sits in
/// a scroll view.
///
/// Two full-height decoration bitmaps cost hundreds of megabytes on a long
/// document and a full repaint per display, so the decorations cover a tile
/// around the visible region instead. A tile is kept until the region leaves
/// it or the tile outgrows its budget.
///
/// A scroll made inside an animation reports only where it ends, while the
/// screen shows every offset on the way there. Such a scroll gets a tile that
/// spans the region it starts from and the one it ends at, kept until the
/// animation is over, unless that span is more than twice the budget.
struct DecorationTile {
    /// Points drawn beyond the visible region on each side, so ordinary
    /// scrolling reuses a tile and a re-tile happens once per margin.
    static let margin: CGFloat = 600

    /// The frame both decoration views have.
    private(set) var frame: CGRect = .zero

    /// The visible region the last move covered.
    private var lastVisible: CGRect = .null

    /// The media time until which a tile that spans an animated scroll is
    /// kept whatever its size.
    private var spanKeptUntil: CFTimeInterval = 0

    /// Moves the tile to cover the visible region of a text view.
    ///
    /// - Parameters:
    ///   - visible: The part of the text view that its scroll view shows, or
    ///     nil when it is in no scroll view.
    ///   - bounds: The text view's bounds.
    ///   - animationDuration: The duration of the animation the move happens
    ///     in, or zero outside one.
    ///   - now: The current media time.
    /// - Returns: Whether the frame changed.
    mutating func move(
        showing visible: CGRect?,
        in bounds: CGRect,
        animationDuration: TimeInterval,
        now: CFTimeInterval
    ) -> Bool {
        let next = nextFrame(showing: visible, in: bounds, animationDuration: animationDuration, now: now)
        guard next != frame else { return false }
        frame = next
        return true
    }

    private mutating func nextFrame(
        showing visible: CGRect?,
        in bounds: CGRect,
        animationDuration: TimeInterval,
        now: CFTimeInterval
    ) -> CGRect {
        guard let visible else { return bounds }
        // Off screen, or not laid out yet: nothing to show until that changes.
        guard !visible.isEmpty else { return frame }
        let previous = lastVisible
        lastVisible = visible

        let budget = visible.height + Self.margin * 2
        if frame.contains(visible), frame.height <= budget || now < spanKeptUntil {
            return frame.intersection(bounds)
        }
        if animationDuration > 0, !previous.isNull {
            let span = Self.tile(around: visible.union(previous), in: bounds)
            if span.height <= budget * 2 {
                spanKeptUntil = now + animationDuration
                return span
            }
        }
        return Self.tile(around: visible, in: bounds)
    }

    private static func tile(around region: CGRect, in bounds: CGRect) -> CGRect {
        region.insetBy(dx: 0, dy: -margin).integral.intersection(bounds)
    }
}
