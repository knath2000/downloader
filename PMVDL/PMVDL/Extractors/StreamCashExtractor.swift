import Foundation

/// Extracts video sources from streamcash.to watch pages.
///
/// The watch page embeds a base64 player config in `window.__PCr`. Decoding it yields a JSON
/// object whose `src` is an HLS playlist on `cdn.streamcash.to`
/// (for example `https://cdn.streamcash.to/videos/<id>/index.m3u8`). The playlist and its
/// segments are served without a referer, but a Referer/User-Agent is kept on the qualities so
/// the download path behaves like the other provider extractors.
struct StreamCashExtractor: VideoSiteExtractor {
    static func supports(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        guard host == "streamcash.to" || host.hasSuffix(".streamcash.to") else { return false }
        // Direct CDN media URLs (for example `https://cdn.streamcash.to/videos/<id>/index.m3u8`)
        // are already playable links, not watch pages with a `__PCr` player config. Let
        // M3U8Extractor / DirectMediaExtractor handle them so extraction does not fail with
        // "StreamCash could not extract a video source".
        return !M3U8Extractor.supports(url) && !DirectMediaExtractor.supports(url)
    }

    static func extract(fromHTML html: String, url: URL) async throws -> VideoSource {
        let pageHtml = html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? try await fetchPage(url: url)
            : html

        let config = try playerConfig(from: pageHtml)
        guard let rawSource = (config["src"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSource.isEmpty,
              let source = URL(string: rawSource),
              URLTrustPolicy.isAllowed(source) else {
            throw StreamCashError.noVideoSource
        }

        let headers = [
            "Referer": url.absoluteString,
            "User-Agent": NetworkConstants.chromeUserAgent
        ]

        let qualities: [VideoSource.Quality]
        if source.pathExtension.lowercased() == "m3u8" {
            qualities = await hlsQualities(from: source, headers: headers, sourcePageUrl: url.absoluteString)
        } else {
            qualities = [
                VideoSource.Quality(
                    label: "Video",
                    url: source.absoluteString,
                    kind: .direct,
                    headers: headers,
                    sourcePageUrl: url.absoluteString
                )
            ]
        }

        guard !qualities.isEmpty else { throw StreamCashError.noVideoSource }

        return VideoSource(
            mp4: nil,
            hls: qualities,
            title: extractTitle(from: pageHtml) ?? "StreamCash Video",
            thumbnail: extractThumbnail(from: pageHtml, pageURL: url),
            siteName: "StreamCash",
            headers: headers,
            resolutionMethod: "Static page parser"
        )
    }

    // MARK: - Page fetching

    private static func fetchPage(url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue(NetworkConstants.chromeUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            throw StreamCashError.networkError
        }
        return html
    }

    private static func fetchPlaylist(url: URL, headers: [String: String]) async -> String? {
        var request = URLRequest(url: url)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.timeoutInterval = 15
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Player config

    private static func playerConfig(from html: String) throws -> [String: Any] {
        guard let raw = firstCapture(pattern: #"__PCr\s*=\s*['"]([^'"]+)['"]"#, in: html),
              let data = decodeBase64(raw),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StreamCashError.noVideoSource
        }
        return object
    }

    private static func decodeBase64(_ value: String) -> Data? {
        var normalized = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.count % 4
        if remainder != 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: normalized)
    }

    // MARK: - Metadata

    private static func extractTitle(from html: String) -> String? {
        if let raw = firstCapture(pattern: #"<div[^>]*class=["'][^"']*video-title[^"']*["'][^>]*>(.*?)</div>"#, in: html) {
            let title = cleanedTitle(raw)
            if !title.isEmpty { return title }
        }
        if let raw = firstCapture(pattern: #"<title[^>]*>(.*?)</title>"#, in: html) {
            let title = cleanedTitle(raw)
            if !title.isEmpty { return title }
        }
        return nil
    }

    private static func cleanedTitle(_ value: String) -> String {
        decodeHTMLEntities(value.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression))
            .replacingOccurrences(of: #"\s+(?:[|—-]\s*)?StreamCash.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractThumbnail(from html: String, pageURL: URL) -> String? {
        if let raw = firstCapture(pattern: #"<video\b[^>]*\bposter\s*=\s*["']([^"']+)["']"#, in: html) {
            return absoluteURL(decodeHTMLEntities(raw), relativeTo: pageURL)
        }
        if let raw = firstCapture(pattern: #"<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']"#, in: html) {
            return absoluteURL(decodeHTMLEntities(raw), relativeTo: pageURL)
        }
        return nil
    }

    // MARK: - HLS

    private static func hlsQualities(
        from url: URL,
        headers: [String: String],
        sourcePageUrl: String
    ) async -> [VideoSource.Quality] {
        let playlist = await fetchPlaylist(url: url, headers: headers) ?? ""
        let lines = playlist.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
        var variants: [VideoSource.Quality] = []

        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF") {
            guard index + 1 < lines.count,
                  let variantURL = URL(string: lines[index + 1], relativeTo: url) else { continue }
            variants.append(VideoSource.Quality(
                label: resolutionLabel(in: line),
                url: variantURL.absoluteString,
                kind: .hlsManifest,
                headers: headers,
                sourcePageUrl: sourcePageUrl
            ))
        }

        if !variants.isEmpty { return variants }

        // Media playlist with no variants: expose the playlist itself.
        return [
            VideoSource.Quality(
                label: "HLS",
                url: url.absoluteString,
                kind: .hlsManifest,
                headers: headers,
                sourcePageUrl: sourcePageUrl
            )
        ]
    }

    private static func resolutionLabel(in streamInfoLine: String) -> String {
        if let height = firstCapture(pattern: #"RESOLUTION=\d+x(\d+)"#, in: streamInfoLine),
           let value = Int(height) {
            return "\(value)p"
        }
        if let bandwidth = firstCapture(pattern: #"BANDWIDTH=(\d+)"#, in: streamInfoLine),
           let value = Int(bandwidth) {
            return value > 4_000_000 ? "1080p" : value > 2_000_000 ? "720p" : "480p"
        }
        return "HLS"
    }

    // MARK: - Helpers

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let matchRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[matchRange])
    }

    private static func absoluteURL(_ raw: String, relativeTo pageURL: URL) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("//") { return "https:\(trimmed)" }
        return URL(string: trimmed, relativeTo: pageURL)?.absoluteURL.absoluteString
    }

    private static func decodeHTMLEntities(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#34;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

#if DEBUG
    static func playerSourceForTesting(from html: String) -> String? {
        (try? playerConfig(from: html))?["src"] as? String
    }

    static func resolutionLabelForTesting(_ streamInfoLine: String) -> String {
        resolutionLabel(in: streamInfoLine)
    }
#endif

    enum StreamCashError: LocalizedError {
        case noVideoSource
        case networkError

        var errorDescription: String? {
            switch self {
            case .noVideoSource:
                return "StreamCash could not extract a video source. The video may have expired or been removed."
            case .networkError:
                return "Failed to fetch the StreamCash page."
            }
        }
    }
}
