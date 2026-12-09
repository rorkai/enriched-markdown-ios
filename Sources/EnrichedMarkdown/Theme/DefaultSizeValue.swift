import UIKit

/// A value that a theme gave a style at the default text size. The value can be nil.
///
/// A renderer scales a theme's line heights by how much each block's font grew from the default
/// text size, so a style keeps the font that the theme gave it there. It keeps the line height
/// too, because the theme has already scaled a line height that differs there. If you set the
/// style's font or line height later, the style drops that record.
package struct DefaultSizeValue<Value: Equatable & Sendable>: Equatable, Sendable {
    package let value: Value?

    package init(_ value: Value?) {
        self.value = value
    }
}
