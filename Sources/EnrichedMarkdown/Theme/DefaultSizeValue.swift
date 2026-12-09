import UIKit

/// A value that a theme gave a style at the default text size. The value can be nil.
///
/// A renderer scales a theme's line heights by how much each block's font grew from the default
/// text size, so a style keeps the font that the theme gave it there. If you set the style's
/// font later, the style drops the record, and the line height no longer scales.
package struct DefaultSizeValue<Value: Equatable & Sendable>: Equatable, Sendable {
    package let value: Value?

    package init(_ value: Value?) {
        self.value = value
    }
}
