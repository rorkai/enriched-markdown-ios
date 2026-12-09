import Foundation

/// What a view shows for a markdown image, as a `MarkdownImageSourceResolver` answers.
public enum MarkdownImageSource: Equatable, Sendable {
    /// Loads the image from this URL.
    case url(URL)
    /// Loads nothing and shows this text after an image-off symbol, in place of the image.
    case notice(String)
}

/// Decides, for each markdown image, the URL that loads it or the notice that
/// replaces it. Install one with `.markdownImageSourceResolver(_:)`.
///
/// An image keeps its placeholder while the answer is pending. The image that
/// a returned URL loads is cached under the source as written, so the URL may
/// differ between answers, such as a signed URL that expires, as long as it
/// loads the same image. A source whose image is already cached shows without
/// a call. A notice holds for as long as the resolver that answered it, so a
/// source is asked again only under another resolver.
///
/// A view re-renders when the resolver changes, and resolvers compare by
/// identity, so keep one instance for as long as its answers hold.
public protocol MarkdownImageSourceResolver: AnyObject, Sendable {
    /// Returns what to show for the image whose source the markdown gives.
    ///
    /// - Parameter source: The image's URL or path as the markdown writes it.
    func imageSource(for source: String) async -> MarkdownImageSource
}

/// A resolver held by its identity, so render inputs that carry one stay
/// `Equatable`.
struct MarkdownImageSourceResolverReference: Equatable {
    var resolver: (any MarkdownImageSourceResolver)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.resolver.map(ObjectIdentifier.init) == rhs.resolver.map(ObjectIdentifier.init)
    }
}
