import SwiftUI

private struct MarkdownFirstFrameRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var markdownRendersFirstFrameSynchronously: Bool {
        get { self[MarkdownFirstFrameRenderingKey.self] }
        set { self[MarkdownFirstFrameRenderingKey.self] = newValue }
    }
}

public extension View {
    /// Renders a document on the main thread the first time its view is evaluated, so it lays
    /// out at its real size from the first frame instead of growing once a background render
    /// lands. Later changes to the same view still render in the background.
    func markdownRendersFirstFrameSynchronously(_ isEnabled: Bool = true) -> some View {
        environment(\.markdownRendersFirstFrameSynchronously, isEnabled)
    }
}
