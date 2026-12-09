import SwiftUI

private struct MarkdownImageSourceResolverKey: EnvironmentKey {
    static let defaultValue: (any MarkdownImageSourceResolver)? = nil
}

public extension EnvironmentValues {
    var markdownImageSourceResolver: (any MarkdownImageSourceResolver)? {
        get { self[MarkdownImageSourceResolverKey.self] }
        set { self[MarkdownImageSourceResolverKey.self] = newValue }
    }
}

public extension View {
    /// Asks `resolver` what to show for each markdown image, the URL that
    /// loads it or a notice that replaces it. Without one, every image loads
    /// from its source as written.
    func markdownImageSourceResolver(_ resolver: (any MarkdownImageSourceResolver)?) -> some View {
        environment(\.markdownImageSourceResolver, resolver)
    }
}
