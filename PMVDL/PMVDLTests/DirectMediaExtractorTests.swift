import XCTest
@testable import VidDL

final class DirectMediaExtractorTests: XCTestCase {
    private let signedURL = "https://ev.phncdn.com/videos/202406/28/454453191/1080P_4000K_454453191.mp4?validfrom=1795672764&validto=1795679964&rate=50000k&burst=50000k&ip=76.33.110.168&ipa=1&hash=tJVgGuXXGzz2yL%2BD3yGskCvdqQo%3D"

    func testSupportsSignedMediaLinks() throws {
        let url = try XCTUnwrap(URL(string: signedURL))
        XCTAssertTrue(DirectMediaExtractor.supports(url))
        XCTAssertFalse(YtDlpExtractor.supports(url), "yt-dlp must not treat a media file as a webpage")
    }

    func testScraperEngineRoutesMediaLinkToDirectHandler() throws {
        let url = try XCTUnwrap(URL(string: signedURL))
        XCTAssertTrue(ScraperEngine.findExtractor(for: url) == DirectMediaExtractor.self)
    }

    func testExtractsSingleDirectQualityWithRequiredHeaders() async throws {
        let url = try XCTUnwrap(URL(string: signedURL))
        let source = try await DirectMediaExtractor.extract(fromHTML: "", url: url)

        XCTAssertEqual(source.mp4, signedURL)
        XCTAssertEqual(source.hls.count, 1)
        XCTAssertEqual(source.siteName, "PornHub")
        XCTAssertEqual(source.hls.first?.kind, .direct)
        XCTAssertEqual(source.hls.first?.label, "1080p MP4")
        XCTAssertEqual(source.hls.first?.headers?["Referer"], "https://www.pornhub.com/")
        XCTAssertNotNil(source.hls.first?.headers?["User-Agent"])
        XCTAssertEqual(source.downloadableSourceCount, 2)
    }

    func testPageURLIsNotTreatedAsMedia() throws {
        let page = try XCTUnwrap(URL(string: "https://www.pornhub.com/view_video.php?viewkey=454453191"))
        XCTAssertFalse(DirectMediaExtractor.supports(page))
        XCTAssertTrue(YtDlpExtractor.supports(page))
    }

    func testDirectLinkAssistedResolutionRequiresMediaSourcePage() throws {
        let resolution = LustreAgentAssistedResolution.directLink(
            mediaURLString: signedURL,
            headers: ["Referer": "https://www.pornhub.com/"],
            isHLS: false,
            title: "Video",
            sourcePageURL: signedURL
        )
        XCTAssertEqual(resolution?.mediaKind, .direct)

        let pageJob = LustreAgentAssistedResolution.directLink(
            mediaURLString: signedURL,
            headers: nil,
            isHLS: false,
            title: "Video",
            sourcePageURL: "https://www.pornhub.com/view_video.php?viewkey=454453191"
        )
        XCTAssertNil(pageJob, "Page-based jobs must keep their provider resolution")
    }

    /// End-to-end check of the app-side pipeline: a direct media link must resolve as a direct
    /// download and be handed to the Agent verbatim, instead of being re-fed to yt-dlp as a page.
    func testResolverClassifiesMediaLinkAsDirectDownload() async throws {
        let url = try XCTUnwrap(URL(string: signedURL))
        let source = try await DirectMediaExtractor.extract(fromHTML: "", url: url)
        let result = ExtractResult(url: signedURL, source: source, error: nil)

        let resolution = try await DownloadResolver.resolve(
            requestedUrl: signedURL,
            in: [result],
            preferredQualityLabel: "1080p MP4"
        )

        XCTAssertEqual(resolution.mediaKind, .direct)
        XCTAssertEqual(resolution.finalUrl, signedURL)
        XCTAssertEqual(resolution.headers?["Referer"], "https://www.pornhub.com/")

        let assisted = LustreAgentAssistedResolution.directLink(
            mediaURLString: resolution.finalUrl,
            headers: resolution.headers,
            isHLS: resolution.mediaKind == .hls,
            title: resolution.title,
            sourcePageURL: resolution.result.url
        )
        XCTAssertEqual(assisted?.mediaURL.absoluteString, signedURL)
        XCTAssertEqual(assisted?.mediaKind, .direct)
    }

    func testDirectProviderResolvedHandsOverBareHLSAndYtDlpProgressiveMedia() throws {
        let hlsURL = "https://s10-s501740.97bf1.com/hls/bKgOttQk34jq4PQ3z1M23Mrx5BAXNZrV/index_1280x720.m3u8"
        let hls = try XCTUnwrap(LustreAgentAssistedResolution.directProviderResolved(
            mediaURLString: hlsURL,
            sourcePageURL: hlsURL,
            headers: nil,
            isHLS: true,
            title: "index_1280x720.m3u8",
            resolutionMethod: "Direct stream",
            provider: "direct"
        ))
        XCTAssertEqual(hls.mediaURL.absoluteString, hlsURL)
        XCTAssertEqual(hls.mediaKind, .hls)

        let mp4 = "https://s313.pornone.com/vid2/token/1797701963/33/279922833/279922833_1920x1080_4000k.mp4?lang=en"
        let progressive = try XCTUnwrap(LustreAgentAssistedResolution.directProviderResolved(
            mediaURLString: mp4,
            sourcePageURL: "https://pornone.com/threesome/persia-paradise-and-juicy-juice/279922833/",
            headers: ["Referer": "https://pornone.com/"],
            isHLS: false,
            title: "Persia Paradise",
            resolutionMethod: "yt-dlp",
            provider: "direct"
        ))
        XCTAssertEqual(progressive.mediaURL.absoluteString, mp4)
        XCTAssertEqual(progressive.mediaKind, .direct)

        XCTAssertNil(LustreAgentAssistedResolution.directProviderResolved(
            mediaURLString: mp4,
            sourcePageURL: "https://pornone.com/threesome/persia-paradise-and-juicy-juice/279922833/",
            headers: nil,
            isHLS: false,
            title: nil,
            resolutionMethod: nil,
            provider: "luluStream"
        ))
        XCTAssertNil(LustreAgentAssistedResolution.directProviderResolved(
            mediaURLString: "https://pornone.com/threesome/persia-paradise-and-juicy-juice/279922833/",
            sourcePageURL: "https://pornone.com/threesome/persia-paradise-and-juicy-juice/279922833/",
            headers: nil,
            isHLS: false,
            title: nil,
            resolutionMethod: nil,
            provider: "direct"
        ))
    }
}
