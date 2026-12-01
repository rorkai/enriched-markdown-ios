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
    /// Renders a document on the main thread while its view has nothing to show, so it lays
    /// out at its real size from the first frame instead of growing once a background render
    /// lands. That is the first evaluation, and any evaluation after the markdown was blank.
    /// Later changes to a view that shows a document still render in the background.
    func markdownRendersFirstFrameSynchronously(_ isEnabled: Bool = true) -> some View {
        environment(\.markdownRendersFirstFrameSynchronously, isEnabled)
    }
}
