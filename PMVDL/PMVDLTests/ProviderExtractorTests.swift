import XCTest
@testable import VidDL

final class ProviderExtractorTests: XCTestCase {
    func testStreamCashExtractsPlaylistFromPlayerConfig() {
        let json = #"{"vid":"abc","src":"https://cdn.streamcash.to/videos/abc/index.m3u8","typ":"application/x-mpegURL"}"#
        let encoded = Data(json.utf8).base64EncodedString()
        let html = "<html><body><script>window.__PCr='\(encoded)';</script></body></html>"
        XCTAssertEqual(
            StreamCashExtractor.playerSourceForTesting(from: html),
            "https://cdn.streamcash.to/videos/abc/index.m3u8"
        )
    }

    func testStreamCashExtractsSourceFromBareConfigAssignment() {
        let json = #"{"src":"https://cdn.streamcash.to/videos/xyz/index.m3u8"}"#
        let encoded = Data(json.utf8).base64EncodedString()
        let html = "<script>__PCr='\(encoded)'</script>"
        XCTAssertEqual(
            StreamCashExtractor.playerSourceForTesting(from: html),
            "https://cdn.streamcash.to/videos/xyz/index.m3u8"
        )
    }

    func testStreamCashSupportsItsHosts() {
        XCTAssertTrue(StreamCashExtractor.supports(URL(string: "https://streamcash.to/watch/abc")!))
        XCTAssertTrue(StreamCashExtractor.supports(URL(string: "https://www.streamcash.to/watch/abc")!))
        XCTAssertFalse(StreamCashExtractor.supports(URL(string: "https://example.com/watch/abc")!))
    }

    func testStreamCashResolutionLabels() {
        XCTAssertEqual(
            StreamCashExtractor.resolutionLabelForTesting("#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080"),
            "1080p"
        )
        XCTAssertEqual(
            StreamCashExtractor.resolutionLabelForTesting("#EXT-X-STREAM-INF:BANDWIDTH=1500000"),
            "480p"
        )
        XCTAssertEqual(StreamCashExtractor.resolutionLabelForTesting("#EXT-X-STREAM-INF:FRAME-RATE=30"), "HLS")
    }

    func testLPlaygoIsHandledByLuluStreamNotDoodStream() {
        let url = URL(string: "https://lplaygo.com/d/zejelvacm7vk")!
        XCTAssertTrue(LuluStreamExtractor.supports(url))
        XCTAssertFalse(DoodStreamExtractor.supports(url))
        // lplaygo is a LuluStream host; it must not be canonicalized to playmogo.com.
        XCTAssertNil(DoodStreamExtractor.alternatePlaymogoURLForTesting(url))
    }

    func testDoodStreamStillCanonicalizesDoodAliases() {
        let url = URL(string: "https://dood.wf/d/abc123")!
        XCTAssertEqual(
            DoodStreamExtractor.alternatePlaymogoURLForTesting(url)?.absoluteString,
            "https://playmogo.com/d/abc123"
        )
    }

    func testMy3CloudIsHandledByDoodStreamWithoutPlaymogoCanonicalization() {
        let url = URL(string: "https://my3cloud.com/d/43mopz4961s3")!
        XCTAssertTrue(DoodStreamExtractor.supports(url))
        XCTAssertTrue(DoodStreamExtractor.isCloudCdnMirrorHost("my3cloud.com"))
        XCTAssertNil(DoodStreamExtractor.alternatePlaymogoURLForTesting(url))
    }

    func testLulustShortAliasIsHandledByLuluStream() {
        XCTAssertTrue(LuluStreamExtractor.supports(URL(string: "https://lulust.com/coz3u70kqjzn")!))
        XCTAssertFalse(DoodStreamExtractor.supports(URL(string: "https://lulust.com/coz3u70kqjzn")!))
    }

    func testStreamCashCdnPlaylistRoutesToHLSInsteadOfWatchPageExtractor() {
        let cdn = URL(string: "https://cdn.streamcash.to/videos/2OgK0zZqnG/index.m3u8")!
        XCTAssertFalse(StreamCashExtractor.supports(cdn))
        XCTAssertTrue(M3U8Extractor.supports(cdn))
        XCTAssertTrue(ScraperEngine.findExtractor(for: cdn) == M3U8Extractor.self)
        XCTAssertEqual(LustreAgentProvider.identifier(for: cdn.absoluteString), "streamCash")

        let watch = URL(string: "https://streamcash.to/watch/2OgK0zZqnG")!
        XCTAssertTrue(StreamCashExtractor.supports(watch))
        XCTAssertTrue(ScraperEngine.findExtractor(for: watch) == StreamCashExtractor.self)
    }

    func testLuplayluCanonicalHostIsHandledByLuluStream() {
        // lplaygo.com/lulustream.com 301 to luplaylu.com; it is the current canonical host and
        // the codes on the feed live there.
        let url = URL(string: "https://luplaylu.com/d/zw3rwyfrbluv")!
        XCTAssertTrue(LuluStreamExtractor.supports(url))
        XCTAssertFalse(DoodStreamExtractor.supports(url))
        XCTAssertEqual(LustreAgentProvider.identifier(for: url.absoluteString), "luluStream")
    }

    func testLuluStreamPageHostsTryUrlHostThenDirectServingMirror() {
        let hosts = LuluStreamExtractor.pageHostsForTesting(URL(string: "https://luplaylu.com/d/zw3rwyfrbluv")!)
        XCTAssertEqual(hosts.first, "luplaylu.com")
        // luluvido serves the wrapper directly, while lplaygo/lulustream 301 between each other.
        XCTAssertEqual(hosts.dropFirst().first, "luluvido.com")
        XCTAssertTrue(hosts.contains("lplaygo.com"))
    }

    func testLuluStreamShortAliasUsesDirectServingMirrorFirst() {
        let hosts = LuluStreamExtractor.pageHostsForTesting(URL(string: "https://lulust.com/coz3u70kqjzn")!)
        XCTAssertEqual(hosts.first, "luluvido.com")
    }
}
