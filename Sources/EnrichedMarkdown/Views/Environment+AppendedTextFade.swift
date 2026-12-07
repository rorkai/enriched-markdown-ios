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
    /// Fades in the text that a new render adds to the end of a document, as when markdown
    /// streams in a chunk at a time, instead of showing each chunk at once. The first render
    /// and renders that add nothing show at once.
    func markdownFadesInAppendedText(_ isEnabled: Bool = true) -> some View {
        environment(\.markdownFadesInAppendedText, isEnabled)
    }
}
