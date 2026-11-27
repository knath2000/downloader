import Foundation

/// Handles a bare direct media URL — the file itself rather than a page that links to it,
/// e.g. a signed CDN link such as
/// `https://ev.phncdn.com/videos/.../1080P_4000K_454453191.mp4?validfrom=…&hash=…`.
///
/// These are commonly pasted into Home (or copied from the Feed "Download links" panel).
/// Routing them through `YtDlpExtractor` made yt-dlp treat the file as a webpage and fail with
/// `ERROR: [generic] … Unable to download webpage: HTTP Error 404`, so describe the file here
/// and hand it to the downloader together with the `Referer` hot-link protection expects.
struct DirectMediaExtractor: VideoSiteExtractor {
    static let mediaExtensions: Set<String> = ["mp4", "m4v", "mov", "webm", "mkv"]

    /// Returns the URL when it points at a standalone media file rather than a page.
    static func mediaURL(_ urlString: String) -> URL? {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http",
              url.host != nil,
              supports(url) else { return nil }
        return url
    }

    static func supports(_ url: URL) -> Bool {
        mediaExtensions.contains(url.pathExtension.lowercased())
    }

    static func extract(fromHTML html: String, url: URL) async throws -> VideoSource {
        let headers = downloadHeaders(for: url)
        let quality = VideoSource.Quality(
            label: qualityLabel(for: url),
            url: url.absoluteString,
            kind: .direct,
            headers: headers,
            sourcePageUrl: nil,
            resolutionMethod: "Direct link"
        )
        return VideoSource(
            mp4: url.absoluteString,
            hls: [quality],
            title: title(for: url),
            siteName: siteName(for: url),
            headers: headers,
            resolutionMethod: "Direct link"
        )
    }

    // MARK: - Presentation

    private static func qualityLabel(for url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        if let separator = name.firstIndex(of: "p") {
            let digits = name[name.startIndex..<separator]
            let after = name.index(after: separator)
            let isBoundary = after == name.endIndex || !name[after].isNumber
            if isBoundary, digits.count >= 3, digits.count <= 4, let height = Int(digits), height >= 100 {
                return "\(height)p MP4"
            }
        }
        return "MP4"
    }

    private static func title(for url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
            .removingPercentEncoding ?? url.deletingPathExtension().lastPathComponent
        let cleaned = name
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Direct video" : cleaned
    }

    private static func siteName(for url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        if host.contains("phncdn") { return "PornHub" }
        if host.contains("hqporner") { return "HQPorner" }
        if host.contains("eporner") { return "Eporner" }
        if host.contains("pmvhaven") { return "PMVHaven" }
        if host.contains("allpornstream") { return "AllPornStream" }
        return host
    }

    // MARK: - Headers

    /// CDNs serve signed links only when the request looks like it came from the player:
    /// the site origin as `Referer` plus a browser `User-Agent`.
    static func downloadHeaders(for url: URL) -> [String: String] {
        var headers: [String: String] = [:]
        if let referer = referer(for: url) {
            headers["Referer"] = referer
        }
        headers["User-Agent"] = NetworkConstants.chromeUserAgent
        return headers
    }

    private static func referer(for url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        if host.contains("phncdn") { return "https://www.pornhub.com/" }
        if host.contains("hqporner") { return "https://hqporner.com/" }
        if host.contains("eporner") { return "https://www.eporner.com/" }
        if host.contains("pmvhaven") { return "https://pmvhaven.com/" }
        if host.contains("allpornstream") { return "https://allpornstream.com/" }
        guard let scheme = url.scheme?.lowercased(), !host.isEmpty else { return nil }
        return "\(scheme)://\(host)/"
    }
}
