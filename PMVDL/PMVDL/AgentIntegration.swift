import Combine
import Darwin
import Foundation
import Security

enum LustreAgentJobStatus: String, Codable {
    case queued, running, paused, completed, failed, cancelled, verificationRequired
}

enum LustreAgentAction: String, Codable {
    case pause, resume, cancel, retry, forceStart
}

enum LustreAgentMediaKind: String, Codable {
    case direct, hls
    case ytDlp = "yt-dlp"
}

struct LustreAgentQualitySelector: Codable {
    let provider: String
    let mediaKind: LustreAgentMediaKind
    let formatSelector: String?
}

struct LustreAgentAssistedResolution: Codable {
    let mediaURL: URL
    let headers: [String: String]
    let mediaKind: LustreAgentMediaKind
    let title: String?
    let resolutionMethod: String
}

extension LustreAgentAssistedResolution {
    /// Builds the loopback "assisted" resolution the Agent accepts instead of resolving the
    /// source page itself. We only hand one over when the Agent's own resolution is known to
    /// diverge from the app's:
    ///
    /// - Browser-verified (WebView) providers, which the Agent cannot resolve headlessly.
    /// - HQPorner, whose Agent resolution comes back from Lustre Cloud as a staging-only URL.
    ///   When cloud staging is unavailable the Agent falls back to downloading that URL
    ///   locally and gets a 404, even though the app's native parser already found a valid MP4.
    /// - LuluStream, whose rotating page hosts the Agent's resolver no longer knows (it pins the
    ///   dead `luluvid.com`/`luluvdo.com`), making it fall back to yt-dlp.
    ///
    /// Returns nil for deferred yt-dlp page URLs (the Agent must materialize those itself).
    static func loopback(
        mediaURLString: String,
        headers: [String: String]?,
        isHLS: Bool,
        title: String?,
        resolutionMethod: String?,
        provider: String
    ) -> LustreAgentAssistedResolution? {
        let browserAssisted = (resolutionMethod ?? "").localizedCaseInsensitiveContains("WebView")
        // PornHub HLS renditions are the one PornHub case the Agent cannot match: its own
        // PornHub resolver only exposes progressive MP4 labels ("1080p MP4"), so a portrait
        // HLS variant the app surfaced (e.g. "1920p HLS"/"1924p HLS") fails mediaKind + label
        // matching. Hand the exact stream over so the Agent skips its own resolution.
        let pornHubHLS = provider == "pornhub" && isHLS
        // LuluStream rotates its page hosts and the Agent's resolver still pins dead ones
        // (`luluvid.com`/`luluvdo.com`), so it can't resolve current hosts like `lplaygo.com` and
        // falls back to yt-dlp. The app has already resolved the exact HLS variant, so hand it over.
        let luluStreamHLS = provider.lowercased() == "lulustream" && isHLS
        // StreamCash's playlist is a single media playlist, so the Agent labels it "master" while
        // the app labels it "HLS"; handing the exact URL over avoids the label mismatch entirely.
        let streamCashHLS = provider.lowercased() == "streamcash" && isHLS
        guard browserAssisted || provider == "hqporner" || pornHubHLS || luluStreamHLS || streamCashHLS else { return nil }
        guard let mediaURL = URL(string: mediaURLString),
              mediaURL.scheme?.lowercased() == "https" else { return nil }
        return LustreAgentAssistedResolution(
            mediaURL: mediaURL,
            headers: headers ?? [:],
            mediaKind: isHLS ? .hls : .direct,
            title: title,
            resolutionMethod: resolutionMethod ?? "LustreStudio native resolution"
        )
    }

    /// DoodStream clones that are not in the Agent's resolver (currently `my3cloud.com`) still
    /// expose a signed `cloudatacdn.com` MP4. Hand that exact URL and its Referer to the Agent so
    /// it uses the parallel range scheduler instead of failing to resolve the unknown page host.
    static func cloudCdnMirrorResolved(
        mediaURLString: String,
        sourcePageURL: String,
        headers: [String: String]?,
        isHLS: Bool,
        title: String?,
        resolutionMethod: String?
    ) -> LustreAgentAssistedResolution? {
        guard !isHLS,
              let sourceURL = URL(string: sourcePageURL),
              let sourceHost = sourceURL.host?.lowercased(),
              DoodStreamExtractor.isCloudCdnMirrorHost(sourceHost),
              let mediaURL = URL(string: mediaURLString),
              mediaURL.scheme?.lowercased() == "https",
              mediaURL.host?.lowercased().contains("cloudatacdn.com") == true
        else { return nil }
        return LustreAgentAssistedResolution(
            mediaURL: mediaURL,
            headers: headers ?? [:],
            mediaKind: .direct,
            title: title,
            resolutionMethod: resolutionMethod ?? "LustreStudio native resolution"
        )
    }

    /// The app can resolve Eporner through yt-dlp before queueing, but the Agent has no
    /// Eporner resolver and would otherwise run a second yt-dlp metadata pass and then
    /// download through yt-dlp. Hand the selected media URL over so the Agent can use the
    /// direct range scheduler (or the URLSession HLS worker path) instead. The Agent drops
    /// this assisted URL and re-resolves once if it has expired.
    static func epornerResolved(
        mediaURLString: String,
        sourcePageURL: String,
        headers: [String: String]?,
        isHLS: Bool,
        title: String?,
        resolutionMethod: String?
    ) -> LustreAgentAssistedResolution? {
        guard let sourceURL = URL(string: sourcePageURL),
              let sourceHost = sourceURL.host?.lowercased(),
              sourceHost == "eporner.com" || sourceHost.hasSuffix(".eporner.com"),
              mediaURLString != sourcePageURL,
              let mediaURL = URL(string: mediaURLString),
              mediaURL.scheme?.lowercased() == "https" else { return nil }
        let lowercased = mediaURLString.lowercased()
        let extensionName = mediaURL.pathExtension.lowercased()
        let hasMediaShape = isHLS
            ? lowercased.contains(".m3u8")
            : ["mp4", "m4v", "mov", "webm", "mkv"].contains(extensionName) || lowercased.contains(".mp4")
        guard hasMediaShape else { return nil }
        return LustreAgentAssistedResolution(
            mediaURL: mediaURL,
            headers: headers ?? [:],
            mediaKind: isHLS ? .hls : .direct,
            title: title,
            resolutionMethod: resolutionMethod ?? "Eporner app resolution"
        )
    }

    /// A deferred yt-dlp quality can often be reduced to one progressive HTTPS media file at
    /// queue time. Handing that URL over lets the Agent use the parallel range scheduler instead
    /// of materializing the whole file through a single yt-dlp stream. Multi-stream selectors
    /// (`video+audio`) and manifests are rejected so yt-dlp remains the safe fallback.
    ///
    /// This is used for both the generic yt-dlp fallback and PornHub progressive formats. The
    /// Agent re-resolves once without the assisted URL if the signed media URL has expired.
    static func progressiveResolved(
        mediaURLString: String,
        sourcePageURL: String,
        headers: [String: String]?,
        title: String?,
        resolutionMethod: String?,
        provider: String,
        formatSelector: String?
    ) -> LustreAgentAssistedResolution? {
        let normalizedProvider = provider.lowercased()
        guard normalizedProvider == "yt-dlp" || normalizedProvider == "pornhub" else { return nil }
        guard let formatSelector,
              !formatSelector.contains("+"),
              let sourceURL = URL(string: sourcePageURL),
              sourceURL.scheme?.lowercased() == "https" else { return nil }
        if normalizedProvider == "pornhub" {
            guard let host = sourceURL.host?.lowercased(),
                  host == "pornhub.com" || host == "www.pornhub.com" else { return nil }
        }
        guard mediaURLString != sourcePageURL,
              let mediaURL = URL(string: mediaURLString),
              mediaURL.scheme?.lowercased() == "https" else { return nil }
        let extensionName = mediaURL.pathExtension.lowercased()
        let lowercased = mediaURLString.lowercased()
        guard ["mp4", "m4v", "mov", "webm", "mkv"].contains(extensionName),
              !lowercased.contains(".m3u8") else { return nil }
        return LustreAgentAssistedResolution(
            mediaURL: mediaURL,
            headers: headers ?? [:],
            mediaKind: .direct,
            title: title,
            resolutionMethod: resolutionMethod ?? "LustreStudio progressive resolution"
        )
    }

    /// A job created from a bare media link (see `DirectMediaExtractor`) has no page the Agent
    /// could resolve, so hand the file over verbatim. Returns nil for page-based jobs, which keep
    /// their normal provider resolution.
    static func directLink(
        mediaURLString: String,
        headers: [String: String]?,
        isHLS: Bool,
        title: String?,
        sourcePageURL: String
    ) -> LustreAgentAssistedResolution? {
        guard DirectMediaExtractor.mediaURL(sourcePageURL) != nil,
              let mediaURL = URL(string: mediaURLString),
              mediaURL.scheme?.lowercased() == "https" else { return nil }
        return LustreAgentAssistedResolution(
            mediaURL: mediaURL,
            headers: headers ?? [:],
            mediaKind: isHLS ? .hls : .direct,
            title: title,
            resolutionMethod: "LustreStudio direct link"
        )
    }

    /// Hand over a concrete media URL the app resolved for a `direct` provider (no native Agent
    /// resolver). Covers bare HLS playlists such as `*.97bf1.com/.../index.m3u8` and progressive
    /// MP4 URLs returned by generic yt-dlp extraction (for example PornOne). Without this the
    /// Agent re-resolves the source page and can fail on its own classification or yt-dlp codec
    /// metadata (PornOne's html5 formats omit `vcodec`/`acodec`).
    static func directProviderResolved(
        mediaURLString: String,
        sourcePageURL: String,
        headers: [String: String]?,
        isHLS: Bool,
        title: String?,
        resolutionMethod: String?,
        provider: String
    ) -> LustreAgentAssistedResolution? {
        guard provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "direct",
              let mediaURL = URL(string: mediaURLString),
              mediaURL.scheme?.lowercased() == "https",
              let sourceURL = URL(string: sourcePageURL),
              sourceURL.scheme?.lowercased() == "https" else { return nil }
        let path = mediaURL.pathExtension.lowercased()
        let hasMediaShape = isHLS
            ? path == "m3u8" || mediaURLString.lowercased().contains(".m3u8")
            : DirectMediaExtractor.mediaExtensions.contains(path)
        guard hasMediaShape else { return nil }
        return LustreAgentAssistedResolution(
            mediaURL: mediaURL,
            headers: headers ?? [:],
            mediaKind: isHLS ? .hls : .direct,
            title: title,
            resolutionMethod: resolutionMethod ?? "LustreStudio native resolution"
        )
    }
}

/// Maps a source page (or site identity) to the provider name the Agent expects in a
/// `LustreAgentQualitySelector`. Shared so the Home and Feed download paths stay in sync.
enum LustreAgentProvider {
    static func identifier(for rawURL: String) -> String {
        let identity = rawURL.lowercased()
        if identity.contains("pmvhaven") { return "pmvhaven" }
        if identity.contains("allpornstream") { return "allPornStream" }
        if identity.contains("hqporner") { return "hqporner" }
        if identity.contains("dood") || identity.contains("playmogo") || identity.contains("vide0") { return "doodStream" }
        if identity.contains("mydaddy") { return "myDaddy" }
        if identity.contains("mixdrop") || identity.contains("m1xdrop") { return "mixDrop" }
        if identity.contains("streamtape") { return "streamTape" }
        if identity.contains("lulustream") || identity.contains("luluvid") || identity.contains("luluvdo")
            || identity.contains("luluvido") || identity.contains("lplaygo") || identity.contains("luplaylu") { return "luluStream" }
        if identity.contains("streamcash") { return "streamCash" }
        if identity.contains("vidara") { return "vidara" }
        if identity.contains("eporner") { return "eporner" }
        if identity.contains("pornhub") { return "pornhub" }
        return "direct"
    }
}

struct LustreAgentCompletionArtifact: Codable {
    let kind: String
    let path: String?
    let destination: String
    let filename: String
}

struct LustreAgentJob: Codable, Identifiable {
    let id: UUID
    let sourcePageURL: URL
    var title: String?
    var preferredQualityLabel: String?
    var destination: String
    var status: LustreAgentJobStatus
    var message: String
    var progress: Double?
    var downloadedBytes: Int64?
    var totalBytes: Int64?
    var transferPhase: String?
    var phaseProgress: Double?
    var phaseBytes: Int64?
    var phaseTotalBytes: Int64?
    var phaseBytesPerSecond: Double?
    var completionArtifact: LustreAgentCompletionArtifact?
    var queuePriority: Int?
    let createdAt: Date
    var updatedAt: Date
}

struct LustreAgentHealth: Codable, Equatable {
    let status: String
    let runtimeVersion: String
    let databaseReady: Bool
    let activeJobs: Int

    private enum CodingKeys: String, CodingKey {
        case status, runtimeVersion, databaseReady, activeJobs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(String.self, forKey: .status)
        runtimeVersion = try container.decodeIfPresent(String.self, forKey: .runtimeVersion) ?? "legacy"
        databaseReady = try container.decodeIfPresent(Bool.self, forKey: .databaseReady) ?? (status == "ok")
        activeJobs = try container.decodeIfPresent(Int.self, forKey: .activeJobs) ?? 0
    }
}

struct LustreAgentJobHistoryPage: Codable {
    let jobs: [LustreAgentJob]
    let nextCursor: Int?
}

struct LustreAgentCreateJobRequest: Codable {
    let id: UUID
    let sourcePageURL: URL
    let title: String?
    let preferredQualityLabel: String?
    let qualitySelector: LustreAgentQualitySelector?
    let assistedResolution: LustreAgentAssistedResolution?
    let destination: String
}

enum LustreAgentClientError: LocalizedError {
    case unavailable
    case invalidResponse
    case server(String)
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .unavailable: "The background Agent is not available."
        case .invalidResponse: "The background Agent returned an invalid response."
        case .server(let message): message
        case .http(let status, let message): "Agent request failed with HTTP \(status): \(message)"
        }
    }
}

struct LustreAgentClient {
    private let port: UInt16
    private let token: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() throws {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LustreStudioAgent", isDirectory: true)
        let endpointURL = support.appendingPathComponent("endpoint.json")
        guard let data = try? Data(contentsOf: endpointURL),
              let endpoint = try? decoder.decode(Endpoint.self, from: data),
              let token = Self.keychainToken() else {
            throw LustreAgentClientError.unavailable
        }
        port = endpoint.port
        self.token = token
    }

    func health() async throws -> LustreAgentHealth {
        try await request(path: "/health", method: "GET", body: nil, authenticated: false)
    }

    func operationalSnapshot() async throws -> LustreAgentPollSnapshot {
        do {
            return try await request(path: "/v1/snapshot?terminalLimit=25", method: "GET", body: nil)
        } catch LustreAgentClientError.http(404, _) {
            async let health = health()
            async let jobs = jobs(scope: "active")
            return try await LustreAgentPollSnapshot(health: health, jobs: jobs)
        }
    }

    func jobs(scope: String? = nil) async throws -> [LustreAgentJob] {
        let path = scope.map { "/v1/jobs?scope=\($0)&terminalLimit=25" } ?? "/v1/jobs"
        do {
            return try await request(path: path, method: "GET", body: nil)
        } catch LustreAgentClientError.http(404, _) where scope != nil {
            return try await request(path: "/v1/jobs", method: "GET", body: nil)
        }
    }

    func completedJobHistory(cursor: Int = 0, limit: Int = 50) async throws -> LustreAgentJobHistoryPage {
        try await request(path: "/v1/job-history?cursor=\(cursor)&limit=\(limit)", method: "GET", body: nil)
    }

    func collections() async throws -> AgentCollectionSnapshot {
        try await request(path: "/v1/collections", method: "GET", body: nil)
    }

    func saveWatchlist(_ item: WatchlistItem) async throws -> AgentCollectionSnapshot {
        try await request(path: "/v1/collections/watchlist", method: "POST", body: try encoder.encode(item))
    }

    func removeWatchlist(sourcePageURL: String) async throws -> AgentCollectionSnapshot {
        try await request(path: "/v1/collections/watchlist", method: "DELETE", body: try encoder.encode(["sourcePageURL": sourcePageURL]))
    }

    func organizeLibrary(sourcePageURL: String, tags: [String], collection: String?, favorite: Bool) async throws -> AgentCollectionSnapshot {
        try await request(path: "/v1/collections/library", method: "PATCH", body: try encoder.encode(AgentLibraryOrganization(sourcePageURL: sourcePageURL, tags: tags, collection: collection, favorite: favorite)))
    }

    func removeLibrary(sourcePageURL: String) async throws -> AgentCollectionSnapshot {
        try await request(path: "/v1/collections/library", method: "DELETE", body: try encoder.encode(["sourcePageURL": sourcePageURL]))
    }

    func setMaximumConcurrentDownloads(_ limit: Int) async throws {
        let _: StatusEnvelope = try await request(
            path: "/v1/entitlement",
            method: "POST",
            body: try encoder.encode(["maximumConcurrentDownloads": max(limit, 1)])
        )
    }

    func queue(_ input: LustreAgentCreateJobRequest) async throws -> LustreAgentJob {
        try await request(path: "/v1/jobs", method: "POST", body: try encoder.encode(input))
    }

    func apply(_ action: LustreAgentAction, id: UUID) async throws -> LustreAgentJob {
        try await request(path: "/v1/jobs/\(id.uuidString)/action", method: "POST", body: try encoder.encode(["action": action.rawValue]))
    }

    func reorderJobs(_ ids: [UUID]) async throws -> [LustreAgentJob] {
        try await request(path: "/v1/jobs/order", method: "POST", body: try encoder.encode(["ids": ids.map(\.uuidString)]))
    }

    func removeJob(id: UUID) async throws {
        let _: EmptyEnvelope = try await request(path: "/v1/jobs/\(id.uuidString)", method: "DELETE", body: nil)
    }

    private func request<T: Decodable>(path: String, method: String, body: Data?, authenticated: Bool = true) async throws -> T {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if authenticated {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LustreAgentClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? decoder.decode(ErrorEnvelope.self, from: data).error) ?? "Agent request failed with HTTP \(http.statusCode)."
            throw LustreAgentClientError.http(http.statusCode, message)
        }
        guard let value = try? decoder.decode(T.self, from: data) else {
            throw LustreAgentClientError.invalidResponse
        }
        return value
    }

    private static func keychainToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.pmvdl.lustre-agent",
            kSecAttrAccount as String: "local-api-token",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private struct Endpoint: Codable { let port: UInt16 }
    private struct ErrorEnvelope: Codable { let error: String }
    private struct StatusEnvelope: Codable { let status: String }
    private struct EmptyEnvelope: Codable {}
}

struct AgentCollectionSnapshot: Decodable {
    let watchlist: [WatchlistItem]
    let library: [AgentLibraryItem]
    let cursor: Int64
    let pendingChanges: Int
}

struct AgentLibraryItem: Decodable {
    let id: UUID
    let sourcePageURL: URL
    let title: String
    let provider: String
    let thumbnailURL: URL?
    let mediaKind: String
    let completedAt: Date
    let tags: [String]
    let collection: String?
    let favorite: Bool

    var libraryItem: LibraryItem {
        LibraryItem(
            id: id, url: sourcePageURL.absoluteString, title: title,
            mp4Url: nil, hlsUrls: [], extractedAt: completedAt,
            thumbnailURL: thumbnailURL?.absoluteString, sourceSiteName: provider,
            remotePaths: [:], tags: tags.isEmpty ? nil : tags, collectionName: collection
        )
    }
}

private struct AgentLibraryOrganization: Encodable {
    let sourcePageURL: String
    let tags: [String]
    let collection: String?
    let favorite: Bool
}

struct LustreAgentPollSnapshot: Codable {
    let health: LustreAgentHealth
    let jobs: [LustreAgentJob]
}

@MainActor
final class LustreAgentController: ObservableObject {
    static let shared = LustreAgentController()

    @Published private(set) var health: LustreAgentHealth?
    @Published private(set) var lastError: String?
    @Published private(set) var isUpdatePending = false

    private var pollingTask: Task<Void, Never>?
    private var importedCompletions = Set<UUID>()
    private var projectedJobUpdates: [UUID: Date] = [:]
    private var activeJobCount = 0
    private var refreshInFlight = false
    private var lastEntitlementLimit: Int?
    private var lastEntitlementSyncAttempt: Date?
    private var activeRemovalIDs = Set<UUID>()
    private var completedHistoryCursor: Int? = 0
    private var completedHistoryLoaded = false
    private var completedHistoryLoading = false
    private var pendingRemovalIDs: Set<UUID> = Set(
        UserDefaults.standard.stringArray(forKey: "lustreAgentPendingRemovalIDs")?
            .compactMap(UUID.init(uuidString:)) ?? []
    )

    private init() {}

    func start() {
        guard pollingTask == nil else { return }
        Task { await installOrRepairIfNeeded() }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let active = self?.activeJobCount ?? 0
                try? await Task.sleep(nanoseconds: active > 0 ? 1_000_000_000 : 5_000_000_000)
            }
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refresh() async {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        defer { refreshInFlight = false }

        do {
            let entitlementLimit = ProFeatureGate.concurrentDownloadLimit
            let now = Date()
            let shouldSyncEntitlement = lastEntitlementLimit != entitlementLimit ||
                lastEntitlementSyncAttempt.map { now.timeIntervalSince($0) >= 60 } != false
            let snapshot = try await Task.detached(priority: .utility) {
                let client = try LustreAgentClient()
                if shouldSyncEntitlement {
                    try? await client.setMaximumConcurrentDownloads(entitlementLimit)
                }
                return try await client.operationalSnapshot()
            }.value
            if shouldSyncEntitlement {
                lastEntitlementLimit = entitlementLimit
                lastEntitlementSyncAttempt = now
            }
            if health != snapshot.health {
                health = snapshot.health
            }
            activeJobCount = snapshot.jobs.filter { $0.status == .running }.count
            if lastError != nil {
                lastError = nil
            }
            if Int(snapshot.health.runtimeVersion) ?? 0 >= 6 {
                await reconcilePendingRemovals()
            }
            project(snapshot.jobs)
            if isUpdatePending, activeJobCount == 0 {
                await installOrRepairIfNeeded()
            }
        } catch {
            if health != nil {
                health = nil
            }
            let message = error.localizedDescription
            if lastError != message {
                lastError = message
            }
        }
    }

    func loadCompletedHistoryIfNeeded() async {
        guard !completedHistoryLoaded else { return }
        await loadMoreCompletedHistory()
    }

    func loadMoreCompletedHistory() async {
        guard !completedHistoryLoading, let cursor = completedHistoryCursor else { return }
        completedHistoryLoading = true
        defer { completedHistoryLoading = false }
        do {
            let page = try await Task.detached(priority: .utility) {
                try await LustreAgentClient().completedJobHistory(cursor: cursor)
            }.value
            project(page.jobs)
            completedHistoryCursor = page.nextCursor
            completedHistoryLoaded = true
        } catch LustreAgentClientError.http(404, _) {
            do {
                let completed = try await Task.detached(priority: .utility) {
                    try await LustreAgentClient().jobs().filter { $0.status == .completed }
                }.value
                project(Array(completed.prefix(50)))
                completedHistoryCursor = completed.count > 50 ? 50 : nil
                completedHistoryLoaded = true
            } catch {
                lastError = error.localizedDescription
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func enqueue(
        id: UUID,
        sourcePageURL: String,
        title: String,
        preferredQualityLabel: String?,
        target: CloudTarget,
        assistedResolution: LustreAgentAssistedResolution? = nil,
        selector: LustreAgentQualitySelector? = nil
    ) async {
        do {
            guard let sourceURL = URL(string: sourcePageURL) else { throw VideoExtractorError.invalidURL }
            let client = try LustreAgentClient()
            guard target == .local else { throw RemovedDestinationError.unsupported(target) }
            let request = LustreAgentCreateJobRequest(
                id: id,
                sourcePageURL: sourceURL,
                title: title,
                preferredQualityLabel: preferredQualityLabel,
                qualitySelector: selector,
                assistedResolution: assistedResolution,
                // New downloads are Agent-owned, so pass the currently selected local
                // folder explicitly instead of letting the Agent fall back to its own
                // (potentially stale) default directory preference.
                destination: DownloadPaths.downloadDir.standardizedFileURL.path
            )
            _ = try await client.queue(request)
            await refresh()
        } catch {
            DownloadQueue.shared.fail(id: id, message: error.localizedDescription)
        }
    }

    func apply(_ action: LustreAgentAction, id: UUID) {
        Task {
            do {
                _ = try await LustreAgentClient().apply(action, id: id)
                await refresh()
            } catch {
                DownloadQueue.shared.fail(id: id, message: error.localizedDescription)
            }
        }
    }

    /// Starts a queued Agent job immediately, bypassing the Agent's normal
    /// concurrency limit. Falls back to re-creating the job when the Agent has
    /// not received it yet (for example during app launch).
    func forceStart(id: UUID, payload: DownloadRetryPayload, title: String) {
        DownloadQueue.shared.update(id: id, status: .waiting, progress: 0, message: "Force starting…")
        Task {
            do {
                _ = try await LustreAgentClient().apply(.forceStart, id: id)
                await refresh()
            } catch LustreAgentClientError.http(404, _) {
                DownloadQueue.shared.update(
                    id: id,
                    status: .waiting,
                    progress: 0,
                    message: "Restoring job in background Agent…"
                )
                await enqueue(
                    id: id,
                    sourcePageURL: payload.sourcePageURL,
                    title: title,
                    preferredQualityLabel: payload.preferredQualityLabel,
                    target: payload.target
                )
                do {
                    _ = try await LustreAgentClient().apply(.forceStart, id: id)
                    await refresh()
                } catch {
                    DownloadQueue.shared.fail(id: id, message: error.localizedDescription)
                }
            } catch {
                DownloadQueue.shared.fail(id: id, message: error.localizedDescription)
            }
        }
    }

    func reorderQueuedJobs(_ ids: [UUID]) {
        Task {
            do {
                let jobs = try await LustreAgentClient().reorderJobs(ids)
                project(jobs)
            } catch {
                lastError = error.localizedDescription
                await refresh()
            }
        }
    }

    func retry(id: UUID, payload: DownloadRetryPayload, title: String) {
        Task {
            do {
                _ = try await LustreAgentClient().apply(.retry, id: id)
                await refresh()
            } catch LustreAgentClientError.http(404, _) {
                DownloadQueue.shared.update(
                    id: id,
                    status: .waiting,
                    progress: 0,
                    message: "Restoring job in background Agent…"
                )
                await enqueue(
                    id: id,
                    sourcePageURL: payload.sourcePageURL,
                    title: title,
                    preferredQualityLabel: payload.preferredQualityLabel,
                    target: payload.target
                )
            } catch {
                DownloadQueue.shared.fail(id: id, message: error.localizedDescription)
            }
        }
    }

    func remove(id: UUID) {
        guard activeRemovalIDs.insert(id).inserted else { return }
        pendingRemovalIDs.insert(id)
        persistPendingRemovals()
        Task {
            defer { activeRemovalIDs.remove(id) }
            do {
                try await Task.detached(priority: .userInitiated) {
                    let client = try LustreAgentClient()
                    do {
                        try await client.removeJob(id: id)
                    } catch let LustreAgentClientError.http(status, message)
                        where status == 404 || (status == 400 && message.hasPrefix("No job exists with id ")) {
                        return
                    }
                }.value
                pendingRemovalIDs.remove(id)
                persistPendingRemovals()
                projectedJobUpdates[id] = nil
                importedCompletions.remove(id)
                DownloadQueue.shared.removeAgentProjection(id: id)
                await refresh()
            } catch {
                let message = error.localizedDescription
                if lastError != message {
                    lastError = message
                }
                ToastQueue.shared.error("Unable to remove Agent download: \(message)")
            }
        }
    }

    private func project(_ jobs: [LustreAgentJob]) {
        var changed: [LustreAgentJob] = []
        for job in jobs {
            guard !pendingRemovalIDs.contains(job.id) else { continue }
            guard projectedJobUpdates[job.id] != job.updatedAt else { continue }
            projectedJobUpdates[job.id] = job.updatedAt
            changed.append(job)
            if job.status == .completed {
                importedCompletions.insert(job.id)
            }
        }
        DownloadQueue.shared.projectAgentJobs(changed)
    }

    private func reconcilePendingRemovals() async {
        let ids = pendingRemovalIDs.subtracting(activeRemovalIDs)
        guard !ids.isEmpty else { return }
        let removed = await Task.detached(priority: .utility) {
            guard let client = try? LustreAgentClient() else { return Set<UUID>() }
            var removed = Set<UUID>()
            for id in ids {
                do {
                    try await client.removeJob(id: id)
                    removed.insert(id)
                } catch let LustreAgentClientError.http(status, message)
                    where status == 404 || (status == 400 && message.hasPrefix("No job exists with id ")) {
                    removed.insert(id)
                } catch {
                }
            }
            return removed
        }.value
        guard !removed.isEmpty else { return }
        pendingRemovalIDs.subtract(removed)
        for id in removed {
            projectedJobUpdates[id] = nil
            importedCompletions.remove(id)
            DownloadQueue.shared.removeAgentProjection(id: id)
        }
        persistPendingRemovals()
    }

    private func persistPendingRemovals() {
        UserDefaults.standard.set(
            pendingRemovalIDs.map(\.uuidString).sorted(),
            forKey: "lustreAgentPendingRemovalIDs"
        )
    }

    private func importCompletion(_ job: LustreAgentJob) {
        guard let artifact = job.completionArtifact else { return }
        if artifact.kind == "local", let path = artifact.path {
            DownloadQueue.shared.complete(id: job.id, finalPath: path, message: job.message)
        } else {
            DownloadQueue.shared.complete(id: job.id, finalPath: artifact.path, message: job.message)
        }
    }

    private func installOrRepairIfNeeded() async {
        guard let bundled = Bundle.main.resourceURL?.appendingPathComponent("LustreAgentRuntime", isDirectory: true),
              FileManager.default.fileExists(atPath: bundled.path) else {
            lastError = "The bundled background Agent runtime is missing."
            return
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development"
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LustreStudioAgent/Runtime/\(version)", isDirectory: true)
        let executable = support.appendingPathComponent("lustre-agent")
        let runningClient = try? LustreAgentClient()
        let runningHealth = try? await runningClient?.health()
        let activeJobCount = runningHealth?.activeJobs ?? 0
        if let runningHealth, runningHealth.runtimeVersion != version, activeJobCount > 0 {
            isUpdatePending = true
            return
        }
        if !FileManager.default.isExecutableFile(atPath: executable.path) {
            do {
                try FileManager.default.createDirectory(at: support.deletingLastPathComponent(), withIntermediateDirectories: true)
                let staging = support.deletingLastPathComponent().appendingPathComponent(".\(version)-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.copyItem(at: bundled, to: staging)
                try FileManager.default.moveItem(at: staging, to: support)
            } catch {
                lastError = "Unable to install the background Agent: \(error.localizedDescription)"
                return
            }
        }
        guard runningHealth?.runtimeVersion != version || runningHealth?.status != "ok" else {
            isUpdatePending = false
            return
        }
        do {
            try installLaunchAgent(executable: executable, runtimeVersion: version, replacingExisting: runningHealth != nil)
            isUpdatePending = false
        } catch {
            lastError = "Unable to install the background Agent: \(error.localizedDescription)"
        }
    }

    private func installLaunchAgent(executable: URL, runtimeVersion: String, replacingExisting: Bool) throws {
        let launchAgents = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)
        let plist = launchAgents.appendingPathComponent("com.pmvdl.lustre-agent.plist")
        let logs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LustreStudioAgent/Logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let configuration: [String: Any] = [
            "Label": "com.pmvdl.lustre-agent",
            "ProgramArguments": [executable.path],
            "EnvironmentVariables": ["LUSTRE_RUNTIME_VERSION": runtimeVersion],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Interactive",
            "StandardOutPath": logs.appendingPathComponent("agent.log").path,
            "StandardErrorPath": logs.appendingPathComponent("agent-error.log").path
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: configuration, format: .xml, options: 0)
        try data.write(to: plist, options: .atomic)
        let domain = "gui/\(getuid())"
        if replacingExisting {
            let bootout = Process()
            bootout.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            bootout.arguments = ["bootout", domain, plist.path]
            try bootout.run()
            bootout.waitUntilExit()
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootstrap", domain, plist.path]
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw LustreAgentClientError.server("launchctl could not start the background Agent.")
        }
    }
}
