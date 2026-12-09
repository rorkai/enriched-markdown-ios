import UIKit
import XCTest
@testable import EnrichedMarkdown

/// Answers every request with the same small PNG and records the URLs asked for.
private final class StubImageProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var requested: [URL] = []
    private static let body = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    }

    static var requestedURLs: [URL] {
        lock.withLock { requested }
    }

    static func reset() {
        lock.withLock { requested = [] }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "image/png", "Cache-Control": url.query == "no-store" ? "no-store" : "max-age=60"]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.lock.withLock { Self.requested.append(url) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class ImageSourceResolverTests: XCTestCase {
    private var resolvedCacheDirectory: URL!

    override func setUp() {
        super.setUp()
        StubImageProtocol.reset()
        resolvedCacheDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: resolvedCacheDirectory)
        super.tearDown()
    }

    private func makeDownloader(sessionCache: URLCache = URLCache(memoryCapacity: 0, diskCapacity: 0)) -> ImageDownloader {
        let resolvedCache = URLCache(memoryCapacity: 0, diskCapacity: 10 * 1024 * 1024, directory: resolvedCacheDirectory)
        return ImageDownloader(
            sessionCache: sessionCache,
            resolvedCache: { resolvedCache },
            protocolClasses: [StubImageProtocol.self]
        )
    }

    private func load(
        _ source: String,
        with downloader: ImageDownloader,
        resolver: any MarkdownImageSourceResolver
    ) -> ImageLoadResult? {
        let finished = expectation(description: "load finished")
        var result: ImageLoadResult?
        downloader.load(source: source, headers: [:], resolver: resolver) {
            result = $0
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        return result
    }

    private func forgetDecodedImage(of source: String) {
        MarkdownImageAttachment.resolvedImageCache.removeObject(forKey: ImageCacheKey.resolvedRequestKey(url: source, headers: [:]) as NSString)
    }

    func testNoticeAnswerShowsTheNoticeWithoutARequest() {
        let source = "https://untrusted.example/\(#function).png"

        let result = load(source, with: makeDownloader(), resolver: StubImageSourceResolver(.notice("Blocked")))

        guard case .notice("Blocked") = result else { return XCTFail("Expected the notice, got \(String(describing: result))") }
        XCTAssertEqual(StubImageProtocol.requestedURLs, [])
    }

    func testNoticeHoldsForTheResolverThatAnsweredIt() {
        let source = "https://untrusted.example/\(#function).png"
        let resolver = StubImageSourceResolver(.notice("Blocked"))
        let downloader = makeDownloader()
        _ = load(source, with: downloader, resolver: resolver)
        var again: ImageLoadResult?

        downloader.load(source: source, headers: [:], resolver: resolver) { again = $0 }
        let laterResolver = StubImageSourceResolver(.notice("Still blocked"))
        let later = load(source, with: downloader, resolver: laterResolver)

        guard case .notice("Blocked") = again else { return XCTFail("Expected the kept notice, got \(String(describing: again))") }
        guard case .notice("Still blocked") = later else { return XCTFail("Expected a new answer, got \(String(describing: later))") }
        XCTAssertEqual(resolver.askedSources, [source])
    }

    func testResolverKeepsItsNoticeAfterAnotherLoadsTheImage() throws {
        let source = "https://cdn.example/\(#function).png"
        let blocking = StubImageSourceResolver(.notice("Blocked"))
        let downloader = makeDownloader()
        _ = load(source, with: downloader, resolver: blocking)
        _ = load(source, with: downloader, resolver: StubImageSourceResolver(.url(try XCTUnwrap(URL(string: source)))))

        let again = load(source, with: downloader, resolver: blocking)

        guard case .notice("Blocked") = again else { return XCTFail("Expected the kept notice, got \(String(describing: again))") }
    }

    func testPendingAnswerWinsOverAnImageAnotherResolverLoaded() throws {
        let source = "https://cdn.example/\(#function).png"
        let pending = GatedImageSourceResolver()
        let downloader = makeDownloader()
        let finished = expectation(description: "both loads under the pending resolver finished")
        finished.expectedFulfillmentCount = 2
        var results: [ImageLoadResult] = []
        downloader.load(source: source, headers: [:], resolver: pending) {
            results.append($0)
            finished.fulfill()
        }
        _ = load(source, with: downloader, resolver: StubImageSourceResolver(.url(try XCTUnwrap(URL(string: source)))))

        downloader.load(source: source, headers: [:], resolver: pending) {
            results.append($0)
            finished.fulfill()
        }
        pending.answer(.notice("Blocked"))
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(results.count, 2)
        for result in results {
            guard case .notice("Blocked") = result else { return XCTFail("Expected the notice, got \(result)") }
        }
    }

    func testResolvedImageIsKeptUnderTheSourceForTheNextURL() throws {
        let source = "https://api.example/media/\(#function).png"
        let firstURL = try XCTUnwrap(URL(string: "https://storage.example/\(#function).png?signature=1"))
        let secondURL = try XCTUnwrap(URL(string: "https://storage.example/\(#function).png?signature=2"))
        let downloader = makeDownloader()

        guard case .image(.some) = load(source, with: downloader, resolver: StubImageSourceResolver(.url(firstURL))) else {
            return XCTFail("Expected the image from the first URL")
        }
        forgetDecodedImage(of: source)
        let laterResolver = StubImageSourceResolver(.url(secondURL))
        guard case .image(.some) = load(source, with: downloader, resolver: laterResolver) else {
            return XCTFail("Expected the cached image")
        }

        XCTAssertEqual(StubImageProtocol.requestedURLs, [firstURL])
        XCTAssertEqual(laterResolver.askedSources, [])
    }

    func testSourceSpelledLikeAResolvedKeyLoadsNothingResolved() throws {
        let source = "https://api.example/media/\(#function).png"
        let url = try XCTUnwrap(URL(string: "https://storage.example/\(#function).png"))
        let downloader = makeDownloader()
        guard case .image(.some) = load(source, with: downloader, resolver: StubImageSourceResolver(.url(url))) else {
            return XCTFail("Expected the image")
        }
        let downloaded = expectation(description: "downloaded without a resolver")
        var image: UIImage?

        downloader.download(url: ImageCacheKey.resolvedRequestKey(url: source, headers: [:]), headers: [:]) {
            image = $0
            downloaded.fulfill()
        }
        wait(for: [downloaded], timeout: 5)

        XCTAssertNil(image)
    }

    func testLoadsOfOneSourceShareOneAnswerAndOneRequest() throws {
        let source = "https://api.example/media/\(#function).png"
        let url = try XCTUnwrap(URL(string: "https://storage.example/\(#function).png"))
        let resolver = StubImageSourceResolver(.url(url))
        let downloader = makeDownloader()
        let finished = expectation(description: "both loads finished")
        finished.expectedFulfillmentCount = 2

        for _ in 0..<2 {
            downloader.load(source: source, headers: [:], resolver: resolver) { result in
                if case .image(.some) = result { finished.fulfill() }
            }
        }
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(resolver.askedSources, [source])
        XCTAssertEqual(StubImageProtocol.requestedURLs, [url])
    }

    func testLoadsOfOneSourceUnderTwoResolversGetTheirOwnAnswers() throws {
        let source = "https://cdn.example/\(#function).png"
        let url = try XCTUnwrap(URL(string: source))
        let allowing = StubImageSourceResolver(.url(url))
        let blocking = StubImageSourceResolver(.notice("Blocked"))
        let downloader = makeDownloader()
        let finished = expectation(description: "both loads finished")
        finished.expectedFulfillmentCount = 2
        var allowed: ImageLoadResult?
        var blocked: ImageLoadResult?

        downloader.load(source: source, headers: [:], resolver: allowing) {
            allowed = $0
            finished.fulfill()
        }
        downloader.load(source: source, headers: [:], resolver: blocking) {
            blocked = $0
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        guard case .image(.some) = allowed else { return XCTFail("Expected the image, got \(String(describing: allowed))") }
        guard case .notice("Blocked") = blocked else { return XCTFail("Expected the notice, got \(String(describing: blocked))") }
        XCTAssertEqual(blocking.askedSources, [source])
    }

    func testResponseMarkedNoStoreIsNotKeptForTheNextLoad() throws {
        let source = "https://api.example/media/\(#function).png"
        let url = try XCTUnwrap(URL(string: "https://storage.example/\(#function).png?no-store"))
        let downloader = makeDownloader()

        guard case .image(.some) = load(source, with: downloader, resolver: StubImageSourceResolver(.url(url))) else {
            return XCTFail("Expected the image")
        }
        forgetDecodedImage(of: source)
        let laterResolver = StubImageSourceResolver(.notice("Expired"))
        let result = load(source, with: downloader, resolver: laterResolver)

        guard case .notice("Expired") = result else { return XCTFail("Expected the notice, got \(String(describing: result))") }
        XCTAssertEqual(laterResolver.askedSources, [source])
    }

    func testImageCachedWithoutAResolverStillWaitsForTheResolver() throws {
        let source = "https://untrusted.example/\(#function).png"
        let downloader = makeDownloader(sessionCache: URLCache(memoryCapacity: 10 * 1024 * 1024, diskCapacity: 0))
        let downloaded = expectation(description: "downloaded without a resolver")
        downloader.download(url: source, headers: [:]) { image in
            XCTAssertNotNil(image)
            downloaded.fulfill()
        }
        wait(for: [downloaded], timeout: 5)

        let result = load(source, with: downloader, resolver: StubImageSourceResolver(.notice("Blocked")))

        guard case .notice("Blocked") = result else { return XCTFail("Expected the notice, got \(String(describing: result))") }
    }
}
