import UIKit

/// Abstraction over image fetching so consumers of attachments can inject
/// a stub in tests and previews instead of hitting the network.
///
/// The completion runs on the main queue, except a cache hit, which completes
/// synchronously on the calling queue.
protocol ImageDownloading: AnyObject {
    func download(url: String, headers: [String: String], completion: @escaping (UIImage?) -> Void)

    /// Loads the image at `source` from the URL that `resolver` answers, or
    /// completes with the notice it answers instead.
    func load(
        source: String,
        headers: [String: String],
        resolver: any MarkdownImageSourceResolver,
        completion: @escaping (ImageLoadResult) -> Void
    )
}

/// How loading an image that a resolver decides ends.
enum ImageLoadResult {
    /// The image, or nil when it did not load.
    case image(UIImage?)
    /// The text the resolver shows in place of the image.
    case notice(String)
}

final class ImageDownloader: ImageDownloading {
    static let shared = ImageDownloader()

    private let session: URLSession
    /// No URL cache: it keys by URL alone and would mix header sets.
    private let headerSession: URLSession
    /// Images that a resolver's URLs loaded, stored under the source the
    /// markdown gives, so a URL signed again finds them. It is apart from the
    /// session's cache, so an image cached while no resolver was installed
    /// never shows without the resolver's answer. It opens on the first
    /// resolved load, so an app without a resolver never creates it.
    private let resolvedCache: () -> URLCache
    private var inFlightRequests: [String: [(UIImage?) -> Void]] = [:]
    /// Loads waiting on a resolver's answer, apart per resolver, so a view
    /// never takes the answer of a resolver it does not have.
    private var inFlightResolutions: [ResolutionKey: [(ImageLoadResult) -> Void]] = [:]
    /// Notices that resolvers answered, so a render shows them as at once as
    /// a cached image. Each holds only for the resolver that answered it.
    private let notices: NSCache<NSString, ResolvedNotice> = {
        let cache = NSCache<NSString, ResolvedNotice>()
        cache.countLimit = 200
        return cache
    }()
    private let lock = NSLock()

    private static let sharedResolvedCache = URLCache(
        memoryCapacity: 0,
        diskCapacity: 100 * 1024 * 1024,
        directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("EnrichedMarkdownResolvedImages", isDirectory: true)
    )

    private convenience init() {
        self.init(
            sessionCache: URLCache(
                memoryCapacity: 10 * 1024 * 1024,
                diskCapacity: 100 * 1024 * 1024
            ),
            resolvedCache: { ImageDownloader.sharedResolvedCache }
        )
    }

    /// - Parameter protocolClasses: Replaces the sessions' protocol classes,
    ///   so tests can answer requests. Nil keeps the system's.
    init(sessionCache: URLCache, resolvedCache: @escaping () -> URLCache, protocolClasses: [AnyClass]? = nil) {
        session = URLSession(configuration: Self.makeConfiguration(cache: sessionCache, protocolClasses: protocolClasses))
        headerSession = URLSession(configuration: Self.makeConfiguration(cache: nil, protocolClasses: protocolClasses))
        self.resolvedCache = resolvedCache
    }

    private static func makeConfiguration(cache: URLCache?, protocolClasses: [AnyClass]?) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = cache
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        if let protocolClasses {
            configuration.protocolClasses = protocolClasses
        }
        return configuration
    }

    func download(url: String, headers: [String: String], completion: @escaping (UIImage?) -> Void) {
        guard !url.isEmpty else {
            completion(nil)
            return
        }

        let headers = ImageCacheKey.normalizedHeaders(headers)
        let requestKey = ImageCacheKey.requestKey(url: url, headers: headers)
        if let cached = MarkdownImageAttachment.originalImageCache.object(forKey: requestKey as NSString) {
            completion(cached)
            return
        }

        lock.lock()
        if var existing = inFlightRequests[requestKey] {
            existing.append(completion)
            inFlightRequests[requestKey] = existing
            lock.unlock()
            return
        }
        inFlightRequests[requestKey] = [completion]
        lock.unlock()

        let scheme = URLComponents(string: url)?.scheme?.lowercased()
        guard scheme == "http" || scheme == "https" else {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let image = LocalImageLoader.load(url)
                self?.cacheAndDispatch(image, for: requestKey)
            }
            return
        }

        guard let requestURL = URL(string: url) else {
            dispatchCallbacks(for: requestKey, image: nil)
            return
        }

        var request = URLRequest(url: requestURL)
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let taskSession = headers.isEmpty ? session : headerSession
        taskSession.dataTask(with: request) { [weak self] data, _, error in
            let image = (data != nil && error == nil) ? data.flatMap { ImageDecoder.decodeDownsampled($0) } : nil
            self?.cacheAndDispatch(image, for: requestKey)
        }.resume()
    }

    private func cacheAndDispatch(_ image: UIImage?, for requestKey: String) {
        if let image {
            MarkdownImageAttachment.originalImageCache.setObject(
                image,
                forKey: requestKey as NSString,
                cost: image.byteCost
            )
        }
        dispatchCallbacks(for: requestKey, image: image)
    }

    private func dispatchCallbacks(for requestKey: String, image: UIImage?) {
        lock.lock()
        let callbacks = inFlightRequests.removeValue(forKey: requestKey) ?? []
        lock.unlock()
        DispatchQueue.main.async {
            callbacks.forEach { $0(image) }
        }
    }

    /// The completion runs on the main queue, except a hit in the memory
    /// cache or a notice the resolver already answered, which completes
    /// synchronously on the calling queue.
    func load(
        source: String,
        headers: [String: String],
        resolver: any MarkdownImageSourceResolver,
        completion: @escaping (ImageLoadResult) -> Void
    ) {
        guard !source.isEmpty else {
            completion(.image(nil))
            return
        }

        let headers = ImageCacheKey.normalizedHeaders(headers)
        let requestKey = ImageCacheKey.resolvedRequestKey(url: source, headers: headers)
        if let cached = MarkdownImageAttachment.resolvedImageCache.object(forKey: requestKey as NSString) {
            completion(.image(cached))
            return
        }

        let key = ResolutionKey(resolver: ObjectIdentifier(resolver), requestKey: requestKey)
        if let notice = notices.object(forKey: key.description as NSString), notice.resolver === resolver {
            completion(.notice(notice.text))
            return
        }

        lock.lock()
        if var existing = inFlightResolutions[key] {
            existing.append(completion)
            inFlightResolutions[key] = existing
            lock.unlock()
            return
        }
        inFlightResolutions[key] = [completion]
        lock.unlock()

        // The resolved cache keys by URL alone, so it serves only requests without headers.
        let cacheRequest = headers.isEmpty ? Self.networkRequest(for: source) : nil
        Task {
            if let cacheRequest,
               let cached = resolvedCache().cachedResponse(for: cacheRequest),
               let image = ImageDecoder.decodeDownsampled(cached.data) {
                finishResolution(.image(image), for: key)
                return
            }
            switch await resolver.imageSource(for: source) {
            case .notice(let text):
                notices.setObject(ResolvedNotice(resolver: resolver, text: text), forKey: key.description as NSString)
                finishResolution(.notice(text), for: key)
            case .url(let url):
                let image = await fetch(url, headers: headers, storingUnder: cacheRequest)
                finishResolution(.image(image), for: key)
            }
        }
    }

    private func fetch(_ url: URL, headers: [String: String], storingUnder cacheRequest: URLRequest?) async -> UIImage? {
        guard Self.networkRequest(for: url.absoluteString) != nil else {
            return LocalImageLoader.load(url.absoluteString)
        }
        var request = URLRequest(url: url)
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let (data, response) = try? await headerSession.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let image = ImageDecoder.decodeDownsampled(data) else {
            return nil
        }
        let cacheControl = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
        if let cacheRequest, !cacheControl.contains("no-store") {
            resolvedCache().storeCachedResponse(CachedURLResponse(response: response, data: data), for: cacheRequest)
        }
        return image
    }

    private func finishResolution(_ result: ImageLoadResult, for key: ResolutionKey) {
        if case .image(let image?) = result {
            MarkdownImageAttachment.resolvedImageCache.setObject(image, forKey: key.requestKey as NSString, cost: image.byteCost)
        }
        lock.lock()
        let callbacks = inFlightResolutions.removeValue(forKey: key) ?? []
        lock.unlock()
        DispatchQueue.main.async {
            callbacks.forEach { $0(result) }
        }
    }

    private struct ResolutionKey: Hashable, CustomStringConvertible {
        let resolver: ObjectIdentifier
        let requestKey: String

        var description: String {
            "\(resolver)|\(requestKey)"
        }
    }

    /// A notice and the resolver that answered it, which a later resolver at
    /// the same address is not.
    private final class ResolvedNotice {
        weak var resolver: AnyObject?
        let text: String

        init(resolver: AnyObject, text: String) {
            self.resolver = resolver
            self.text = text
        }
    }

    /// A request for `source` when it is an http or https URL.
    private static func networkRequest(for source: String) -> URLRequest? {
        guard let url = URL(string: source),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return URLRequest(url: url)
    }
}
