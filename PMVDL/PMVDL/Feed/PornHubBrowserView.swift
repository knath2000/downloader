import AppKit
import SwiftUI
import WebKit

/// Provider hosts that the browser feed treats as downloadable video links on aggregator pages
/// (rentry.co/OnlyFan420, rentry.co/Allsex24, and friends). Kept in one place so the Swift
/// navigation/resolution checks and the injected JavaScript all agree. Mirrors the hosts handled
/// by the LuluStream, DoodStream, and Vidara extractors plus the rotating aliases that appear on
/// the feed pages.
///
/// Previously each of these lists was hard-coded separately, so any provider host that was not
/// in the (short) list fell through to WebKit's default context menu instead of the LustreStudio
/// one — e.g. the `lplaygo.com`, `streamcash.to`, `luluvido.com`, and `my3cloud.com` links on the
/// rentry pages. Rentry also has a structural `<img>` fallback now, so a future host still gets the
/// custom menu even before it is added here.
enum FeedProviderHosts {
    static let all: [String] = [
        // LuluStream
        "luluvid.com", "luluvdo.com", "luluvido.com", "lulustream.com", "luplaylu.com", "tnmr.org",
        // Vidara
        "vidara.so",
        // DoodStream + Playmogo and their rotating aliases
        "doodstream.com", "doodstream.org", "dood.wf", "dood.pm", "dood.to", "dood.ws",
        "dood.one", "dood.watch", "dood.la", "dood.sh",
        "vide0.net", "dooodster.com", "playmogo.com", "ds2play.com",
        // DoodStream cloud-CDN mirrors (pass_md5 resolver, cloudatacdn delivery)
        "my3cloud.com",
        // Additional aggregator providers
        "lplaygo.com", "streamcash.to",
        // Current LuluStream alias and Playmate host seen on Allsex24
        "lulust.com", "playmate.to"
    ]

    static func matches(_ host: String) -> Bool {
        all.contains(host.lowercased().replacingOccurrences(of: "www.", with: ""))
    }

    /// JS array literal for `[...].includes(host)` checks.
    static var javascriptArray: String {
        "[" + all.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }

    /// Comma-joined `a[href*="host"]` CSS selector fragment for `querySelectorAll`.
    static var javascriptAnchorSelector: String {
        all.map { "a[href*=\"\($0)\"]" }.joined(separator: ", ")
    }
}

enum FeedBrowserSite: CaseIterable {
    case allPornStream
    case eporner
    case hqPorner
    case pornHub
    case rentry

    static let allCases: [FeedBrowserSite] = [
        .allPornStream,
        .rentry,
        .hqPorner,
        .pornHub,
        .eporner
    ]

    static var allHosts: [String] {
        allCases.map(\.host)
    }

    init?(host: String) {
        switch host {
        case AllPornStreamFeedScraper.supportedHost:
            self = .allPornStream
        case EpornerFeedScraper.supportedHost:
            self = .eporner
        case HQPornerFeedScraper.supportedHost:
            self = .hqPorner
        case PornHubFeedScraper.supportedHost:
            self = .pornHub
        case RentryFeedScraper.supportedHost:
            self = .rentry
        default:
            return nil
        }
    }

    var host: String {
        switch self {
        case .allPornStream: return AllPornStreamFeedScraper.supportedHost
        case .eporner: return EpornerFeedScraper.supportedHost
        case .hqPorner: return HQPornerFeedScraper.supportedHost
        case .pornHub: return PornHubFeedScraper.supportedHost
        case .rentry: return RentryFeedScraper.supportedHost
        }
    }

    var displayName: String {
        FeedSiteTheme.theme(for: host).displayName
    }

    var homeURL: URL {
        switch self {
        case .allPornStream:
            return URL(string: "https://allpornstream.com")!
        case .eporner:
            return URL(string: "https://www.eporner.com")!
        case .hqPorner:
            return URL(string: "https://hqporner.com")!
        case .pornHub:
            return URL(string: "https://www.pornhub.com")!
        case .rentry:
            return URL(string: "https://rentry.co/OnlyFan420")!
        }
    }

    func searchURL(for query: String) -> URL? {
        switch self {
        case .allPornStream:
            var components = URLComponents(string: "https://allpornstream.com")
            components?.queryItems = [URLQueryItem(name: "s", value: query)]
            return components?.url
        case .eporner:
            let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? query
            return URL(string: "https://www.eporner.com/search/\(encoded)/")
        case .hqPorner:
            var components = URLComponents(string: "https://hqporner.com")
            components?.queryItems = [URLQueryItem(name: "s", value: query)]
            return components?.url
        case .pornHub:
            var components = URLComponents(string: "https://www.pornhub.com/video/search")
            components?.queryItems = [URLQueryItem(name: "search", value: query)]
            return components?.url
        case .rentry:
            return homeURL
        }
    }

    func allows(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        switch self {
        case .allPornStream:
            return host == "allpornstream.com" || host.hasSuffix(".allpornstream.com")
        case .eporner:
            return host == "eporner.com" || host.hasSuffix(".eporner.com")
        case .hqPorner:
            return host == "hqporner.com" || host.hasSuffix(".hqporner.com")
        case .pornHub:
            return host == "pornhub.com" || host.hasSuffix(".pornhub.com")
        case .rentry:
            return host == "rentry.co" || host.hasSuffix(".rentry.co") || FeedProviderHosts.matches(host)
        }
    }
}

enum FeedBrowserContextResolver {
    static func resolvedURL(
        anchorHref: String?,
        cardDataHref: String?,
        descendantHref: String?,
        currentURL: URL
    ) -> URL {
        for href in [anchorHref, cardDataHref, descendantHref] {
            if let url = videoURL(from: href, relativeTo: currentURL) {
                return url
            }
        }
        return currentURL
    }

    private static func videoURL(from href: String?, relativeTo currentURL: URL) -> URL? {
        guard let href = href?.trimmingCharacters(in: .whitespacesAndNewlines),
              !href.isEmpty,
              let url = URL(string: href, relativeTo: currentURL)?.absoluteURL,
              isVideoURL(url) else {
            return nil
        }
        return url
    }

    static func isVideoURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let path = url.path.lowercased()
        let absoluteString = url.absoluteString.lowercased()

        if (host == "allpornstream.com" || host.hasSuffix(".allpornstream.com")) && path.contains("/post/") {
            return true
        }

        if (host == "eporner.com" || host.hasSuffix(".eporner.com")) && path.contains("/video-") {
            return true
        }

        if (host == "hqporner.com" || host.hasSuffix(".hqporner.com")) && path.contains("/hdporn/") {
            return true
        }

        if (host == "pornhub.com" || host.hasSuffix(".pornhub.com")) &&
            absoluteString.contains("view_video.php") &&
            absoluteString.contains("viewkey=") {
            return true
        }

        if FeedProviderHosts.matches(host) {
            return true
        }

        return false
    }
}

enum PornHubBrowserFeedMapper {
    static func feedItem(
        title: String,
        url: String,
        thumbnailURL: String?,
        previewVideoURL: String? = nil,
        uploaderName: String? = nil,
        uploaderURL: String? = nil,
        durationSeconds: Int? = nil,
        uploadDate: Date = Date()
    ) -> FeedItem? {
        guard let viewkey = pornHubViewkey(from: url) else { return nil }
        let normalizedURL = "https://www.pornhub.com/view_video.php?viewkey=\(viewkey)"
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return FeedItem(
            id: "pornhub-browser-\(viewkey)",
            title: cleanTitle.isEmpty ? "PornHub video" : cleanTitle,
            url: normalizedURL,
            thumbnailURL: normalizedURLString(thumbnailURL),
            previewURLs: [],
            previewVideoURL: normalizedURLString(previewVideoURL),
            referer: "https://www.pornhub.com",
            uploadDate: uploadDate,
            uploadDateIsApproximate: true,
            viewCount: 0,
            siteName: PornHubFeedScraper.supportedHost,
            studio: uploaderName,
            studioURL: normalizedURLString(uploaderURL),
            durationSeconds: durationSeconds,
            categories: [],
            tags: [],
            performers: [],
            qualityLabels: [],
            sourceKind: .siteFeed
        )
    }

    static func currentPageItem(title: String?, url: URL?) -> FeedItem? {
        currentPageItem(title: title, url: url, site: .pornHub)
    }

    static func currentPageItem(title: String?, url: URL?, site: FeedBrowserSite) -> FeedItem? {
        guard let url else { return nil }
        return item(title: title, url: url, site: site)
    }

    static func item(title: String?, url: URL) -> FeedItem? {
        item(title: title, url: url, site: .pornHub)
    }

    static func item(
        title: String?,
        url: URL,
        site: FeedBrowserSite,
        allowStructuralRentry: Bool = false
    ) -> FeedItem? {
        guard site.allows(url) || (allowStructuralRentry && site == .rentry) else { return nil }
        if let videoItem = feedItem(
            title: title ?? url.absoluteString,
            url: url.absoluteString,
            thumbnailURL: nil
        ) {
            return videoItem
        }

        if let videoItem = feedItemForSite(
            title: title ?? url.absoluteString,
            url: url.absoluteString,
            thumbnailURL: nil,
            site: site,
            allowStructuralRentry: allowStructuralRentry
        ) {
            return videoItem
        }

        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle: String
        if let cleanTitle, !cleanTitle.isEmpty {
            displayTitle = cleanTitle
        } else {
            displayTitle = url.absoluteString
        }
        return FeedItem(
            id: "\(site.host)-browser-page-\(url.absoluteString.lowercased())",
            title: displayTitle,
            url: url.absoluteString,
            thumbnailURL: nil,
            previewURLs: [],
            previewVideoURL: nil,
            referer: site.homeURL.absoluteString,
            uploadDate: Date(),
            uploadDateIsApproximate: true,
            viewCount: 0,
            siteName: site.host,
            studio: nil,
            studioURL: nil,
            durationSeconds: nil,
            categories: [],
            tags: [],
            performers: [],
            qualityLabels: [],
            sourceKind: .siteFeed
        )
    }

    static func preferredItem(
        title: String?,
        url: URL,
        detectedItems: [FeedItem],
        site: FeedBrowserSite,
        allowStructuralRentry: Bool = false
    ) -> FeedItem? {
        if let detected = detectedItems.first(where: {
            guard let detectedURL = URL(string: $0.url) else { return false }
            return normalizedFeedIdentity(detectedURL) == normalizedFeedIdentity(url)
        }) {
            return detected
        }
        return item(
            title: title,
            url: url,
            site: site,
            allowStructuralRentry: allowStructuralRentry
        )
    }

    private static func normalizedFeedIdentity(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.fragment = nil
        if components.path.count > 1, components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        return components.string ?? url.absoluteString
    }

    static func feedItemForSite(
        title: String,
        url: String,
        thumbnailURL: String?,
        previewURLs: [String] = [],
        durationSeconds: Int? = nil,
        site: FeedBrowserSite,
        allowStructuralRentry: Bool = false
    ) -> FeedItem? {
        switch site {
        case .pornHub:
            return feedItem(
                title: title,
                url: url,
                thumbnailURL: thumbnailURL,
                durationSeconds: durationSeconds
            )
        case .allPornStream:
            guard let parsedURL = URL(string: url),
                  site.allows(parsedURL),
                  let id = allPornStreamID(from: url) else { return nil }
            return FeedItem(
                id: "allpornstream-browser-\(id)",
                title: cleanedTitle(title, fallback: "AllPornStream video"),
                url: parsedURL.absoluteString,
                thumbnailURL: normalizedURLString(thumbnailURL),
                previewURLs: previewURLs,
                referer: site.homeURL.absoluteString,
                uploadDate: Date(),
                uploadDateIsApproximate: true,
                viewCount: 0,
                siteName: site.host,
                studio: nil,
                durationSeconds: durationSeconds,
                sourceKind: .siteFeed
            )
        case .eporner:
            guard let parsedURL = URL(string: url),
                  site.allows(parsedURL),
                  let id = epornerID(from: url) else { return nil }
            return FeedItem(
                id: "eporner-browser-\(id)",
                title: cleanedTitle(title, fallback: "Eporner video"),
                url: parsedURL.absoluteString,
                thumbnailURL: normalizedURLString(thumbnailURL),
                previewURLs: previewURLs,
                referer: site.homeURL.absoluteString,
                uploadDate: Date(),
                uploadDateIsApproximate: true,
                viewCount: 0,
                siteName: site.host,
                studio: nil,
                durationSeconds: durationSeconds,
                sourceKind: .siteFeed
            )
        case .hqPorner:
            guard let parsedURL = URL(string: url),
                  site.allows(parsedURL),
                  let id = hqPornerID(from: url) else { return nil }
            return FeedItem(
                id: "hqporner-browser-\(id)",
                title: cleanedTitle(title, fallback: "HQPorner video"),
                url: parsedURL.absoluteString,
                thumbnailURL: normalizedURLString(thumbnailURL),
                previewURLs: previewURLs,
                referer: site.homeURL.absoluteString,
                uploadDate: Date(),
                uploadDateIsApproximate: true,
                viewCount: 0,
                siteName: site.host,
                studio: nil,
                durationSeconds: durationSeconds,
                sourceKind: .siteFeed
            )
        case .rentry:
            guard let parsedURL = URL(string: url),
                  allowStructuralRentry || site.allows(parsedURL),
                  let id = rentryProviderID(from: url, allowUnknownHost: allowStructuralRentry) else { return nil }
            return FeedItem(
                id: "rentry-browser-\(id)",
                title: cleanedTitle(title, fallback: "Rentry video"),
                url: parsedURL.absoluteString,
                thumbnailURL: normalizedURLString(thumbnailURL),
                previewURLs: previewURLs,
                referer: site.homeURL.absoluteString,
                uploadDate: Date(),
                uploadDateIsApproximate: true,
                viewCount: 0,
                siteName: site.host,
                studio: nil,
                durationSeconds: durationSeconds,
                sourceKind: .siteFeed
            )
        }
    }

    static func pornHubViewkey(from raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              let host = components.host?.lowercased(),
              host == "pornhub.com" || host.hasSuffix(".pornhub.com"),
              let value = components.queryItems?.first(where: { $0.name.caseInsensitiveCompare("viewkey") == .orderedSame })?.value?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value.lowercased()
    }

    static func items(from rawItems: [[String: Any]]) -> [FeedItem] {
        items(from: rawItems, site: .pornHub)
    }

    static func items(from rawItems: [[String: Any]], site: FeedBrowserSite) -> [FeedItem] {
        var seen = Set<String>()
        var output: [FeedItem] = []

        for rawItem in rawItems {
            let url = string(rawItem["url"])
            let key = stableVideoKey(for: url, site: site)
            guard let key,
                  !seen.contains(key) else { continue }
            let previewURLs = string(rawItem["previewURLs"])
                .split(separator: "|")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard let item = site == .pornHub ? feedItem(
                title: string(rawItem["title"]),
                url: url,
                thumbnailURL: string(rawItem["thumbnailURL"]),
                previewVideoURL: string(rawItem["previewVideoURL"]),
                uploaderName: string(rawItem["uploaderName"]),
                uploaderURL: string(rawItem["uploaderURL"]),
                durationSeconds: duration(from: string(rawItem["duration"]))
            ) : feedItemForSite(
                title: string(rawItem["title"]),
                url: url,
                thumbnailURL: string(rawItem["thumbnailURL"]),
                previewURLs: previewURLs,
                durationSeconds: duration(from: string(rawItem["duration"])),
                site: site
            ) else { continue }
            seen.insert(key)
            output.append(item)
        }

        return output
    }

    private static func stableVideoKey(for url: String, site: FeedBrowserSite) -> String? {
        switch site {
        case .pornHub:
            return pornHubViewkey(from: url)
        case .allPornStream:
            return allPornStreamID(from: url)
        case .eporner:
            return epornerID(from: url)
        case .hqPorner:
            return hqPornerID(from: url)
        case .rentry:
            return rentryProviderID(from: url)
        }
    }

    private static func allPornStreamID(from raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              let host = components.host?.lowercased(),
              host == "allpornstream.com" || host.hasSuffix(".allpornstream.com") else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard let postIndex = parts.firstIndex(of: "post"),
              parts.indices.contains(postIndex + 1) else { return nil }
        return parts[postIndex + 1].lowercased()
    }

    private static func hqPornerID(from raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              let host = components.host?.lowercased(),
              host == "hqporner.com" || host.hasSuffix(".hqporner.com") else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard let hdpornIndex = parts.firstIndex(of: "hdporn"),
              parts.indices.contains(hdpornIndex + 1),
              let id = parts[hdpornIndex + 1].split(separator: "-").first,
              !id.isEmpty else { return nil }
        return String(id).lowercased()
    }

    private static func epornerID(from raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              let host = components.host?.lowercased(),
              host == "eporner.com" || host.hasSuffix(".eporner.com") else { return nil }
        return firstCapture(pattern: #"\/video-([A-Za-z0-9]+)"#, in: components.path)
    }

    private static func rentryProviderID(from raw: String, allowUnknownHost: Bool = false) -> String? {
        guard let url = URL(string: raw),
              let host = url.host?.lowercased() else { return nil }
        let normalizedHost = host.replacingOccurrences(of: "www.", with: "")
        guard allowUnknownHost || FeedProviderHosts.matches(normalizedHost) else { return nil }
        let last = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty {
            return "\(normalizedHost):\(last)".lowercased()
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !path.isEmpty {
            return "\(normalizedHost):\(path)".lowercased()
        }
        return raw.lowercased()
    }

    private static func firstCapture(pattern: String, in value: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = regex.firstMatch(in: value, range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: value) else { return nil }
        return String(value[captureRange]).lowercased()
    }

    private static func string(_ value: Any?) -> String {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func cleanedTitle(_ title: String, fallback: String) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanTitle.isEmpty ? fallback : cleanTitle
    }

    private static func normalizedURLString(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private static func duration(from raw: String) -> Int? {
        let parts = raw.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }
        if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return parts[0]
    }
}

@MainActor
final class PornHubBrowserViewModel: ObservableObject {
    @Published var currentURL: URL?
    @Published var pageTitle = "PornHub"
    @Published var estimatedProgress = 0.0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var detectedItems: [FeedItem] = []
    @Published var site: FeedBrowserSite = .pornHub

    weak var webView: WKWebView?
    private var pendingURL: URL?

    var currentFeedItem: FeedItem? {
        PornHubBrowserFeedMapper.currentPageItem(title: pageTitle, url: currentURL, site: site)
    }

    var displayName: String { site.displayName }

    func attach(_ webView: WKWebView) {
        guard self.webView !== webView else { return }
        self.webView = webView
        if let pendingURL {
            self.pendingURL = nil
            webView.load(URLRequest(url: pendingURL))
        } else {
            updateState(from: webView)
        }
    }

    func load(_ url: URL) {
        guard let webView else {
            pendingURL = url
            return
        }
        if webView.url == url {
            updateState(from: webView)
            return
        }
        pendingURL = nil
        webView.load(URLRequest(url: url))
    }

    func configure(site: FeedBrowserSite) {
        guard self.site != site else { return }
        self.site = site
        currentURL = nil
        pageTitle = site.displayName
        detectedItems = []
    }

    func loadHome(feedModel: FeedViewModel) {
        if let url = homeURL(feedModel: feedModel) {
            load(url)
        }
    }

    func homeURL(feedModel: FeedViewModel) -> URL? {
        if site == .pornHub,
           let uploaderURL = feedModel.pornHubUploaderURL {
            return URL(string: "\(uploaderURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/videos")
        }
        if site == .pornHub {
            return feedModel.selectedPornHubSection.feedURL(page: 1)
        }
        if site == .eporner,
           let uploaderURL = feedModel.epornerUploaderURL {
            return URL(string: "\(uploaderURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/videos")
        }
        if site == .eporner {
            return feedModel.selectedEpornerSection.feedURL(page: 1)
        }
        return site.homeURL
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func reloadOrStop() {
        guard let webView else { return }
        if webView.isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }

    func updateState(from webView: WKWebView) {
        currentURL = webView.url
        if let title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            pageTitle = title
        }
        estimatedProgress = webView.estimatedProgress
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
    }

    func detectVideosOnCurrentPage(completion: @escaping ([FeedItem]) -> Void) {
        guard let webView else {
            completion([])
            return
        }
        webView.evaluateJavaScript(Self.videoDetectionScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                let rawItems = result as? [[String: Any]] ?? []
                let items = PornHubBrowserFeedMapper.items(from: rawItems, site: self.site)
                self.detectedItems = items
                completion(items)
            }
        }
    }

    private static let videoDetectionScript = """
    (() => {
      const abs = value => {
        try { return value ? new URL(value, document.location.href).href : ""; } catch (_) { return ""; }
      };
      const text = value => (value || "").replace(/\\s+/g, " ").trim();
      const out = [];
      const seen = new Set();
      document.querySelectorAll('a[href*="view_video.php"][href*="viewkey="], a[href*="/view_video.php?viewkey="], a[href*="/hdporn/"], a[href*="/post/"], a[href*="/video-"], \(FeedProviderHosts.javascriptAnchorSelector)').forEach(anchor => {
        const url = abs(anchor.getAttribute("href"));
        if (!url || seen.has(url)) return;
        seen.add(url);
        const card = anchor.closest("li, .pcVideoListItem, .videoBox, .videoUList, .phimage, div") || anchor;
        const img = card.querySelector("img") || anchor.querySelector("img");
        const uploader = card.querySelector('a[href^="/model/"], a[href^="/pornstar/"], a[href^="/channels/"], a[href^="/user/"]');
        const duration = card.querySelector(".duration, var.duration, .videoDuration");
        const previewURLs = Array.from(card.querySelectorAll("img"))
          .map(image => abs(image.getAttribute("data-src") || image.getAttribute("data-image") || image.getAttribute("src")))
          .filter(Boolean)
          .join("|");
        out.push({
          url,
          title: text(anchor.getAttribute("title")) || text(img?.getAttribute("alt")) || text(anchor.textContent) || document.title,
          thumbnailURL: abs(img?.getAttribute("data-image") || img?.getAttribute("data-mediumthumb") || img?.getAttribute("data-src") || img?.getAttribute("src")),
          previewVideoURL: text(card.getAttribute("data-mediabook") || anchor.getAttribute("data-mediabook")),
          previewURLs,
          uploaderName: text(uploader?.textContent),
          uploaderURL: abs(uploader?.getAttribute("href")),
          duration: text(duration?.textContent)
        });
      });
      return out;
    })();
    """
}

struct PornHubBrowserChrome: View {
    @ObservedObject var browser: PornHubBrowserViewModel
    @Binding var selectedSite: String

    let accent: Color
    let currentPageDownloadedMatch: DownloadedFeedMatch?
    let goHome: () -> Void
    let extractCurrentPage: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.performanceProfile) private var performanceProfile

    private var allowsMotion: Bool {
        !reduceMotion && performanceProfile != .reducedEffects
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                iconButton("chevron.left", enabled: browser.canGoBack, help: "Back") {
                    browser.goBack()
                }
                iconButton("chevron.right", enabled: browser.canGoForward, help: "Forward") {
                    browser.goForward()
                }
                iconButton(browser.isLoading ? "xmark" : "arrow.clockwise", enabled: true, help: browser.isLoading ? "Stop" : "Reload") {
                    browser.reloadOrStop()
                }
                iconButton("house.fill", enabled: true, help: "\(browser.displayName) home") {
                    goHome()
                }

                pageTitlePill
                    .layoutPriority(1)

                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Button {
                    extractCurrentPage()
                } label: {
                    Label("Extract Current Page", systemImage: "bolt.fill")
                }
                .buttonStyle(MobilePrimaryButtonStyle(tint: accent))
                .disabled(browser.currentURL == nil)
                .pressEffect(scale: allowsMotion ? 0.98 : 1)

                if let currentPageDownloadedMatch {
                    Button {
                        AppStateManager.shared.pendingLibraryItemID = currentPageDownloadedMatch.libraryID
                        AppStateManager.shared.select(.library)
                    } label: {
                        Label("Open in Library", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.success)
                    .controlSize(.large)
                    .help(currentPageDownloadedMatch.tooltip)
                    .pressEffect(scale: allowsMotion ? 0.98 : 1)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .mobileCard(tint: accent.opacity(0.18), cornerRadius: 22, isElevated: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottomLeading) {
            if browser.isLoading {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(accent)
                        .frame(width: max(24, proxy.size.width * browser.estimatedProgress), height: 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                .allowsHitTesting(false)
            }
        }
    }

    private var pageTitlePill: some View {
        Menu {
            ForEach(FeedBrowserSite.allHosts, id: \.self) { host in
                Button {
                    selectedSite = host
                } label: {
                    if host == selectedSite {
                        Label(FeedSiteTheme.theme(for: host).displayName, systemImage: "checkmark")
                    } else {
                        Text(FeedSiteTheme.theme(for: host).displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: FeedSiteTheme.theme(for: selectedSite).icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(FeedSiteTheme.theme(for: selectedSite).displayName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if !browser.pageTitle.isEmpty,
                       browser.pageTitle != browser.displayName,
                       browser.pageTitle != FeedSiteTheme.theme(for: selectedSite).displayName {
                        Text(browser.pageTitle)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 28, maxHeight: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(Theme.surfaceGlass.opacity(0.46), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.borderSubtle.opacity(0.9), lineWidth: 0.6))
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.plain)
        .help("Switch feed site")
    }

    private func iconButton(_ systemImage: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.textPrimary : Theme.textSecondary.opacity(0.45))
        .background(Theme.surfaceGlass.opacity(enabled ? 0.38 : 0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(enabled ? Theme.borderSubtle : Theme.borderSubtle.opacity(0.5), lineWidth: 0.5))
        .disabled(!enabled)
        .pressEffect(scale: enabled && allowsMotion ? 0.94 : 1)
        .help(help)
    }

}

private extension URL {
    var hostAndPathDisplay: String {
        let host = host ?? absoluteString
        let path = path.isEmpty || path == "/" ? "" : path
        return "\(host)\(path)"
    }
}

struct PornHubBrowserWebView: NSViewRepresentable {
    @ObservedObject var browser: PornHubBrowserViewModel
    let initialURL: URL?
    let downloadedItems: [LibraryItem]
    let isSelected: (FeedItem) -> Bool
    let toggleSelection: (FeedItem) -> Void
    let onNavigationFinished: () -> Void

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        configuration.userContentController.add(context.coordinator, name: "viddlContext")
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.contextMenuScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.downloadedIndicatorScript(for: downloadedItems),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let webView = PornHubContextMenuWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.attach(to: webView)
        browser.attach(webView)
        if let initialURL {
            webView.load(URLRequest(url: initialURL))
        }
        return webView
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            browser: browser,
            downloadedItems: downloadedItems,
            isSelected: isSelected,
            toggleSelection: toggleSelection,
            onNavigationFinished: onNavigationFinished
        )
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.updateDownloadedIndicators(in: webView, items: downloadedItems)
    }

    private static func downloadedIndicatorPayload(for items: [LibraryItem]) -> String {
        let index = DownloadedFeedIndex(items: items)
        return index.javascriptPayload
    }

    static func downloadedIndicatorScript(for items: [LibraryItem]) -> String {
        downloadedIndicatorScript.replacingOccurrences(
            of: "__PAYLOAD__",
            with: downloadedIndicatorPayload(for: items)
        )
    }

    private static let downloadedIndicatorScript = """
    (() => {
      const payload = __PAYLOAD__;
      window.__viddlDownloadedPayload = payload;
      window.__viddlDownloadedObserver?.disconnect();
      const host = window.location.hostname.toLowerCase();
      if (host === "rentry.co" || host.endsWith(".rentry.co")) return;
      const downloadedURLs = new Set(payload.urls);
      const downloadedViewkeys = new Set(payload.viewkeys);
      const normalize = value => {
        try {
          const url = new URL(value, document.location.href);
          url.protocol = url.protocol.toLowerCase();
          url.hostname = url.hostname.toLowerCase();
          url.hash = "";
          return url.href;
        } catch (_) { return String(value || "").trim(); }
      };
      const viewkey = value => {
        try {
          const url = new URL(value, document.location.href);
          const host = url.hostname.toLowerCase();
          if (host !== "pornhub.com" && !host.endsWith(".pornhub.com")) return "";
          const key = (url.searchParams.get("viewkey") || "").trim().toLowerCase();
          if (key) return key;
          const match = url.href.match(/[?&](?:amp;)?viewkey=([^&#\\s]+)/i);
          return match ? decodeURIComponent(match[1]).trim().toLowerCase() : "";
        } catch (_) { return ""; }
      };
      const matches = value => {
        const normalized = normalize(value);
        const key = viewkey(value);
        return downloadedURLs.has(normalized) || (key && downloadedViewkeys.has(key));
      };
      const selectors = 'a[href*="view_video.php"][href*="viewkey="], a[href*="/hdporn/"], a[href*="/post/"], a[href*="/video-"], \(FeedProviderHosts.javascriptAnchorSelector)';
      const thumbSelector = '.phimage, .thumbnail, .videoThumbnail, .video-thumbnail, [class*="thumb"]';
      const hasVisual = node => !!node.querySelector('img, picture, video, [style*="background-image"]');
      const findCard = anchor => {
        // Prefer a known card root. Otherwise climb until an ancestor contains a
        // visual, so a title link resolves to the same card as its thumbnail.
        let node = anchor;
        for (let depth = 0; node && depth < 10; depth += 1, node = node.parentElement) {
          if (node.matches && node.matches('li, .pcVideoListItem, .videoBox, .videoUList, [data-video-vkey], [data-video-id], article, section')) return node;
          if (node !== anchor && hasVisual(node)) return node;
        }
        return anchor.closest('li, article, section, .pcVideoListItem, .videoBox, .videoUList, .phimage') || anchor;
      };
      const findThumbHost = (card, anchor) => {
        const image = card.querySelector('img[data-image], img[data-src], .phimage img, .thumbnail img, .videoThumbnail img, picture img, img') ||
          anchor.querySelector('img');
        if (!image) return card;
        // PornHub puts `thumb` directly on the <img>, so `image.closest(...)`
        // can return the image itself. A badge appended to a replaced element
        // (img/picture/video) is never painted, which is why downloaded videos
        // kept missing their green check even though the DOM contained a badge.
        // Always resolve to a real container that can render the overlay.
        let node = image.parentElement;
        for (let depth = 0; node && depth < 6; depth += 1, node = node.parentElement) {
          if (node.matches && node.matches(thumbSelector + ', picture, a') &&
              !node.matches('img, picture, video, source')) return node;
          if (node === card) break;
        }
        return card && !card.matches('img, picture, video, source') ? card : (image.parentElement || anchor);
      };
      // Remove badges produced by the older, broader selector so a stale
      // title-area badge cannot survive a script reinjection.
      document.querySelectorAll('.viddl-downloaded-badge').forEach(badge => badge.remove());
      let observer;
      let scheduled = false;
      const decorate = () => {
        observer?.disconnect();
        const decoratedKeys = new Set();
        document.querySelectorAll(selectors).forEach(anchor => {
          const href = anchor.getAttribute("href");
          if (!matches(href)) return;
          const key = viewkey(href) || normalize(href);
          if (decoratedKeys.has(key)) return;
          const card = findCard(anchor);
          const thumbHost = findThumbHost(card, anchor);
          const existingBadge = thumbHost.querySelector('.viddl-downloaded-badge');
          if (existingBadge) {
            decoratedKeys.add(key);
            return;
          }
          if (getComputedStyle(thumbHost).position === "static") thumbHost.style.position = "relative";
          const badge = document.createElement("span");
          badge.className = "viddl-downloaded-badge";
          badge.textContent = "✓";
          badge.title = "Already downloaded in LustreStudio";
          thumbHost.appendChild(badge);
          decoratedKeys.add(key);
        });
        observer?.observe(document.body, { childList: true, subtree: true });
      };
      if (!document.getElementById("viddl-downloaded-style")) {
        const style = document.createElement("style");
        style.id = "viddl-downloaded-style";
        style.textContent = '.viddl-downloaded-badge { position: absolute; top: 8px; left: 8px; right: auto; z-index: 2147483647; width: 22px; height: 22px; border-radius: 999px; display: flex; align-items: center; justify-content: center; background: #35d07f; color: #07150d; font: 700 15px -apple-system, BlinkMacSystemFont, sans-serif; box-shadow: 0 2px 8px rgba(0,0,0,.35); pointer-events: none; }';
        (document.head || document.documentElement).appendChild(style);
      }
      decorate();
      observer = new MutationObserver(() => {
        if (scheduled) return;
        scheduled = true;
        window.requestAnimationFrame(() => {
          scheduled = false;
          decorate();
        });
      });
      window.__viddlDownloadedObserver = observer;
      observer.observe(document.body, { childList: true, subtree: true });
    })();
    """

    fileprivate static let rentryLayoutScript = """
    (() => {
      const host = window.location.hostname.toLowerCase();
      if (host !== "rentry.co" && !host.endsWith(".rentry.co")) return;
      const selectors = [
        "html",
        "body",
        ".body",
        ".sub-body",
        ".container-smooth",
        ".long-words",
        ".entry-text-container",
        ".entry-text",
        ".entry-text article",
        ".ntable-wrapper"
      ];
      selectors.forEach(selector => {
        document.querySelectorAll(selector).forEach(element => {
          element.style.height = "auto";
          element.style.minHeight = "0";
          element.style.maxHeight = "none";
          element.style.overflow = "visible";
          element.style.overflowY = "visible";
        });
      });
      document.documentElement.style.overflowY = "auto";
      document.body.style.overflowY = "auto";
      window.dispatchEvent(new Event("resize"));
    })();
    """

    private static let contextMenuScript = """
    (() => {
      if (window.__viddlContextMenuInstalled) return;
      window.__viddlContextMenuInstalled = true;
      const abs = value => {
        try { return value ? new URL(value, document.location.href).href : ""; } catch (_) { return ""; }
      };
      const isVideoURL = value => {
        try {
          if (!value) return false;
          const url = new URL(value, document.location.href);
          const host = url.hostname.toLowerCase();
          const path = url.pathname.toLowerCase();
          const href = url.href.toLowerCase();
          return ((host === "allpornstream.com" || host.endsWith(".allpornstream.com")) && path.includes("/post/")) ||
            ((host === "eporner.com" || host.endsWith(".eporner.com")) && path.includes("/video-")) ||
            ((host === "hqporner.com" || host.endsWith(".hqporner.com")) && path.includes("/hdporn/")) ||
            ((host === "pornhub.com" || host.endsWith(".pornhub.com")) && href.includes("view_video.php") && href.includes("viewkey=")) ||
            \(FeedProviderHosts.javascriptArray).includes(host.replace(/^www\\./, ""));
        } catch (_) {
          return false;
        }
      };
      const videoHref = value => isVideoURL(value) ? abs(value) : "";
      const isRentryPage = window.location.hostname.toLowerCase().replace(/^www\\./, "") === "rentry.co";
      // Rentry video rows always wrap a thumbnail image; ad rows are text-only. This lets the
      // custom menu keep working when the page starts using a provider host we do not know yet.
      const isRentryImageAnchor = node => !!node && isRentryPage && node.matches && node.matches('a[href]')
        && !!node.querySelector('img')
        && !!node.closest && !!node.closest('.entry-text, .entry-text-container');
      const isVideoAnchor = node => !!node && (isVideoURL(node.getAttribute?.("href")) || isRentryImageAnchor(node));
      const text = value => (value || "").replace(/\\s+/g, " ").trim();
      const usableTitle = value => {
        const candidate = text(value);
        return /^(previous|next)\\s+(image|photo|slide)$/i.test(candidate) ? "" : candidate;
      };
      const firstSrcsetURL = value => {
        const first = (value || "").split(",")[0]?.trim().split(/\\s+/)[0];
        return abs(first);
      };
      const findVideoAnchor = (element) => {
        if (!element) return null;
        // Check if element itself is a video link
        if (element.matches && element.matches('a[href]') && isVideoURL(element.getAttribute('href'))) {
          return element;
        }
        // Check ancestors
        const ancestorAnchor = element.closest ? element.closest('a[href]') : null;
        if (ancestorAnchor && isVideoURL(ancestorAnchor.getAttribute('href'))) {
          return ancestorAnchor;
        }
        // Check descendants (for when right-clicking on container)
        const descendantAnchors = element.querySelectorAll ? element.querySelectorAll('a[href]') : [];
        for (const a of descendantAnchors) {
          if (isVideoURL(a.getAttribute('href'))) return a;
        }
        // Check siblings and their descendants
        let sibling = element.nextElementSibling;
        while (sibling) {
          if (sibling.matches && sibling.matches('a[href]') && isVideoURL(sibling.getAttribute('href'))) return sibling;
          const sibDesc = sibling.querySelectorAll ? sibling.querySelectorAll('a[href]') : [];
          for (const a of sibDesc) { if (isVideoURL(a.getAttribute('href'))) return a; }
          sibling = sibling.nextElementSibling;
        }
        sibling = element.previousElementSibling;
        while (sibling) {
          if (sibling.matches && sibling.matches('a[href]') && isVideoURL(sibling.getAttribute('href'))) return sibling;
          const sibDesc = sibling.querySelectorAll ? sibling.querySelectorAll('a[href]') : [];
          for (const a of sibDesc) { if (isVideoURL(a.getAttribute('href'))) return a; }
          sibling = sibling.previousElementSibling;
        }
        return null;
      };
      const findRentryImageAnchor = (element) => {
        if (!element) return null;
        if (isRentryImageAnchor(element)) return element;
        const closest = element.closest ? element.closest('a[href]') : null;
        if (isRentryImageAnchor(closest)) return closest;
        const descendants = element.querySelectorAll ? Array.from(element.querySelectorAll('a[href]')) : [];
        return descendants.find(isRentryImageAnchor) || null;
      };
      document.addEventListener("contextmenu", event => {
        const videoSelector = 'a[href]';
        const isRentry = window.location.hostname.toLowerCase().replace(/^www\\./, "") === "rentry.co";
        const cardSelector = '[data-href*="/post/"], [data-thumb-id], [data-href*="/hdporn/"], [data-href*="view_video.php"], [data-href*="/video-"], li, .pcVideoListItem, .videoBox, .videoUList, .phimage, article, section, .entry-text a, .entry-text article, .entry-text section, .entry-text div[style*="float"], .entry-text div[style*="display"]';
        const anchors = event.composedPath ? event.composedPath().filter(node => node?.matches?.(videoSelector)) : [];
        let anchor = anchors.find(node => isVideoAnchor(node)) ||
          (event.target && event.target.closest ? event.target.closest(videoSelector) : null);
        // For rentry.co, also try structural detection (thumbnail image) and known-host
        // anchors near the target before giving up and letting WebKit show its menu.
        if (isRentry && !isVideoAnchor(anchor)) {
          anchor = findRentryImageAnchor(event.target) || findVideoAnchor(event.target) || anchor;
        }
        if (isRentry && !isVideoAnchor(anchor)) return;
        const structural = isRentry && !isVideoURL(anchor?.getAttribute("href"));
        const anchorHref = structural ? abs(anchor?.getAttribute("href")) : "";
        const card = isRentry ? anchor : (event.target && event.target.closest ? (event.target.closest(cardSelector) || anchor?.closest(cardSelector)) : null);
        const cardHref = card?.getAttribute("data-href") || card?.getAttribute("data-url") || card?.getAttribute("href");
        const descendant = isRentry ? null : Array.from(card?.querySelectorAll(videoSelector) || []).find(node => isVideoURL(node.getAttribute("href")));
        const img = card?.querySelector("img") || anchor?.querySelector("img");
        const titleNode = card?.querySelector('h1, h2, h3, .title, .video-title, [class*="title"]') ||
          Array.from(card?.querySelectorAll('a[href*="/post/"], a[href*="/hdporn/"], a[href*="view_video.php"], a[href*="/video-"]') || [])
            .find(node => node !== anchor && usableTitle(node.textContent));
        const url = anchorHref ||
          videoHref(anchor?.getAttribute("href")) ||
          videoHref(cardHref) ||
          videoHref(descendant?.getAttribute("href")) ||
          document.location.href;
        const thumbnailURL = abs(img?.getAttribute("src")) ||
          abs(img?.getAttribute("data-src")) ||
          firstSrcsetURL(img?.getAttribute("srcset")) ||
          firstSrcsetURL(img?.getAttribute("data-srcset"));
        const title = usableTitle(titleNode?.getAttribute("title")) ||
          usableTitle(titleNode?.getAttribute("aria-label")) ||
          usableTitle(titleNode?.textContent) ||
          usableTitle(anchor?.getAttribute("title")) ||
          usableTitle(anchor?.getAttribute("aria-label")) ||
          usableTitle(anchor?.textContent) ||
          usableTitle(img?.getAttribute("alt")) ||
          document.title ||
          url;
        event.preventDefault();
        window.webkit?.messageHandlers?.viddlContext?.postMessage({ url, title, thumbnailURL, structural: structural ? 1 : 0, x: event.clientX, y: event.clientY });
      }, true);
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private weak var browser: PornHubBrowserViewModel?
        private weak var webView: PornHubContextMenuWebView?
        private var downloadedItems: [LibraryItem]
        private var lastDownloadedPayload: String?
        private let isSelected: (FeedItem) -> Bool
        private let toggleSelection: (FeedItem) -> Void
        private let onNavigationFinished: () -> Void
        private var observations: [NSKeyValueObservation] = []
        private var latestContext: [String: String]?
        private var latestContextIsStructuralRentry = false
        private var contextPanel: NSPanel?
        private var contextEventMonitor: Any?
        private var linkExtractionPanel: NSPanel?

        init(
            browser: PornHubBrowserViewModel,
            downloadedItems: [LibraryItem],
            isSelected: @escaping (FeedItem) -> Bool,
            toggleSelection: @escaping (FeedItem) -> Void,
            onNavigationFinished: @escaping () -> Void
        ) {
            self.browser = browser
            self.downloadedItems = downloadedItems
            self.isSelected = isSelected
            self.toggleSelection = toggleSelection
            self.onNavigationFinished = onNavigationFinished
        }

        func updateDownloadedIndicators(in webView: WKWebView, items: [LibraryItem], force: Bool = false) {
            downloadedItems = items
            let payload = PornHubBrowserWebView.downloadedIndicatorPayload(for: items)
            guard force || payload != lastDownloadedPayload else { return }
            lastDownloadedPayload = payload
            webView.evaluateJavaScript(PornHubBrowserWebView.downloadedIndicatorScript(for: items))
        }

        func attach(to webView: WKWebView) {
            self.webView = webView as? PornHubContextMenuWebView
            observations = [
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                    Task { @MainActor in self?.browser?.updateState(from: webView) }
                },
                webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
                    Task { @MainActor in self?.browser?.updateState(from: webView) }
                },
                webView.observe(\.url, options: [.new]) { [weak self] webView, _ in
                    Task { @MainActor in self?.browser?.updateState(from: webView) }
                }
            ]
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            latestContextIsStructuralRentry = false
            browser?.updateState(from: webView)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url,
                  let scheme = url.scheme?.lowercased(),
                  ["http", "https"].contains(scheme),
                  let site = browser?.site else {
                decisionHandler(.cancel)
                return
            }

            if URLTrustPolicy.isAllowed(url) && site.allows(url) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            browser?.updateState(from: webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            browser?.updateState(from: webView)
            webView.evaluateJavaScript(PornHubBrowserWebView.rentryLayoutScript)
            // A new document means the previous badge pass is gone. Force a
            // reinjection even when the library payload has not changed,
            // otherwise navigating between feed pages silently drops every
            // green downloaded check.
            updateDownloadedIndicators(in: webView, items: downloadedItems, force: true)
            onNavigationFinished()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            browser?.updateState(from: webView)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            browser?.updateState(from: webView)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  let rawContext = message.body as? [String: Any] else { return }
            latestContext = rawContext.reduce(into: [String: String]()) { output, element in
                output[element.key] = String(describing: element.value)
            }
            latestContextIsStructuralRentry = (rawContext["structural"] as? Bool)
                ?? ((rawContext["structural"] as? NSNumber)?.boolValue)
                ?? false
            showContextMenu(for: rawContext)
        }

        func viddlContext(for webView: WKWebView) -> (url: URL, title: String)? {
            let targetURL = latestContext.flatMap { contextURL(from: $0) } ?? webView.url
            guard let targetURL,
                  let site = browser?.site,
                  site.allows(targetURL) || (site == .rentry && latestContextIsStructuralRentry) else {
                return nil
            }

            let contextTitle = latestContext?["title"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = contextTitle.flatMap(Self.usableTitle)
                ?? webView.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                targetURL,
                title?.isEmpty == false ? title ?? targetURL.absoluteString : targetURL.absoluteString
            )
        }

        private static func usableTitle(_ title: String) -> String? {
            let normalized = title.lowercased()
            if ["previous image", "next image", "previous photo", "next photo", "previous slide", "next slide"].contains(normalized) {
                return nil
            }
            return title
        }

        private func showContextMenu(for rawContext: [String: Any]) {
            guard let webView,
                  let context = viddlContext(for: webView),
                  let item = feedItem(for: context) else { return }

            let x = rawContext["x"] as? Double ?? 12
            let y = rawContext["y"] as? Double ?? 12
            let point = webView.contextMenuAnchorPoint(clientX: x, clientY: y)
            let windowPoint = webView.convert(point, to: nil)
            let screenPoint = webView.window?.convertPoint(toScreen: windowPoint) ?? NSEvent.mouseLocation
            let menuSize = NSSize(width: 252, height: 332)
            let visibleFrame = (webView.window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            let menuOrigin = NSPoint(
                x: min(max(screenPoint.x, visibleFrame.minX + 8), visibleFrame.maxX - menuSize.width - 8),
                y: min(max(screenPoint.y - menuSize.height, visibleFrame.minY + 8), visibleFrame.maxY - menuSize.height - 8)
            )

            dismissContextMenu()
            let panel = NSPanel(
                contentRect: NSRect(origin: menuOrigin, size: menuSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.backgroundColor = NSColor.clear
            panel.collectionBehavior = NSWindow.CollectionBehavior([.transient, .ignoresCycle])
            panel.hasShadow = false
            panel.isMovable = false
            panel.isOpaque = false
            panel.level = NSWindow.Level.popUpMenu
            let accent = FeedSiteTheme.theme(for: browser?.site.host ?? PornHubFeedScraper.supportedHost).accent
            var actions = [
                AppContextMenuAction(isSelected(item) ? "Deselect" : "Select", systemImage: isSelected(item) ? "checkmark.circle.fill" : "circle", action: { [weak self] in self?.performToggleSelection(item) }),
                AppContextMenuAction("Extract download links", systemImage: "link.badge.plus", action: { [weak self] in self?.performLinkExtraction(item, accent: accent, origin: menuOrigin) }),
                AppContextMenuAction("Extract with LustreStudio", systemImage: "bolt.fill", action: { [weak self] in self?.performExtract(context) }),
                AppContextMenuAction("Toggle Watchlist", systemImage: "bookmark.fill", action: { [weak self] in self?.performToggleFavorite(context) })
            ]
            if DownloadedFeedIndex(items: VideoLibrary.shared.items).match(for: item) != nil {
                actions.append(AppContextMenuAction("Open in Library", systemImage: "checkmark.circle.fill", action: { [weak self] in self?.performOpenLibrary(context) }))
            }
            panel.contentView = NSHostingView(rootView: AppContextMenuView(
                title: context.title,
                subtitle: context.url.hostAndPathDisplay,
                accent: accent,
                actions: actions,
                dismiss: { [weak self] in self?.dismissContextMenu() }
            ))
            contextPanel = panel
            panel.orderFront(nil as Any?)
            contextEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                if event.type == .keyDown || event.window !== self?.contextPanel {
                    self?.dismissContextMenu()
                }
                return event
            }
        }

        private func contextURL(from context: [String: String]) -> URL? {
            guard let rawURL = context["url"] else { return nil }
            return URL(string: rawURL)
        }

        private func dismissContextMenu() {
            contextPanel?.close()
            contextPanel = nil
            if let contextEventMonitor {
                NSEvent.removeMonitor(contextEventMonitor)
                self.contextEventMonitor = nil
            }
        }

        private func performExtract(_ context: (url: URL, title: String)) {
            dismissContextMenu()
            guard let item = feedItem(for: context) else { return }
            Task { @MainActor in
                AppStateManager.shared.pendingExtractThumbnailURL = item.thumbnailURL
                AppStateManager.shared.pendingExtractThumbnailURLs = item.thumbnailURL.map { [item.url: $0] } ?? [:]
                AppStateManager.shared.pendingExtractTitles = [item.url: item.title]
                if item.url.isPornHubVideoPage {
                    AppStateManager.shared.pendingPornHubProfileActionURLs.insert(item.url)
                }
                AppStateManager.shared.pendingExtractShouldStart = true
                AppStateManager.shared.pendingExtractURL = item.url
                AppStateManager.shared.select(.home)
            }
        }

        private func performLinkExtraction(_ item: FeedItem, accent: Color, origin: NSPoint) {
            dismissContextMenu()
            linkExtractionPanel?.close()
            let model = FeedLinkExtractionModel(item: item)
            let panelSize = NSSize(width: 560, height: 430)
            let visibleFrame = (webView?.window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            let panelOrigin = NSPoint(
                x: min(max(origin.x, visibleFrame.minX + 8), visibleFrame.maxX - panelSize.width - 8),
                y: min(max(origin.y, visibleFrame.minY + 8), visibleFrame.maxY - panelSize.height - 8)
            )
            let panel = NSPanel(
                contentRect: NSRect(origin: panelOrigin, size: panelSize),
                styleMask: [.titled, .closable, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            panel.title = "Download links"
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.contentView = NSHostingView(rootView: FeedLinkExtractionPanel(
                model: model,
                accent: accent,
                download: { [weak self] quality in
                    self?.queueExtractedQuality(item: item, quality: quality)
                }
            ))
            linkExtractionPanel = panel
            panel.makeKeyAndOrderFront(nil)
            model.start()
        }

        private func queueExtractedQuality(item: FeedItem, quality: VideoQualityChoice) {
            let context = DownloadJobContext(megaRemotePath: "")
            let provider = LustreAgentProvider.identifier(for: item.url)
            let mediaKind: LustreAgentMediaKind
            switch quality.kind {
            case .direct: mediaKind = .direct
            case .hlsManifest: mediaKind = .hls
            case .pageUrl: mediaKind = .ytDlp
            }
            let selector = LustreAgentQualitySelector(
                provider: provider,
                mediaKind: mediaKind,
                formatSelector: quality.formatSelector
            )
            let assisted = LustreAgentAssistedResolution.loopback(
                mediaURLString: quality.url,
                headers: quality.headers,
                isHLS: quality.kind == .hlsManifest,
                title: item.title,
                resolutionMethod: quality.resolutionMethod,
                provider: provider
            ) ?? LustreAgentAssistedResolution.cloudCdnMirrorResolved(
                mediaURLString: quality.url,
                sourcePageURL: item.url,
                headers: quality.headers,
                isHLS: quality.kind == .hlsManifest,
                title: item.title,
                resolutionMethod: quality.resolutionMethod
            ) ?? LustreAgentAssistedResolution.epornerResolved(
                mediaURLString: quality.url,
                sourcePageURL: item.url,
                headers: quality.headers,
                isHLS: quality.kind == .hlsManifest,
                title: item.title,
                resolutionMethod: quality.resolutionMethod
            ) ?? LustreAgentAssistedResolution.directProviderResolved(
                mediaURLString: quality.url,
                sourcePageURL: item.url,
                headers: quality.headers,
                isHLS: quality.kind == .hlsManifest,
                title: item.title,
                resolutionMethod: quality.resolutionMethod,
                provider: provider
            )
            _ = DownloadJobRunner.shared.queue(
                sourcePageURL: item.url,
                preferredQualityLabel: quality.label,
                title: item.title,
                target: .local,
                context: context,
                selector: selector,
                assistedResolution: assisted
            )
            ToastQueue.shared.success("\(quality.label) added to Downloads.")
        }

        private func performToggleFavorite(_ context: (url: URL, title: String)) {
            dismissContextMenu()
            guard let item = feedItem(for: context) else { return }
            Task { @MainActor in
                WatchlistStore.shared.toggle(feedItem: item)
            }
        }

        private func performOpenLibrary(_ context: (url: URL, title: String)) {
            dismissContextMenu()
            guard let item = feedItem(for: context) else { return }
            Task { @MainActor in
                guard let match = DownloadedFeedIndex(items: VideoLibrary.shared.items).match(for: item) else { return }
                AppStateManager.shared.pendingLibraryItemID = match.libraryID
                AppStateManager.shared.select(.library)
            }
        }

        private func performToggleSelection(_ item: FeedItem) {
            dismissContextMenu()
            Task { @MainActor in
                toggleSelection(item)
            }
        }

        private func feedItem(for context: (url: URL, title: String)) -> FeedItem? {
            guard let browser else { return nil }
            return PornHubBrowserFeedMapper.preferredItem(
                title: context.title,
                url: context.url,
                detectedItems: browser.detectedItems,
                site: browser.site,
                allowStructuralRentry: latestContextIsStructuralRentry
            )
        }
    }
}

@MainActor
private final class FeedLinkExtractionModel: ObservableObject {
    enum State {
        case loading
        case resolved(VideoResultPresentation)
        case failed(String)
    }

    @Published private(set) var state: State = .loading
    let item: FeedItem
    private var started = false

    init(item: FeedItem) {
        self.item = item
    }

    func start() {
        guard !started else { return }
        started = true
        Task {
            do {
                let source = try await ExtractionCoordinator.extract(from: item.url)
                let presentation = VideoResultPresentation(
                    result: ExtractResult(url: item.url, source: source, error: nil),
                    fallbackThumbnailURL: item.thumbnailURL
                )
                guard !presentation.qualities.isEmpty else {
                    state = .failed("No downloadable links were found.")
                    return
                }
                state = .resolved(presentation)
                if item.url.isPornHubVideoPage {
                    Task { @MainActor in PornHubProfileActionsRunner.shared.likeAndFavorite(item.url) }
                }
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }
}

private struct FeedLinkExtractionPanel: View {
    @ObservedObject var model: FeedLinkExtractionModel
    let accent: Color
    let download: (VideoQualityChoice) -> Void
    @State private var temporaryMediaURLs: [String: URL] = [:]
    @State private var resolvingQualityKeys = Set<String>()
    @State private var resolutionErrors: [String: String] = [:]

    private var copyableURLs: [String] {
        switch model.state {
        case .resolved(let presentation):
            return presentation.qualities.map(\.url) + [model.item.url]
        case .loading, .failed:
            return [model.item.url]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 8) {
                    Text(model.item.title)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button {
                        let count = ClipboardManager.copyAll(copyableURLs)
                        ToastQueue.shared.success(count > 0 ? "Copied \(count) URL\(count == 1 ? "" : "s")" : "No URLs to copy")
                    } label: {
                        Label("Copy All URLs", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Text(model.item.url)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            Divider().overlay(Theme.borderSubtle)

            switch model.state {
            case .loading:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Extracting download links in the background…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: CGFloat.infinity, maxHeight: CGFloat.infinity)
            case .resolved(let presentation):
                HStack {
                    Label(presentation.siteName, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.success)
                    Spacer()
                    Text("\(presentation.qualities.count) qualities")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(presentation.qualities.enumerated()), id: \.offset) { _, quality in
                            qualityRow(quality: quality)
                        }
                    }
                }
            case .failed(let message):
                ContentUnavailableView("Extraction failed", systemImage: "exclamationmark.triangle.fill", description: Text(message))
                    .frame(maxWidth: CGFloat.infinity, maxHeight: CGFloat.infinity)
            }
        }
        .padding(18)
        .frame(minWidth: 540, minHeight: 390)
        .background(
            LinearGradient(
                colors: [Theme.surface1, Theme.surface0],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private func qualityRow(quality: VideoQualityChoice) -> some View {
        let key = qualityKey(quality: quality)
        let isDeferred = quality.kind == .pageUrl
        let temporaryURL = temporaryMediaURLs[key]
        let mediaURLString = temporaryURL?.absoluteString ?? quality.url

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(quality.label)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                Text(qualityKindLabel(quality.kind))
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.14), in: Capsule())
                Spacer()
                if isDeferred && temporaryURL == nil {
                    Button {
                        resolveTemporaryURL(for: quality, key: key)
                    } label: {
                        if resolvingQualityKeys.contains(key) {
                            Label("Resolving…", systemImage: "hourglass")
                        } else {
                            Label("Resolve URL", systemImage: "link")
                        }
                    }
                    .disabled(resolvingQualityKeys.contains(key))
                } else {
                    Button {
                        ClipboardManager.copy(mediaURLString)
                    } label: {
                        Label("Copy URL", systemImage: "doc.on.doc")
                    }
                    if let mediaURL = URL(string: mediaURLString) {
                        Button {
                            NSWorkspace.shared.open(mediaURL)
                        } label: {
                            Label("Open", systemImage: "safari")
                        }
                    }
                }
                Button {
                    download(quality)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                }
            }
            .buttonStyle(.borderless)

            if isDeferred && temporaryURL == nil {
                Text("This quality is deferred. Resolve it to reveal a temporary signed media URL; it may expire or be IP-bound.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(mediaURLString)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .lineLimit(3)
            }

            if let error = resolutionErrors[key] {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Theme.surface2.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.22), lineWidth: 0.6))
    }

    private func qualityKindLabel(_ kind: VideoSource.Kind) -> String {
        switch kind {
        case .direct: return "MP4"
        case .hlsManifest: return "HLS"
        case .pageUrl: return "YT-DLP"
        }
    }

    private func qualityKey(quality: VideoQualityChoice) -> String {
        "\(quality.label)|\(quality.formatSelector ?? quality.url)"
    }

    private func resolveTemporaryURL(for quality: VideoQualityChoice, key: String) {
        guard let sourcePageURL = URL(string: model.item.url),
              let formatSelector = quality.formatSelector else {
            resolutionErrors[key] = "This quality does not include a deferred format selector."
            return
        }
        resolvingQualityKeys.insert(key)
        resolutionErrors[key] = nil
        Task {
            defer { resolvingQualityKeys.remove(key) }
            do {
                temporaryMediaURLs[key] = try await YtDlpExtractor.resolveTemporaryMediaURL(
                    pageURL: sourcePageURL,
                    formatSelector: formatSelector
                )
            } catch {
                resolutionErrors[key] = error.localizedDescription
            }
        }
    }
}

private extension String {
    var isPornHubVideoPage: Bool {
        guard let url = URL(string: self),
              let host = url.host?.lowercased(),
              host == "pornhub.com" || host.hasSuffix(".pornhub.com"),
              url.path == "/view_video.php",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return false
        }
        return items.contains { $0.name == "viewkey" && !($0.value ?? "").isEmpty }
    }
}

@MainActor
final class PornHubProfileActionsRunner: NSObject, WKNavigationDelegate {
    static let shared = PornHubProfileActionsRunner()

    private var webView: WKWebView!
    private var activePageKey: String?
    private var timeoutTask: Task<Void, Never>?
    private var runningKeys = Set<String>()

    private override init() {
        super.init()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: configuration)
        view.navigationDelegate = self
        webView = view
    }

    func attach(to host: NSView) {
        guard webView.superview !== host else { return }
        webView.removeFromSuperview()
        webView.frame = host.bounds
        webView.autoresizingMask = [.width, .height]
        host.addSubview(webView)
    }

    func likeAndFavorite(_ rawURL: String) {
        guard activePageKey == nil,
              rawURL.isPornHubVideoPage,
              let url = URL(string: rawURL),
              let key = Self.videoKey(url),
              runningKeys.insert(key).inserted else { return }

        activePageKey = key
        Task { @MainActor in
            // The login window copies its WebKit cookies into the app's secure
            // cookie store. Rehydrate them into the action WebView explicitly so
            // this works after relaunch as well as in the original login session.
            await syncStoredCookiesIntoWebView()
            guard activePageKey == key else { return }
            webView.load(URLRequest(url: url))
            timeoutTask?.cancel()
            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(45))
                guard let self, self.activePageKey == key else { return }
                ToastQueue.shared.warning("Pornhub account actions timed out before the video page was ready.")
                self.finish()
            }
        }
    }

    private func syncStoredCookiesIntoWebView() async {
        let cookies = (HTTPCookieStorage.shared.cookies ?? []).filter {
            $0.domain.localizedCaseInsensitiveContains("pornhub.com") &&
                ($0.expiresDate == nil || $0.expiresDate! > Date())
        }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        for cookie in cookies {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.setCookie(cookie) { continuation.resume() }
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let pageURL = webView.url else { finish(); return }
        guard let host = pageURL.host?.lowercased(), host == "pornhub.com" || host.hasSuffix(".pornhub.com") else {
            finish()
            return
        }
        guard Self.videoKey(pageURL) == activePageKey else {
            ToastQueue.shared.warning("Pornhub account actions skipped: the page redirected away from the selected video.")
            finish()
            return
        }

        Task { @MainActor in
            do {
                guard let initial = try await webView.evaluateJavaScript(Self.applyActionsScript) as? String else {
                    ToastQueue.shared.warning("Pornhub did not expose its account controls for this video.")
                    finish()
                    return
                }
                switch initial {
                case "signed-out":
                    ToastQueue.shared.warning("Pornhub account actions skipped: sign in within the Feed browser first.")
                    finish()
                case "controls-unavailable":
                    ToastQueue.shared.warning("Pornhub account actions skipped: the video controls were unavailable.")
                    finish()
                case "already-set":
                    ToastQueue.shared.info("This video is already liked and in Pornhub Favorites.")
                    finish()
                case "submitted":
                    try? await Task.sleep(for: .seconds(2))
                    let rawStatus = try await webView.evaluateJavaScript(Self.verifyActionsScript) as? String
                    let status = rawStatus?.data(using: .utf8)
                        .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                    let liked = status?["liked"] as? Bool == true || Self.isSuccessfulHTTPStatus(status?["likeHTTP"])
                    let favorited = status?["favorited"] as? Bool == true || Self.isSuccessfulHTTPStatus(status?["favoriteHTTP"])
                    if liked && favorited {
                        ToastQueue.shared.success("Video liked and added to Pornhub Favorites.")
                    } else if liked || favorited {
                        ToastQueue.shared.warning("Pornhub confirmed only one action (Like HTTP \(Self.httpStatusText(status?["likeHTTP"])), Favorite HTTP \(Self.httpStatusText(status?["favoriteHTTP"]))).")
                    } else if status?["loggedIn"] as? Bool == false {
                        ToastQueue.shared.warning("Pornhub account actions skipped: the action browser is not signed in.")
                    } else {
                        ToastQueue.shared.warning("Pornhub did not confirm the actions (Like HTTP \(Self.httpStatusText(status?["likeHTTP"])), Favorite HTTP \(Self.httpStatusText(status?["favoriteHTTP"]))).")
                    }
                    finish()
                default:
                    ToastQueue.shared.warning("Pornhub account actions could not determine the video state safely.")
                    finish()
                }
            } catch {
                ToastQueue.shared.warning("Pornhub account actions failed: \(error.localizedDescription)")
                finish()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        ToastQueue.shared.warning("Pornhub account actions could not load the video page.")
        finish()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        ToastQueue.shared.warning("Pornhub account actions could not load the video page.")
        finish()
    }

    private func finish() {
        if let activePageKey { runningKeys.remove(activePageKey) }
        activePageKey = nil
        timeoutTask?.cancel()
        timeoutTask = nil
    }

    private static func videoKey(_ url: URL) -> String? {
        guard url.path == "/view_video.php",
              let host = url.host?.lowercased(),
              host == "pornhub.com" || host.hasSuffix(".pornhub.com"),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let key = components.queryItems?.first(where: { $0.name == "viewkey" })?.value,
              !key.isEmpty else { return nil }
        return key
    }

    private static func isSuccessfulHTTPStatus(_ value: Any?) -> Bool {
        guard let status = value as? Int else { return false }
        return (200..<300).contains(status)
    }

    private static func httpStatusText(_ value: Any?) -> String {
        (value as? Int).map(String.init) ?? "not observed"
    }

    private static let applyActionsScript = #"""
    (() => {
      const widget = window.WIDGET_RATINGS_LIKE_FAV;
      const truthy = value => value === true || value === 1 || value === "1";
      if (!(truthy(window.isLoggedInUser) || truthy(widget?.loggedIn) || truthy(window.isLoggedIn))) return "signed-out";
      const like = document.querySelector(".js-voteUp[aria-label='vote up button'], .js-voteUp");
      const favorite = document.querySelector(".js-favoriteBtn");
      if (!like || !favorite) return "controls-unavailable";
      if (!window.__lustrePornHubActionResponses) window.__lustrePornHubActionResponses = [];
      const isActionURL = raw => {
        try {
          const path = new URL(raw, location.href).pathname;
          return path.endsWith("/video/favourite") || path.includes("/api/v1/video/rate");
        } catch (_) { return false; }
      };
      if (!window.__lustrePornHubActionTransportPatched) {
        window.__lustrePornHubActionTransportPatched = true;
        const originalFetch = window.fetch;
        window.fetch = function(input, init) {
          const raw = typeof input === "string" ? input : input?.url;
          return originalFetch.apply(this, arguments).then(response => {
            if (isActionURL(raw)) window.__lustrePornHubActionResponses.push({ path: new URL(raw, location.href).pathname, status: response.status });
            return response;
          });
        };
        const originalOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function(method, rawURL) {
          this.__lustrePornHubActionURL = rawURL;
          return originalOpen.apply(this, arguments);
        };
        const originalSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.send = function() {
          this.addEventListener("loadend", () => {
            const raw = this.__lustrePornHubActionURL;
            if (isActionURL(raw)) window.__lustrePornHubActionResponses.push({ path: new URL(raw, location.href).pathname, status: this.status });
          }, { once: true });
          return originalSend.apply(this, arguments);
        };
      }
      const active = element => {
        if (!element) return false;
        if (element.getAttribute("aria-pressed") === "true") return true;
        return Array.from(element.classList).some(name => /^(active|liked|voted|selected|is-active|is-liked|is-favorite|favorited)$/i.test(name));
      };
      const vote = String(widget?.currentVote ?? widget?.userVote ?? "").toLowerCase();
      const isLiked = active(like) || ["1", "up", "like", "liked"].includes(vote);
      const isFavorited = Number(widget?.isFavourite) === 1 || active(favorite);
      window.__lustrePornHubActions = { likeClicked: false, favoriteClicked: false };
      if (!isLiked) { like.click(); window.__lustrePornHubActions.likeClicked = true; }
      if (!isFavorited) { favorite.click(); window.__lustrePornHubActions.favoriteClicked = true; }
      if (isLiked && isFavorited) return "already-set";
      return "submitted";
    })()
    """#

    private static let verifyActionsScript = #"""
    (() => {
      const widget = window.WIDGET_RATINGS_LIKE_FAV;
      const truthy = value => value === true || value === 1 || value === "1";
      const loggedIn = truthy(window.isLoggedInUser) || truthy(widget?.loggedIn) || truthy(window.isLoggedIn);
      const like = document.querySelector(".js-voteUp[aria-label='vote up button'], .js-voteUp");
      const favorite = document.querySelector(".js-favoriteBtn");
      const active = element => !!element && (
        element.getAttribute("aria-pressed") === "true" ||
        Array.from(element.classList).some(name => /^(active|liked|voted|selected|is-active|is-liked|is-favorite|favorited)$/i.test(name))
      );
      const liked = active(like) || ["1", "up", "like", "liked"].includes(String(widget?.currentVote ?? widget?.userVote ?? "").toLowerCase());
      const favorited = Number(widget?.isFavourite) === 1 || active(favorite);
      const responses = window.__lustrePornHubActionResponses || [];
      const statusFor = matcher => {
        const matches = responses.filter(entry => matcher(entry.path));
        return matches.length ? matches[matches.length - 1].status : undefined;
      };
      const likeHTTP = statusFor(path => path.includes("/api/v1/video/rate"));
      const favoriteHTTP = statusFor(path => path.endsWith("/video/favourite"));
      return JSON.stringify({
        loggedIn,
        liked: liked || active(like),
        favorited: favorited || active(favorite),
        likeHTTP,
        favoriteHTTP
      });
    })()
    """#
}

struct PornHubBrowserLoadingOverlay: View {
    let progress: Double
    let accent: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.performanceProfile) private var performanceProfile

    private var allowsMotion: Bool {
        !reduceMotion && performanceProfile.allowsLoadingAnimation
    }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.black.opacity(0.28))
                    Capsule()
                        .fill(accent.opacity(0.72))
                        .frame(width: max(36, proxy.size.width * max(0.08, min(progress, 1))))
                        .shadow(color: accent.opacity(allowsMotion ? 0.22 : 0), radius: 5)
                }
            }
            .frame(width: 180, height: 4)

            Text("Loading")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.54), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent.opacity(0.22), lineWidth: 0.7))
        .opacity(allowsMotion ? 0.92 : 0.78)
        .transition(allowsMotion ? .opacity.combined(with: .scale(scale: 0.985)) : .opacity)
        .allowsHitTesting(false)
    }
}

private final class PornHubContextMenuWebView: WKWebView {
    func contextMenuAnchorPoint(clientX: Double, clientY: Double) -> NSPoint {
        let x = min(max(CGFloat(clientX), bounds.minX), bounds.maxX)
        let rawY = CGFloat(clientY)
        let y = isFlipped
            ? min(max(rawY, bounds.minY), bounds.maxY)
            : min(max(bounds.height - rawY, bounds.minY), bounds.maxY)
        return NSPoint(x: x, y: y)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        nil
    }
}
