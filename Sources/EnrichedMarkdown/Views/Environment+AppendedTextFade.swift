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
    /// streams in. If the new markdown does not start with the previous markdown, or Reduce
    /// Motion is on, the text shows at once.
    func markdownFadesInAppendedText(_ isEnabled: Bool = true) -> some View {
        environment(\.markdownFadesInAppendedText, isEnabled)
    }
}
