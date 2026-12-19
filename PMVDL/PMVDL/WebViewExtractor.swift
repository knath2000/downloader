import WebKit
import Foundation
import SwiftUI
import AppKit

@MainActor
final class ExtractionVerificationCoordinator: ObservableObject {
    struct Request: Identifiable {
        let id = UUID()
        let url: URL
    }

    static let shared = ExtractionVerificationCoordinator()

    @Published private(set) var request: Request?

    private init() {}

    func requestVerification(for url: URL) {
        guard request?.url != url else { return }
        request = Request(url: url)
    }

    func finishVerification() {
        request = nil
    }
}

@MainActor
class WebViewExtractor {
    static let shared = WebViewExtractor()

    private init() {} // Prevent external instantiation

    /// Load a page in WebView and extract video URL from the DOM after JavaScript execution.
    ///
    /// `activatePlayerGate` is for provider players that hide their source behind an in-page
    /// challenge (currently the DoodStream/Playmogo Turnstile player gate). It clicks the
    /// player's play button after load so the widget renders, the challenge can clear itself,
    /// and the player performs the `/pass_md5/` request our candidate collector can capture.
    func extractVideoUrl(
        from url: URL,
        timeout: TimeInterval = 10,
        activatePlayerGate: Bool = false
    ) async throws -> String {
        guard URLTrustPolicy.isAllowed(url) else { throw WebViewError.invalidURL }
        let task = WebViewExtractorTask()
        // The task stays alive in memory for as long as this 'await' is suspended
        return try await task.extract(url: url, timeout: timeout, activatePlayerGate: activatePlayerGate)
    }
}

@MainActor
private class WebViewExtractorTask: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<String, Error>?
    private var lastNavigationUrl: URL?
    private var redirectCount: Int = 0
    private var isFirstNavigation = true
    private var startTime: Date = Date()
    private var targetUrl: URL?
    private var finalUrl: URL?
    private var isCloudflareChallenge = false
    private var isPlayerGate = false
    private var activatePlayerGate = false
    private var hasStartedPolling = false
    private let messageHandlerName = "videoCandidate"
    
    func extract(url: URL, timeout: TimeInterval, activatePlayerGate: Bool = false) async throws -> String {
        guard URLTrustPolicy.isAllowed(url) else { throw WebViewError.invalidURL }
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            self.startTime = Date()
            self.targetUrl = url
            self.isCloudflareChallenge = false
            self.isPlayerGate = false
            self.activatePlayerGate = activatePlayerGate
            self.hasStartedPolling = false

            // Create webView with proper configuration
            let configuration = WKWebViewConfiguration()
            configuration.preferences.javaScriptEnabled = true
            configuration.websiteDataStore = .default()
            if activatePlayerGate {
                // Turnstile renders a sized widget; a zero-sized offscreen view can prevent it
                // from mounting. A normal viewport is enough even without a window.
                configuration.mediaTypesRequiringUserActionForPlayback = []
            }
            configuration.userContentController.add(self, name: messageHandlerName)
            configuration.userContentController.addUserScript(WKUserScript(
                source: Self.candidateCollectorScript(handlerName: messageHandlerName),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))

            let frame = activatePlayerGate
                ? CGRect(x: 0, y: 0, width: 1280, height: 720)
                : .zero
            self.webView = WKWebView(frame: frame, configuration: configuration)
            self.webView?.navigationDelegate = self

            let request = URLRequest(url: url)
            self.webView?.load(request)

            // Increased timeout safety switch
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                if let c = self.continuation {
                    Log.extractionWebView.debug("Timeout reached after \(timeout, privacy: .public) seconds")
                    self.continuation = nil
                    self.cleanup()
                    c.resume(throwing: self.isCloudflareChallenge ? WebViewError.cloudflareChallenge : WebViewError.timeout)
                }
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == messageHandlerName,
              let body = message.body as? [String: Any],
              let rawUrl = body["url"] as? String else {
            return
        }

        let type = body["type"] as? String ?? "message"
        _ = handleCandidate(rawUrl, type: type)
    }
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated || navigationAction.navigationType == .other {
            Log.extractionWebView.debug("Starting navigation to: \(navigationAction.request.url?.absoluteString ?? "unknown", privacy: .public)")
        }

        lastNavigationUrl = navigationAction.request.url
        if isFirstNavigation {
            isFirstNavigation = false
        } else {
            redirectCount += 1
            Log.extractionWebView.debug("Redirect #\(self.redirectCount, privacy: .public): \(navigationAction.request.url?.absoluteString ?? "unknown", privacy: .public)")
        }
        guard let target = navigationAction.request.url,
              URLTrustPolicy.isAllowed(target) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let loadTime = Date().timeIntervalSince(startTime)
        let currentUrl = webView.url
        Log.extractionWebView.debug("Page loaded after \(loadTime, privacy: .public) seconds. Redirect count: \(self.redirectCount, privacy: .public), Final URL: \(currentUrl?.absoluteString ?? "nil", privacy: .public)")

        guard let currentUrl = currentUrl,
              let scheme = currentUrl.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              currentUrl.absoluteString != "about:blank",
              !currentUrl.absoluteString.hasPrefix("about:srcdoc") else {
            Log.extractionWebView.debug("Skipping non-HTTP(S) or about: page")
            return
        }

        let urlString = currentUrl.absoluteString
        if urlString.contains("challenges.cloudflare.com") || urlString.contains("turnstile") {
            Log.extractionWebView.debug("Detected Cloudflare challenge URL")
            isCloudflareChallenge = true
        }

        // Store the final URL after redirects
        self.finalUrl = currentUrl

        if !hasStartedPolling {
            hasStartedPolling = true
            webView.evaluateJavaScript(Self.cloudflareProbeScript) { [weak self] result, _ in
                guard let self else { return }
                let page = result as? String ?? ""
                let playerGate = Self.pageHasPlayerGate(page)
                let challengePage = Self.pageLooksLikeCloudflareChallenge(page) && !playerGate

                self.isPlayerGate = playerGate
                if challengePage {
                    Log.extractionWebView.debug("Detected Cloudflare challenge page")
                    self.isCloudflareChallenge = true
                } else if playerGate {
                    Log.extractionWebView.debug("Detected provider player gate (Turnstile)")
                    // Report as a verification case if the gate cannot clear itself, so the app
                    // can offer the interactive verification pane instead of failing outright.
                    self.isCloudflareChallenge = true
                    if self.activatePlayerGate {
                        // The gate's click handler is attached on document ready; give it a beat.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            self.clickPlayerGate()
                        }
                    }
                }

                let pollingDelay: TimeInterval = challengePage
                    ? 20
                    : (playerGate ? 4 : (urlString.contains("/e/") ? 10 : 5))
                Log.extractionWebView.debug("Will start polling in \(pollingDelay, privacy: .public) seconds...")
                DispatchQueue.main.asyncAfter(deadline: .now() + pollingDelay) {
                    self.executeScript()
                }
            }
        } else if activatePlayerGate {
            // A challenge reload lands here. Click play again so the validated player starts.
            Log.extractionWebView.debug("Gate retry click (gate detected: \(self.isPlayerGate ? "yes" : "no", privacy: .public))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.clickPlayerGate()
            }
        }
    }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        Log.extractionWebView.error("Navigation failed: \(error.localizedDescription, privacy: .public) (Code: \(nsError.code, privacy: .public))")
        // Don't cancel immediately for cancelled requests (-999) - these might be normal during redirects
        if nsError.code != -999, let c = self.continuation {
            self.continuation = nil
            self.cleanup()
            c.resume(throwing: error)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        Log.extractionWebView.error("Provisional navigation failed: \(error.localizedDescription, privacy: .public) (Code: \(nsError.code, privacy: .public))")
        // Don't cancel immediately for cancelled requests (-999) - these might be normal during redirects
        if nsError.code != -999, let c = self.continuation {
            self.continuation = nil
            self.cleanup()
            c.resume(throwing: error)
        }
    }
    
    private func executeScript() {
        Log.extractionWebView.debug("Starting URL polling...")
        pollForVideoUrl(attempt: 1, maxAttempts: 60) // Poll for up to 60 seconds
    }

    private func pollForVideoUrl(attempt: Int, maxAttempts: Int) {
        // Simplified, more defensive JavaScript - each section wrapped in try-catch
        let script = """
        (function() {
            try {
                var result = null;
                
                // Check for video element with actual src
                try {
                    var videoElements = document.querySelectorAll("video");
                    for (var v = 0; v < videoElements.length; v++) {
                        var videoElement = videoElements[v];
                        var src = videoElement.currentSrc || videoElement.src;
                        if (src && src.length > 0 && !src.startsWith("blob:") && !src.startsWith("data:") &&
                            (src.includes(".mp4") || src.includes(".m3u8") || src.includes("dood.video") || src.includes("mxcontent.net"))) {
                            return {url: src, type: "video_element"};
                        }
                    }
                } catch(e) {}

                // Check for source elements
                try {
                    var sources = document.querySelectorAll("video source");
                    for (var i = 0; i < sources.length; i++) {
                        var s = sources[i].src || sources[i].getAttribute("src");
                        if (s && s.trim().length > 0 && !s.startsWith("blob:") && !s.startsWith("data:") &&
                            (s.includes(".mp4") || s.includes(".m3u8") || s.includes("dood.video") || s.includes("mxcontent.net"))) {
                            return {url: s.trim(), type: "source_element"};
                        }
                    }
                } catch(e) {}

                // Check for JWPlayer
                try {
                    if (window.jwplayer) {
                        var player = window.jwplayer();
                        if (player && player.getPlaylist) {
                            var playlist = player.getPlaylist();
                            if (playlist && playlist[0] && playlist[0].file &&
                                (playlist[0].file.includes(".mp4") || playlist[0].file.includes(".m3u8") || playlist[0].file.includes("dood.video") || playlist[0].file.includes("mxcontent.net"))) {
                                return {url: playlist[0].file, type: "jwplayer"};
                            }
                        }
                    }
                } catch(e) {}

                // Check for global variables
                try {
                    var globalVars = ["videoUrl", "mp4", "file", "src", "download_url", "downloadUrl", "source", "video_url", "video", "media"];
                    for (var i = 0; i < globalVars.length; i++) {
                        var val = window[globalVars[i]];
                        if (val && typeof val === "string" && val.trim().length > 0) {
                            return {url: val.trim(), type: "global_variable"};
                        }
                    }
                } catch(e) {}

                // Check script tags for dood.video URLs
                try {
                    var allScripts = document.querySelectorAll("script");
                    for (var i = 0; i < allScripts.length; i++) {
                        var text = allScripts[i].textContent || "";
                        if (text.includes("dood.video")) {
                            var regex = /https:\\/\\/[^"'\\s]*dood\\.video[^"'\\s]*/g;
                            var match = text.match(regex);
                            if (match && match[0]) {
                                return {url: match[0], type: "script_injection"};
                            }
                        }
                    }
                } catch(e) {}

                // Check all elements for dood.video URLs (sample)
                try {
                    var allElements = document.querySelectorAll("*");
                    var count = Math.min(allElements.length, 500);
                    for (var i = 0; i < count; i++) {
                        var html = allElements[i].outerHTML || "";
                        if (html.includes("dood.video")) {
                            var regex = /https:\\/\\/[^"'\\s]*dood\\.video[^"'\\s]*/g;
                            var match = html.match(regex);
                            if (match && match[0]) {
                                return {url: match[0], type: "html_attribute"};
                            }
                        }
                    }
                } catch(e) {}

                // Check page URL as fallback
                try {
                    var pageUrl = window.location.href;
                    if (pageUrl && pageUrl.includes("dood.video")) {
                        return {url: pageUrl, type: "page_url"};
                    }
                } catch(e) {}

                // Check for iframe src
                try {
                    var iframes = document.querySelectorAll("iframe");
                    for (var i = 0; i < iframes.length; i++) {
                        var src = iframes[i].src || "";
                        if (src && src.includes("dood.video")) {
                            return {url: src, type: "iframe_src"};
                        }
                    }
                } catch(e) {}

                // Check for dynamically loaded content in common containers
                try {
                    var containers = document.querySelectorAll("div, section, #player, .player, #video, .video");
                    var containerCount = Math.min(containers.length, 50);
                    for (var i = 0; i < containerCount; i++) {
                        var html = containers[i].innerHTML || "";
                        if (html.includes("dood.video")) {
                            var regex = /https:\\/\\/[^"'\\s]*dood\\.video[^"'\\s]*/g;
                            var match = html.match(regex);
                            if (match && match[0]) {
                                return {url: match[0], type: "container_content"};
                            }
                        }
                    }
                } catch(e) {}

                // Check body text for URLs
                try {
                    var bodyText = document.body ? (document.body.innerText || "") : "";
                    var urlMatch = bodyText.match(/https:\\/\\/[^\\s"'<>]+\\.(mp4|m3u8|mkv)[^\\s"'<>]*/gi);
                    if (urlMatch && urlMatch[0]) return {url: urlMatch[0], type: "body_text"};
                } catch(e) {}

                // Check data attributes
                try {
                    var elementsWithData = document.querySelectorAll("[data-src], [data-url], [data-video]");
                    for (var i = 0; i < elementsWithData.length; i++) {
                        var el = elementsWithData[i];
                        for (var attr of ["data-src", "data-url", "data-video"]) {
                            var val = el.getAttribute(attr);
                            if (val && val.includes("dood.video")) {
                                return {url: val, type: "data_attribute"};
                            }
                        }
                    }
                } catch(e) {}

                return null;
            } catch(e) {
                console.log("[JS] Error in extraction: " + e.message);
                return null;
            }
        })();
        """

        webView?.evaluateJavaScript(script) { [weak self] result, error in
            guard let self = self else { return }

            if let error = error {
                Log.extractionWebView.error("JavaScript evaluation error: \(error.localizedDescription, privacy: .public) (Code: \((error as NSError).code, privacy: .public))")
                // Continue polling instead of failing immediately
                if attempt < maxAttempts {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        self.pollForVideoUrl(attempt: attempt + 1, maxAttempts: maxAttempts)
                    }
                } else {
                    self.handlePollingExhausted()
                }
                return
            }

            if let resultDict = result as? [String: Any] {
                // Check if result contains an error
                if let errorMsg = resultDict["error"] as? String {
                    Log.extractionWebView.error("JavaScript execution error: \(errorMsg, privacy: .public)")
                    if attempt < maxAttempts {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            self.pollForVideoUrl(attempt: attempt + 1, maxAttempts: maxAttempts)
                        }
                    } else {
                        self.handlePollingExhausted()
                    }
                    return
                }

                if let videoUrl = resultDict["url"] as? String, !videoUrl.isEmpty {
                    let type = resultDict["type"] as? String ?? "poll"
                    if self.handleCandidate(videoUrl, type: type) {
                        return
                    }
                }
            }

            // If no URL found and we haven't exceeded max attempts, poll again
            if attempt < maxAttempts {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    self.pollForVideoUrl(attempt: attempt + 1, maxAttempts: maxAttempts)
                }
            } else {
                self.handlePollingExhausted()
            }
        }
    }

    private func handlePollingExhausted() {
        Log.extractionWebView.debug("No video URL found after polling")
        // If no video-specific URL is found, use the final page URL if it contains dood.video
        if let final = self.finalUrl, final.absoluteString.contains("dood.video") {
            let urlString = final.absoluteString
            if isFinalDoodVideoUrl(urlString) {
                Log.extractionWebView.info("Using final page URL: \(urlString, privacy: .public)")
                let continuation = self.continuation
                self.continuation = nil
                cleanup()
                continuation?.resume(returning: urlString)
                return
            } else {
                Log.extractionWebView.debug("Final page URL is not a valid video URL: \(urlString, privacy: .public)")
            }
        }
        finishWithoutVideo()
    }

    private func finishWithoutVideo() {
        guard let continuation else { return }
        self.continuation = nil
        webView?.evaluateJavaScript(Self.cloudflareProbeScript) { [weak self] result, _ in
            guard let self else { return }
            let isChallenge = self.isCloudflareChallenge || Self.pageLooksLikeCloudflareChallenge(result as? String ?? "")
            self.cleanup()
            continuation.resume(throwing: isChallenge ? WebViewError.cloudflareChallenge : WebViewError.noVideoUrlFound)
        }
    }

    private static let cloudflareProbeScript = "document.title + '\\n' + (document.body ? document.body.innerText : '') + '\\n' + (document.documentElement ? document.documentElement.innerHTML : '')"

    private static func pageLooksLikeCloudflareChallenge(_ page: String) -> Bool {
        let lower = page.lowercased()
        // Never treat the provider's own Turnstile player gate as an unpassable interstitial.
        if pageHasPlayerGate(page) { return false }
        return lower.contains("just a moment") || lower.contains("cf-chl") || lower.contains("cf-turnstile") ||
            lower.contains("challenges.cloudflare.com") || lower.contains("challenge-platform")
    }

    /// True when the page is a provider player that renders a Cloudflare Turnstile widget before
    /// it exposes any media (currently DoodStream clones such as `my3cloud.com`). These pages
    /// contain "turnstile" in their markup, so they must be distinguished from real Cloudflare
    /// interstitials.
    private static func pageHasPlayerGate(_ page: String) -> Bool {
        let lower = page.lowercased()
        guard lower.contains("turnstile") || lower.contains("gc_response") else { return false }
        return lower.contains("video_player") || lower.contains("captcha_l") ||
            lower.contains("captcha-player") || lower.contains("jwplayer(")
    }

    /// Clicks the gated player's play button once per document so the Turnstile widget renders
    /// and, when Cloudflare can clear it silently, the player performs its `/pass_md5/` request.
    private func clickPlayerGate() {
        guard activatePlayerGate else { return }
        webView?.evaluateJavaScript(Self.playerGateActivationScript) { [weak self] result, error in
            guard let self else { return }
            if let error {
                Log.extractionWebView.debug("Player gate activation failed: \(error.localizedDescription, privacy: .public)")
                return
            }
            Log.extractionWebView.debug("Player gate activation: \(String(describing: result), privacy: .public)")
        }
    }

    private static let playerGateActivationScript = """
    (function() {
        try {
            var video = document.querySelector("video");
            if (video && (video.currentSrc || video.src)) { return "playing"; }
            var button = document.querySelector(".captcha_l") ||
                         document.querySelector("#video_player .vjs-big-play-button") ||
                         document.querySelector(".vjs-big-play-button");
            if (!button) { button = document.querySelector("video"); }
            if (!button) { return "none"; }
            if (button.__viddlGateClicked) { return "already-clicked"; }
            button.__viddlGateClicked = true;
            button.click();
            return "clicked";
        } catch (e) {
            return "error";
        }
    })();
    """

    private func handleCandidate(_ rawUrl: String, type: String) -> Bool {
        guard let candidate = normalizedCandidate(rawUrl),
              let trusted = URLTrustPolicy.validated(candidate),
              trusted.absoluteString == candidate,
              candidate != targetUrl?.absoluteString else {
            return false
        }

        guard !isRejectedAsset(candidate) else {
            Log.extractionWebView.debug("Skipping invalid URL via \(type, privacy: .public): \(candidate, privacy: .public)")
            return false
        }

        if isFinalDoodVideoUrl(candidate) || isFullCloudMediaUrl(candidate) || isMixDropMediaUrl(candidate) {
            Log.extractionWebView.info("Found candidate URL via \(type, privacy: .public): \(candidate, privacy: .public)")
            let c = continuation
            continuation = nil
            cleanup()
            c?.resume(returning: candidate)
            return true
        }

        if candidate.lowercased().contains("dood.video") || candidate.lowercased().contains("cloudatacdn.com") || candidate.lowercased().contains("mxcontent.net") {
            Log.extractionWebView.debug("Observed intermediate URL via \(type, privacy: .public): \(candidate, privacy: .public)")
            return false
        }

        return false
    }

    private func cleanup() {
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: messageHandlerName)
        webView?.navigationDelegate = nil
        webView = nil
    }

    private func normalizedCandidate(_ rawUrl: String) -> String? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("blob:") || trimmed.hasPrefix("data:") {
            return nil
        }
        if trimmed.hasPrefix("//") {
            return "https:" + trimmed
        }
        return trimmed
    }

    private func isRejectedAsset(_ url: String) -> Bool {
        let lower = url.lowercased()
        if lower.contains("no_video") || lower.contains("placeholder") || lower.contains("favicon") {
            return true
        }

        let path = URL(string: url)?.path.lowercased() ?? lower.components(separatedBy: "?").first ?? lower
        let rejectedExtensions = [".ico", ".svg", ".png", ".jpg", ".jpeg", ".gif", ".webp", ".css", ".js"]
        if rejectedExtensions.contains(where: { path.hasSuffix($0) }) {
            return true
        }

        return false
    }

    private func isFinalDoodVideoUrl(_ url: String) -> Bool {
        guard !isRejectedAsset(url),
              let components = URLComponents(string: url),
              let host = components.host?.lowercased(),
              host.contains("dood.video") else {
            return false
        }

        let path = components.percentEncodedPath
        guard !path.isEmpty, path != "/" else { return false }
        let queryItems = components.queryItems ?? []
        return queryItems.contains(where: { $0.name == "token" }) &&
            queryItems.contains(where: { $0.name == "expiry" })
    }

    private func isFullCloudMediaUrl(_ url: String) -> Bool {
        guard !isRejectedAsset(url),
              let components = URLComponents(string: url),
              let host = components.host?.lowercased(),
              host.contains("cloudatacdn.com") else {
            return false
        }

        let path = components.percentEncodedPath
        guard path.contains("~"), path.count > 12 else { return false }
        let queryItems = components.queryItems ?? []
        return queryItems.contains(where: { $0.name == "token" }) &&
            queryItems.contains(where: { $0.name == "expiry" })
    }

    private func isMixDropMediaUrl(_ url: String) -> Bool {
        guard !isRejectedAsset(url),
              let components = URLComponents(string: url),
              let host = components.host?.lowercased(),
              host == "mxcontent.net" || host.hasSuffix(".mxcontent.net") else {
            return false
        }
        let path = components.percentEncodedPath.lowercased()
        if path.contains(".mp4") {
            return true
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: true)
        return segments.count >= 3 && segments[0] == "d" && !segments[1].isEmpty && !segments[2].isEmpty
    }

    private static func candidateCollectorScript(handlerName: String) -> String {
        """
        (function() {
            if (window.__viddlCollectorInstalled) return;
            window.__viddlCollectorInstalled = true;

            var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName);
            if (!handler) return;

            function makeFullCandidate(value) {
                try {
                    if (!value) return null;
                    var text = String(value).trim();
                    if (!text) return null;
                    if (text.indexOf("//") === 0) text = "https:" + text;
                    if (text.indexOf("cloudatacdn.com") === -1 || text.indexOf("~") === -1) return text;
                    if (text.indexOf("?token=") !== -1 || text.indexOf("&token=") !== -1) return text;
                    if (typeof window.makePlay === "function") return text + window.makePlay();
                    return text;
                } catch (e) {
                    return value;
                }
            }

            function report(value, type) {
                try {
                    if (!value) return;
                    var text = makeFullCandidate(value);
                    if (!text || text.indexOf("blob:") === 0 || text.indexOf("data:") === 0) return;
                    if (text.indexOf("dood.video") === -1 && text.indexOf("cloudatacdn.com") === -1 && text.indexOf("mxcontent.net") === -1) return;
                    handler.postMessage({ url: text, type: type || "unknown", page: window.location.href });
                } catch (e) {}
            }

            function reportSourceObject(value, type) {
                try {
                    if (!value) return;
                    if (typeof value === "string") {
                        report(value, type);
                    } else if (value.src) {
                        report(value.src, type + ":src");
                    } else if (value.file) {
                        report(value.file, type + ":file");
                    } else if (Array.isArray(value)) {
                        for (var i = 0; i < value.length; i++) reportSourceObject(value[i], type + ":item");
                    } else {
                        scanText(JSON.stringify(value), type + ":json");
                    }
                } catch (e) {}
            }

            function scanText(text, type) {
                try {
                    if (!text) return;
                    var matches = String(text).match(/(?:https?:)?\\/\\/[^"'\\s<>]+(?:dood\\.video|cloudatacdn\\.com|mxcontent\\.net)[^"'\\s<>]*/gi);
                    if (!matches) return;
                    for (var i = 0; i < matches.length; i++) report(matches[i], type);
                } catch (e) {}
            }

            function scanElement(el, type) {
                try {
                    if (!el) return;
                    var attrs = ["src", "href", "data-src", "data-url", "data-video", "poster"];
                    for (var i = 0; i < attrs.length; i++) report(el.getAttribute && el.getAttribute(attrs[i]), type + ":" + attrs[i]);
                    if (el.currentSrc) report(el.currentSrc, type + ":currentSrc");
                    if (el.src) report(el.src, type + ":src");
                    if (el.href) report(el.href, type + ":href");
                    scanText(el.outerHTML, type + ":html");
                } catch (e) {}
            }

            function scanDocument(type) {
                try {
                    report(window.location.href, type + ":location");
                    scanText(document.documentElement && document.documentElement.innerHTML, type + ":document");
                    var nodes = document.querySelectorAll("video, source, iframe, a, script, [src], [href], [data-src], [data-url], [data-video]");
                    for (var i = 0; i < nodes.length; i++) scanElement(nodes[i], type);
                } catch (e) {}
            }

            try {
                var originalFetch = window.fetch;
                if (originalFetch) {
                    window.fetch = function(input, init) {
                        try {
                            report(typeof input === "string" ? input : input && input.url, "fetch");
                        } catch (e) {}
                        return originalFetch.apply(this, arguments).then(function(response) {
                            try {
                                report(response && response.url, "fetch:response");
                                if (response && response.clone) {
                                    response.clone().text().then(function(text) {
                                        scanText(text, "fetch:body");
                                        report(text, "fetch:body");
                                    }).catch(function() {});
                                }
                            } catch (e) {}
                            return response;
                        });
                    };
                }
            } catch (e) {}

            try {
                var originalOpen = XMLHttpRequest.prototype.open;
                XMLHttpRequest.prototype.open = function(method, url) {
                    this.__viddlUrl = url;
                    report(url, "xhr");
                    return originalOpen.apply(this, arguments);
                };
                var originalSend = XMLHttpRequest.prototype.send;
                XMLHttpRequest.prototype.send = function() {
                    try {
                        this.addEventListener("load", function() {
                            try {
                                report(this.responseURL || this.__viddlUrl, "xhr:response");
                                if (typeof this.responseText === "string") {
                                    scanText(this.responseText, "xhr:body");
                                    report(this.responseText, "xhr:body");
                                }
                            } catch (e) {}
                        });
                    } catch (e) {}
                    return originalSend.apply(this, arguments);
                };
            } catch (e) {}

            try {
                var originalWindowOpen = window.open;
                window.open = function(url) {
                    report(url, "window.open");
                    return originalWindowOpen.apply(this, arguments);
                };
            } catch (e) {}

            try {
                var originalSetAttribute = Element.prototype.setAttribute;
                Element.prototype.setAttribute = function(name, value) {
                    report(value, "setAttribute:" + name);
                    return originalSetAttribute.apply(this, arguments);
                };
            } catch (e) {}

            try {
                var mediaDescriptor = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, "src");
                if (mediaDescriptor && mediaDescriptor.set) {
                    Object.defineProperty(HTMLMediaElement.prototype, "src", {
                        get: mediaDescriptor.get,
                        set: function(value) {
                            report(value, "media.src");
                            return mediaDescriptor.set.call(this, value);
                        }
                    });
                }
            } catch (e) {}

            function scanPlayers() {
                try {
                    if (window.dsplayer) {
                        try { reportSourceObject(window.dsplayer.src && window.dsplayer.src(), "dsplayer:src"); } catch (e) {}
                        try { reportSourceObject(window.dsplayer.currentSource && window.dsplayer.currentSource(), "dsplayer:currentSource"); } catch (e) {}
                        try { reportSourceObject(window.dsplayer.currentSources && window.dsplayer.currentSources(), "dsplayer:currentSources"); } catch (e) {}
                    }
                    var names = ["jwplayer", "player", "videojs", "flowplayer", "Plyr"];
                    for (var i = 0; i < names.length; i++) {
                        var value = window[names[i]];
                        scanText(JSON.stringify(value), "global:" + names[i]);
                    }
                } catch (e) {}
            }

            try {
                new MutationObserver(function(mutations) {
                    for (var i = 0; i < mutations.length; i++) {
                        for (var j = 0; j < mutations[i].addedNodes.length; j++) {
                            scanElement(mutations[i].addedNodes[j], "mutation");
                        }
                    }
                    scanPlayers();
                }).observe(document.documentElement || document, { childList: true, subtree: true, attributes: true });
            } catch (e) {}

            scanDocument("initial");
            setTimeout(function() { scanDocument("timeout:1"); scanPlayers(); }, 1000);
            setTimeout(function() { scanDocument("timeout:3"); scanPlayers(); }, 3000);
            document.addEventListener("DOMContentLoaded", function() { scanDocument("domcontentloaded"); scanPlayers(); });
            window.addEventListener("load", function() { scanDocument("load"); scanPlayers(); });
        })();
        """
    }
}

struct ExtractionVerificationPane: View {
    let request: ExtractionVerificationCoordinator.Request
    let onCompleted: () -> Void
    let onCancel: () -> Void
    @State private var reloadToken = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Verification required", systemImage: "checkmark.shield")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
            }

            Text("This provider may block embedded browsers. Complete verification below if it loads, or open the same page in your normal browser and then return here.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)

            ExtractionVerificationWebView(url: request.url)
                .id(reloadToken)
                .frame(minWidth: 620, minHeight: 460)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.borderSubtle, lineWidth: 1)
                )

            HStack {
                Text(request.url.host ?? request.url.absoluteString)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button("Reload") { reloadToken = UUID() }
                    .buttonStyle(.bordered)
                Button("Open in Browser") {
                    ExtractionVerificationPane.openInChromeForTesting(request.url)
                }
                .buttonStyle(.bordered)
                Button("Continue Extraction", action: onCompleted)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.skyBlue)
            }
        }
        .padding(22)
        .background(Theme.surfaceGlass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    static func openInChromeForTesting(_ url: URL) {
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/ms-playwright/chromium-1223/chrome-mac-x64/Google Chrome for Testing.app"),
            URL(fileURLWithPath: "/Applications/Google Chrome for Testing.app")
        ]
        if let appURL = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct ExtractionVerificationWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        var request = URLRequest(url: url)
        request.setValue("https://allpornstream.com/", forHTTPHeaderField: "Referer")
        webView.load(request)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Log.extractionWebView.error("Verification page failed: \(error.localizedDescription, privacy: .public)")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Log.extractionWebView.error("Verification page could not load: \(error.localizedDescription, privacy: .public)")
        }
    }
}

enum WebViewError: LocalizedError {
    case invalidURL
    case timeout
    case noVideoUrlFound
    case cloudflareChallenge
    case navigationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "This URL is not allowed for extraction."
        case .timeout: return "Timeout loading page"
        case .noVideoUrlFound: return "Could not find video URL in page"
        case .cloudflareChallenge: return "Cloudflare verification is required."
        case .navigationFailed(let msg): return msg
        }
    }
}
