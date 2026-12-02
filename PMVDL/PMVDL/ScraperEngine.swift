import Foundation

struct ToolLocator {
 static func find(_ executable: String, extraPaths: [String] = []) -> URL? {
  for path in extraPaths {
   if let trusted = trustedExecutable(atPath: path) {
    return trusted
   }
  }
  for directory in searchDirectories() {
   let path = (directory as NSString).appendingPathComponent(executable)
   if let trusted = trustedExecutable(atPath: path) {
    return trusted
   }
  }
  return nil
 }

 private static func trustedExecutable(atPath path: String) -> URL? {
  let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
  return FileManager.default.isExecutableFile(atPath: resolved.path) ? resolved : nil
 }

 private static func searchDirectories() -> [String] {
  let defaults = [
   "/opt/homebrew/bin",
   "/opt/homebrew/sbin",
   "/usr/local/bin",
   "/usr/local/sbin",
   "/opt/local/bin",
   "/usr/bin",
   "/bin",
   "/usr/sbin",
   "/sbin"
  ]

  var seen = Set<String>()
  return defaults.filter { path in
   guard !path.isEmpty, !seen.contains(path) else { return false }
   seen.insert(path)
   return true
  }
 }
}

/// Protocol all site extractors must implement.
protocol VideoSiteExtractor {
 static func supports(_ url: URL) -> Bool
 static func extract(fromHTML html: String, url: URL) async throws -> VideoSource
}

/// Central router that dispatches URLs to the correct extractor.
struct ScraperEngine {
 static let extractors: [any VideoSiteExtractor.Type] = [
  NativeVideoPageExtractor.self,
  VidaraExtractor.self, // Native extractor for vidara.so
  LuluStreamExtractor.self, // Native extractor for luluvid/luluvdo/lulustream
  ProviderLinkExtractor.self,
  StreamTapeExtractor.self, // Native extractor for streamtape.com / streamtape.net
  MixDropExtractor.self, // Native extractor for mixdrop.co / mixdrop.sx / mixdrop.pw
  DoodStreamExtractor.self, // Native extractor for doodstream.com / dood.wf
  StreamCashExtractor.self, // Native extractor for streamcash.to
  HQPornerExtractor.self, // Native extractor for hqporner.com
  M3U8Extractor.self, // Raw HLS stream handler
  DirectMediaExtractor.self, // Bare media file links (signed CDN URLs) — must not reach yt-dlp
  YtDlpExtractor.self, // General: covers 1700+ sites (fallback — broad URL match)
 ]

 static func findExtractor(for url: URL) -> (any VideoSiteExtractor.Type)? {
  for extractor in extractors {
   if extractor.supports(url) { return extractor }
  }
  return nil
 }

 static func extract(from urlString: String) async throws -> VideoSource {
  try await extractWithProgress(from: urlString, onProgress: nil)
 }

 static func extractWithProgress(from urlString: String, onProgress: (@Sendable (String) -> Void)?) async throws -> VideoSource {
  guard let url = URLTrustPolicy.validated(urlString) else { throw VideoExtractorError.invalidURL }
  onProgress?("Validating page URL…")
  if let extractor = findExtractor(for: url) {
   var source: VideoSource
   do {
    if extractor == ProviderLinkExtractor.self {
     onProgress?("Reading provider sources from the page…")
     source = try await ProviderLinkExtractor.extract(fromHTML: "", url: url, onProgress: onProgress)
    } else {
     onProgress?("Extracting with \(String(describing: extractor))…")
     source = try await extractor.extract(fromHTML: "", url: url)
    }
   } catch {
    onProgress?("Source failed • stage: page extraction • source: \(String(describing: extractor)) • reason: \(error.localizedDescription)")
    throw error
   }
   if source.duration == nil,
      source.hls.contains(where: { $0.kind == .hlsManifest || $0.url.lowercased().contains(".m3u8") }) {
    onProgress?("Reading stream duration…")
    if let duration = await HLSDurationProbe.duration(for: source) {
     source = source.withDuration(duration)
    }
   }
   let count = source.downloadableSourceCount
   onProgress?("Found \(count) downloadable source\(count == 1 ? "" : "s")")
   return source.withResolutionMethod(resolutionMethod(for: extractor))
  }
  throw VideoExtractorError.noVideoSources
 }

 /// Best-effort total runtime for HLS sources, read from the media playlist's `#EXTINF` entries.
 enum HLSDurationProbe {
  static func duration(for source: VideoSource) async -> TimeInterval? {
   if let duration = source.duration, duration > 0 { return duration }
   guard let quality = source.hls.first(where: { $0.kind == .hlsManifest }) ?? source.hls.first else { return nil }
   let headers = quality.headers ?? source.headers
   guard let text = await fetch(quality.url, headers: headers) else { return nil }
   if text.contains("#EXT-X-STREAM-INF") {
    guard let variant = firstVariantURL(in: text, base: quality.url),
          let variantText = await fetch(variant, headers: headers) else { return nil }
    return totalSeconds(in: variantText)
   }
   return totalSeconds(in: text)
  }

  private static func fetch(_ urlString: String, headers: [String: String]?) async -> String? {
   guard let url = URLTrustPolicy.validated(urlString) else { return nil }
   var request = URLRequest(url: url)
   request.timeoutInterval = 12
   request.setValue(NetworkConstants.chromeUserAgent, forHTTPHeaderField: "User-Agent")
   for (key, value) in MediaRequestHeaders.sanitized(headers) {
    request.setValue(value, forHTTPHeaderField: key)
   }
   guard let (data, response) = try? await URLSession.shared.data(for: request),
         let http = response as? HTTPURLResponse,
         (200...299).contains(http.statusCode),
         data.count <= 4_000_000,
         let text = String(data: data, encoding: .utf8) else { return nil }
   return text
  }

  private static func firstVariantURL(in text: String, base: String) -> String? {
   let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
   for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF") {
    guard index + 1 < lines.count, !lines[index + 1].hasPrefix("#") else { continue }
    if let url = URL(string: lines[index + 1], relativeTo: URL(string: base)) { return url.absoluteString }
   }
   return nil
  }

  private static func totalSeconds(in playlist: String) -> TimeInterval? {
   var total: TimeInterval = 0
   for line in playlist.split(whereSeparator: \.isNewline) {
    guard line.hasPrefix("#EXTINF:") else { continue }
    let value = line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
    if let seconds = Double(value.trimmingCharacters(in: .whitespaces)) { total += seconds }
   }
   return total > 0 ? total : nil
  }
 }

 private static func resolutionMethod(for extractor: any VideoSiteExtractor.Type) -> String {
  if extractor == YtDlpExtractor.self { return "yt-dlp" }
  if extractor == M3U8Extractor.self { return "Direct stream" }
  return "Static page parser"
 }

 static var isYTDLPAvailable: Bool { ToolLocator.find("yt-dlp") != nil }

 static var isFFmpegAvailable: Bool { VideoProcessor.findFFmpeg() != nil }
}

struct ExtractionCoordinator {
 static func extract(from urlString: String) async throws -> VideoSource {
  try await extractWithProgress(from: urlString, onProgress: nil)
 }

 static func extractWithProgress(from urlString: String, onProgress: (@Sendable (String) -> Void)?) async throws -> VideoSource {
  try await ScraperEngine.extractWithProgress(from: urlString, onProgress: onProgress)
 }
}
