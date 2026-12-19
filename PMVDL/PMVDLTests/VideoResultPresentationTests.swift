import XCTest
@testable import VidDL

final class VideoResultPresentationTests: XCTestCase {
    private func makeResults() -> [ExtractResult] {
        [
            ExtractResult(
                url: "https://example.test/one",
                source: VideoSource(mp4: "https://cdn.example.test/one.mp4", hls: [], title: "One"),
                error: nil
            ),
            ExtractResult(
                url: "https://example.test/two",
                source: nil,
                error: "Failed two"
            ),
            ExtractResult(
                url: "https://example.test/three",
                source: nil,
                error: "Failed three"
            )
        ]
    }

    func testMP4SourceProducesMP4Choice() {
        let source = VideoSource(mp4: "https://cdn.example.test/video.mp4", hls: [], title: "Example")
        let presentation = VideoResultPresentation(result: ExtractResult(url: "https://example.test/watch", source: source, error: nil))

        XCTAssertEqual(presentation.title, "Example")
        XCTAssertEqual(presentation.qualities.count, 1)
        XCTAssertEqual(presentation.qualities.first?.label, "MP4")
        XCTAssertEqual(presentation.recommendedQualityID, "https://cdn.example.test/video.mp4")
    }

    func testHLSLabelsArePreserved() {
        let source = VideoSource(
            mp4: nil,
            hls: [
                VideoSource.Quality(label: "2160p", url: "https://cdn.example.test/2160.m3u8"),
                VideoSource.Quality(label: "1080p", url: "https://cdn.example.test/1080.m3u8")
            ],
            title: "Example",
            thumbnail: "https://cdn.example.test/thumb.jpg"
        )
        let presentation = VideoResultPresentation(result: ExtractResult(url: "https://example.test/watch", source: source, error: nil))

        XCTAssertEqual(presentation.thumbnailURL, "https://cdn.example.test/thumb.jpg")
        XCTAssertEqual(presentation.qualities.map(\.label), ["2160p", "1080p"])
    }

    func testUntitledSourceFallsBack() {
        let source = VideoSource(mp4: nil, hls: [], title: " ")
        let presentation = VideoResultPresentation(result: ExtractResult(url: "https://example.test/watch", source: source, error: nil))

        XCTAssertEqual(presentation.title, "Untitled Video")
        XCTAssertTrue(presentation.qualities.isEmpty)
    }

    func testDeferredYtDlpSourcesCountAsDownloadable() {
        // PornHub-style agent/yt-dlp resolution: `mp4` is nil and every quality is a
        // deferred `.pageUrl` (materialized by yt-dlp at download time) yet still downloadable.
        let source = VideoSource(
            mp4: nil,
            hls: [
                VideoSource.Quality(label: "1080p MP4", url: "https://site.test/view?key=abc", kind: .pageUrl),
                VideoSource.Quality(label: "720p MP4", url: "https://site.test/view?key=abc", kind: .pageUrl)
            ],
            title: "Example"
        )

        XCTAssertEqual(source.downloadableSourceCount, 2)
        XCTAssertEqual(
            VideoResultPresentation(result: ExtractResult(url: "https://site.test/view?key=abc", source: source, error: nil)).qualities.count,
            2
        )
        // Deferred qualities share a URL, so their choice ids must still be unique.
        XCTAssertEqual(Set(VideoResultPresentation(result: ExtractResult(url: "https://site.test/view?key=abc", source: source, error: nil)).qualities.map(\.id)).count, 2)
    }

    func testConcreteDirectAndHLSSourcesCountAsDownloadable() {
        let source = VideoSource(
            mp4: "https://cdn.test/one.mp4",
            hls: [VideoSource.Quality(label: "1080p", url: "https://cdn.test/one.m3u8")]
        )

        XCTAssertEqual(source.downloadableSourceCount, 2)
    }

    func testErrorResultHasNoQualities() {
        let presentation = VideoResultPresentation(result: ExtractResult(url: "https://example.test/watch", source: nil, error: "failed"))

        XCTAssertEqual(presentation.title, "Untitled Video")
        XCTAssertTrue(presentation.qualities.isEmpty)
    }

    func testExtractionRetrySupportFindsFailedIndices() {
        XCTAssertEqual(ExtractionRetrySupport.failedIndices(in: makeResults()), [1, 2])
    }

    func testExtractionRetrySupportExcludesAlreadyRetryingIndices() {
        XCTAssertEqual(
            ExtractionRetrySupport.retryableFailedIndices(in: makeResults(), retryingIndices: [2]),
            [1]
        )
    }

    func testExtractionRetrySupportReplacesOnlyTargetIndex() {
        let results = makeResults()
        let replacement = ExtractResult(
            url: "https://example.test/two",
            source: VideoSource(mp4: "https://cdn.example.test/two.mp4", hls: [], title: "Two"),
            error: nil
        )

        let updated = ExtractionRetrySupport.replacingResult(at: 1, in: results, with: replacement)

        XCTAssertEqual(updated[0], results[0])
        XCTAssertEqual(updated[1], replacement)
        XCTAssertEqual(updated[2], results[2])
    }

    func testExtractionBatchPolicyGroupsURLsInThrees() {
        XCTAssertEqual(ExtractionBatchPolicy.maximumConcurrentExtractions, 3)
        XCTAssertEqual(ExtractionBatchPolicy.ranges(forCount: 8), [0..<3, 3..<6, 6..<8])
        XCTAssertEqual(ExtractionBatchPolicy.ranges(forCount: 3), [0..<3])
        XCTAssertTrue(ExtractionBatchPolicy.ranges(forCount: 0).isEmpty)
    }

    func testExtractionSlotsStartOnePendingRowPerURL() {
        let slots = ExtractionSlotSupport.startingSlots(for: [
            "https://example.test/one",
            "https://example.test/two"
        ], titleHints: [
            "https://example.test/one": "Known Video"
        ], thumbnailHints: [
            "https://example.test/one": "https://images.example.test/one.jpg"
        ])

        XCTAssertEqual(slots.count, 2)
        XCTAssertEqual(slots.map(\.url), ["https://example.test/one", "https://example.test/two"])
        XCTAssertEqual(slots.map(\.title), ["Known Video", "Two"])
        XCTAssertEqual(slots.map(\.thumbnailURL), ["https://images.example.test/one.jpg", nil])
        XCTAssertTrue(slots.allSatisfy { $0.result == nil })
        XCTAssertNotEqual(slots[0].id, slots[1].id)
    }

    func testExtractionTitleSupportUsesReadableURLFallback() {
        XCTAssertEqual(
            ExtractionTitleSupport.title(for: "https://playmogo.com/e/my-video_title"),
            "My Video Title"
        )
        XCTAssertEqual(
            ExtractionTitleSupport.title(for: "https://playmogo.com", hint: "  Original Video  "),
            "Original Video"
        )
    }

    func testExtractionSlotsReplaceOnePendingRowAtATime() {
        let slots = ExtractionSlotSupport.startingSlots(for: [
            "https://example.test/one",
            "https://example.test/two"
        ])
        let first = ExtractResult(
            url: "https://example.test/one",
            source: VideoSource(mp4: "https://cdn.example.test/one.mp4", hls: [], title: "One"),
            error: nil
        )

        let updated = ExtractionSlotSupport.replacingSlot(id: slots[0].id, in: slots, with: first)

        XCTAssertEqual(updated[0].id, slots[0].id)
        XCTAssertEqual(updated[0].title, "One")
        XCTAssertEqual(updated[0].result, first)
        XCTAssertNil(updated[1].result)
        XCTAssertEqual(ExtractionSlotSupport.completedResults(in: updated), [first])
    }

    func testExtractionSlotsPreserveOrderAsRowsCompleteOutOfOrder() {
        let slots = ExtractionSlotSupport.startingSlots(for: [
            "https://example.test/one",
            "https://example.test/two"
        ])
        let first = ExtractResult(
            url: "https://example.test/one",
            source: VideoSource(mp4: "https://cdn.example.test/one.mp4", hls: [], title: "One"),
            error: nil
        )
        let second = ExtractResult(
            url: "https://example.test/two",
            source: nil,
            error: "Failed two"
        )

        let secondOnly = ExtractionSlotSupport.replacingSlot(id: slots[1].id, in: slots, with: second)
        let completed = ExtractionSlotSupport.replacingSlot(id: slots[0].id, in: secondOnly, with: first)

        XCTAssertEqual(ExtractionSlotSupport.completedResults(in: secondOnly), [second])
        XCTAssertEqual(ExtractionSlotSupport.completedResults(in: completed), [first, second])
        XCTAssertEqual(ExtractionSlotSupport.slotIDForCompletedResult(at: 1, in: completed), slots[1].id)
    }

    @MainActor
    func testHomeExtractionSessionRetainsPaneAndResultsAcrossViewReloads() {
        let session = HomeExtractionSession.shared
        defer {
            session.urlText = ""
            session.results = []
            session.extractionSlots = []
            session.isLoading = false
            session.loadProgress = ""
            session.queueAllWhenExtractionCompletes = false
            session.retryingResultIndices = []
            session.showResultsSheet = false
            session.modalAddURLText = ""
            session.batchTarget = .local
            session.selectedExtractionResultIndices = []
        }
        let result = ExtractResult(
            url: "https://example.test/one",
            source: VideoSource(mp4: "https://cdn.example.test/one.mp4", hls: [], title: "One"),
            error: nil
        )
        let slot = ExtractionSlot(
            id: UUID(),
            url: "https://example.test/one",
            title: "One",
            thumbnailURL: nil,
            result: result,
            activity: ["Completed"]
        )

        session.urlText = "https://example.test/one"
        session.results = [result]
        session.extractionSlots = [slot]
        session.showResultsSheet = true
        session.selectedExtractionResultIndices = [0]
        session.batchTarget = .mega

        // The Home tab view is recreated when returning from Feed/Settings; its state object is
        // the same shared session, so the pane, results, URL text and selection are still there.
        let reloaded = HomeExtractionSession.shared
        XCTAssertTrue(reloaded === session)
        XCTAssertEqual(reloaded.urlText, "https://example.test/one")
        XCTAssertEqual(reloaded.results, [result])
        XCTAssertEqual(reloaded.extractionSlots, [slot])
        XCTAssertTrue(reloaded.showResultsSheet)
        XCTAssertEqual(reloaded.selectedExtractionResultIndices, [0])
        XCTAssertEqual(reloaded.batchTarget, .mega)
    }

    func testExtractionRevealDelayCascadesTopToBottomWithCap() {
        XCTAssertEqual(ExtractionRevealAnimationSupport.delay(forRowIndex: 0, reduceMotion: false), 0)
        XCTAssertEqual(ExtractionRevealAnimationSupport.delay(forRowIndex: 1, reduceMotion: false), 0.045, accuracy: 0.0001)
        XCTAssertEqual(ExtractionRevealAnimationSupport.delay(forRowIndex: 99, reduceMotion: false), ExtractionRevealAnimationSupport.maxDelay)
    }

    func testExtractionRevealDelayDisablesForReducedMotion() {
        XCTAssertEqual(ExtractionRevealAnimationSupport.delay(forRowIndex: 4, reduceMotion: true), 0)
    }

    func testDurationTextFormatsMinutesAndHours() {
        XCTAssertEqual(DurationText.clock(800), "13:20")
        XCTAssertEqual(DurationText.clock(59), "0:59")
        XCTAssertEqual(DurationText.clock(3600), "1:00:00")
        XCTAssertEqual(DurationText.clock(4325), "1:12:05")
    }

    func testRuntimeFlowsThroughSourceAndPresentation() {
        let source = VideoSource(
            mp4: nil,
            hls: [VideoSource.Quality(label: "1080p", url: "https://cdn.test/x.m3u8")],
            title: "Example"
        ).withDuration(1772.64)

        XCTAssertEqual(source.duration ?? 0, 1772.64, accuracy: 0.01)

        let presentation = VideoResultPresentation(result: ExtractResult(url: "https://example.test/watch", source: source, error: nil))
        XCTAssertEqual(presentation.durationLabel, "29:33")
    }

    func testPresentationHasNoDurationLabelWhenUnknown() {
        let source = VideoSource(mp4: nil, hls: [VideoSource.Quality(label: "HLS", url: "https://cdn.test/x.m3u8")])
        let presentation = VideoResultPresentation(result: ExtractResult(url: "https://example.test/watch", source: source, error: nil))
        XCTAssertNil(presentation.durationLabel)
    }

}
