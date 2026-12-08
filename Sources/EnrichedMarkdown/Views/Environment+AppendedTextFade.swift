import SwiftUI

private struct MarkdownAppendedTextFadeKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var markdownFadesInAppendedText: Bool {
        get { self[MarkdownAppendedTextFadeKey.self] }
        set { self[MarkdownAppendedTextFadeKey.self] = newValue }
    }
}

public extension View {
    /// Fades in the text that each render adds to the end of the document, as when markdown
    /// streams in. If the new markdown does not start with the previous markdown, the text
    /// shows at once. So does an addition of more than 500 characters or 150 color runs, and
    /// text added to a paragraph longer than 2,000 characters.
    func markdownFadesInAppendedText(_ isEnabled: Bool = true) -> some View {
        environment(\.markdownFadesInAppendedText, isEnabled)
    }
}
