# Backlog

Deferred, well-scoped work items. Each item should have enough context to pick up cold.

---

## Agent: ffmpeg HLS stderr diagnostics and fast failure

**Status:** Deferred (queued 2026-12-13)
**Area:** Agent (`pmvhavencli`, `FFmpegHLSMaterializer` / `AgentService`)
**Effort:** ~1–2 h | **Risk:** Low

The Agent captures up to 16 KB of ffmpeg stderr in `BoundedProcessOutput` but
discards it. The Vidara failure therefore surfaced only as a generic 90-second
stall, even though ffmpeg had printed `Will reconnect at 211054 ... error=End of
file` and, with default extensions, `... is not in allowed_segment_extensions`.

Add:

1. A redacted stderr tail to the failed job/Agent log (strip `token=…` and other
   signed query components).
2. Fast-failure classification for known non-retryable patterns:
   manifest-reconnect loops (`Will reconnect at ... End of file`), extension
   allow-list rejection, and format/extension mismatch.
3. An initial progress grace period separate from the 90-second segment stall
   timer, so slow playlist probes are not misclassified as stalled transfers.

Reference: `docs/SESSION_2026_12_13_VIDARA_FFMPEG_HLS_RECONNECT_FIX.md`.

---

## Feed browser multi-tab support

**Status:** Proposed (design recorded 2026-12-09)
**Area:** App Feed browser (`PornHubBrowserView.swift`, `FeedView.swift`)
**Effort:** Medium | **Risk:** Medium

Add browser-style tabs for same-site links: Cmd-click opens a background tab,
Cmd+Shift-click opens a foreground tab, middle-click opens a background tab,
`target="_blank"` opens a foreground tab, and the custom Control-click menu gets
an **Open in New Tab** action. Cross-site links remain blocked by
`URLTrustPolicy` + `FeedBrowserSite.allows`.

Design details are recorded in
[`plans/2026-12-09-feed-browser-multi-tab.md`](plans/2026-12-09-feed-browser-multi-tab.md).

Reference: Feed browser investigation, 2026-12-09.

---

## Playmate native extractor (`playmate.to`)

**Status:** Deferred (queued 2026-12-06)
**Area:** App extractors (`playmate.to`) and possibly the Agent
**Effort:** Unknown until the host responds | **Risk:** Medium

`playmate.to/watch/<id>` is present on the Allsex24 Rentry page and is now recognized by the
browser feed, so the custom menu and feed-item mapping work. There is no native extractor yet: the
host currently returns Cloudflare `525`, and the site is a SPA that loads its player from an API.
For now extraction falls through to `YtDlpExtractor`.

When the host is reachable:
1. Capture a `/watch/<id>` page and its XHR/network traffic.
2. Determine whether the player exposes a direct MP4, an HLS manifest, or a signed API endpoint.
3. Add a `PlaymateExtractor` before the yt-dlp fallback, returning a `.direct` or `.hls` quality
   with the required `Referer`/`User-Agent` headers.
4. If extraction succeeds on the app side but the Agent has no native resolver, add an assisted
   handoff similar to `cloudCdnMirrorResolved`.
5. Add extractor supports/parse tests and a live extract + download check.

Reference: `docs/SESSION_2026_12_06_RENTRY_HOST_FALLBACK_MY3CLOUD.md`.

---

## Rentry provider-host drift audit

**Status:** Partially mitigated (2026-12-06)
**Area:** App feed browser / extractors
**Effort:** ~1 h per audit | **Risk:** Low

The custom context menu now has a structural `<img>` fallback for Rentry, so an unseen video host
still gets the LustreStudio menu. Extraction, `RentryFeedScraper`, and navigation still depend on
the explicit `FeedProviderHosts` list, and this is the second documented drift incident
(`2026-11-20`, then `2026-12-06`).

A periodic audit could:
1. Fetch `https://rentry.co/OnlyFan420` and `https://rentry.co/Allsex24`.
2. Group `<a class="external">` anchors by host and by whether they contain an `<img>`.
3. Report image-bearing hosts missing from `FeedProviderHosts`, and text-only hosts that are not
   ads.
4. Flag hosts missing from a native extractor family.

Keep it as a developer script rather than runtime behavior; do not auto-fetch during app launch.

Reference: `docs/SESSION_2026_12_06_RENTRY_HOST_FALLBACK_MY3CLOUD.md`.

---

## Agent: `selectedQuality` label-mismatch fallback

**Status:** Deferred (queued 2026-12-02)
**Area:** Agent (`pmvhavencli`)
**Effort:** ~1–2 h | **Risk:** Low–Medium (quality selection is central, so add tests)
**Depends on:** Agent rebuild + reinstall + restart (interrupts active downloads), plus a
`LUSTRECLI_REVISION` bump and app re-embed/DMG. **Deferred because downloads were running.**

### Context / problem

Downloads are Agent-owned. The app sends a `qualitySelector` (`provider` + `mediaKind`) and a
`preferredQualityLabel` (the label the user saw in the app's extraction pane). The Agent resolves the
source page itself and then matches the app's request against its own resolution in:

- `pmvhavencli/Sources/LustreAgent/AgentService.swift` → `selectedQuality(in:selector:preferredLabel:)`
  (~line 963), called from ~line 588:

```swift
guard var quality = selectedQuality(in: resolution, selector: active.qualitySelector, preferredLabel: active.preferredQualityLabel) else {
    throw AgentServiceError.noSelectedQuality   // "The requested quality was not available after resolving the source page."
}
```

```swift
private func selectedQuality(in resolution: ProviderResolution, selector: StableQualitySelector?, preferredLabel: String?) -> ResolvedQuality? {
    if let selector, selector.provider == resolution.provider {
        let candidates = resolution.qualities.filter { quality in
            quality.mediaKind == selector.mediaKind &&
            (selector.formatSelector == nil || quality.formatSelector == selector.formatSelector)
        }
        if let exact = candidates.first(where: { $0.label == preferredLabel }) { return exact }
        if let first = candidates.first { return first }
    }
    guard let preferredLabel = preferredLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !preferredLabel.isEmpty else {
        return resolution.qualities.first
    }
    return resolution.qualities.first { $0.label == preferredLabel }   // ← returns nil on label mismatch
}
```

If the app's `provider` does **not** equal the Agent's resolved provider, and the labels differ
(e.g. the app labels StreamCash's single media playlist `HLS` while the Agent labels it `master`,
or any provider whose labels drift), this returns `nil` → `noSelectedQuality` → the download fails
and nothing sticks in the queue.

Observed real failure (StreamCash, app build that sent `provider: "direct"`):

```
selector: {'provider': 'direct', 'mediaKind': 'hls'}   preferredLabel: "HLS"   assisted: no
→ failed: The requested quality was not available after resolving the source page.
```

**Interim mitigation already shipped (app-side, no Agent change):**
`PMVDL/PMVDL/AgentIntegration.swift`
- `LustreAgentProvider.identifier` maps `streamcash` → `streamCash`.
- `LustreAgentAssistedResolution.loopback` hands the Agent the exact resolved HLS URL for
  `.luluStream` and `.streamCash`, bypassing label matching entirely.

This works for app-initiated jobs but doesn't help other clients (web panel, cloud, watchlist, or
future providers whose labels drift), so the Agent-side fallback is still worth doing.

### Proposed change

In `selectedQuality`, after the exact-label lookup fails, fall back deterministically instead of
returning `nil`, while preserving genuine "requested quality not available" behavior:

1. If a `selector` is present, prefer the first quality whose `mediaKind == selector.mediaKind`
   (and `formatSelector` when provided).
2. Otherwise fall back to `resolution.qualities.first`.
3. Only surface `noSelectedQuality` when the resolution has **no** qualities at all (or when the
   caller explicitly requires an exact match — none do today).

Sketch:

```swift
private func selectedQuality(in resolution: ProviderResolution, selector: StableQualitySelector?, preferredLabel: String?) -> ResolvedQuality? {
    guard !resolution.qualities.isEmpty else { return nil }

    let label = preferredLabel?.trimmingCharacters(in: .whitespacesAndNewlines)

    if let selector, selector.provider == resolution.provider {
        let candidates = resolution.qualities.filter {
            $0.mediaKind == selector.mediaKind &&
            (selector.formatSelector == nil || $0.formatSelector == selector.formatSelector)
        }
        if let exact = candidates.first(where: { $0.label == label }) { return exact }
        if let first = candidates.first { return first }
    }

    if let label, !label.isEmpty {
        if let exact = resolution.qualities.first(where: { $0.label == label }) { return exact }
        // Provider mismatch / drifted label: fall back by media kind, then to the first quality.
        if let selector, let byKind = resolution.qualities.first(where: { $0.mediaKind == selector.mediaKind }) {
            return byKind
        }
    }
    return resolution.qualities.first
}
```

Notes:
- Consider whether to keep strictness for multi-quality providers. If you want to avoid silently
  downgrading a user's explicit quality choice, gate the fallback to `resolution.qualities.count == 1`
  **or** to `label` values in a small generic set (`HLS`, `master`, `stream`, `Video`, `MP4`).
  Pick one and document it.
- Log the fallback at `.notice` with provider + requested/given labels so drift is visible:
  e.g. `record(&job, level: .info, message: "Quality '\(label)' not found; using '\(chosen.label)'.")`.

### Tests

Add to `pmvhavencli/Tests/LustreCoreTests/` (mirror existing provider/resolver tests):
- Label mismatch with a **matching** provider → returns the single/first quality.
- Label mismatch with a **non-matching** provider (`direct` vs resolved `streamCash`) → returns the
  first quality instead of throwing `noSelectedQuality`.
- Multi-quality resolution with an unknown label → returns the first quality of the selector's
  media kind (or the first quality, per the chosen policy).
- Empty resolution → still throws `noSelectedQuality`.

### Rollout checklist

1. `pmvhavencli`: implement + `swift test` green (note: `AgentServiceTests.testFeedEndpointsExposeSitesAndRequestedPage`
   fails on the base commit — pre-existing `browserExtensionRequired`).
2. Commit to `pmvhavencli` and bump `LUSTRECLI_REVISION` in `pmvhavendownloader`.
3. Rebuild the Agent runtime (`swift build -c release`) and reinstall into
   `~/Library/Application Support/LustreStudioAgent/Runtime/<version>` (or re-embed via
   `scripts/embed-lustre-agent-runtime.sh` / `scripts/build-dmg.sh`).
4. Restart the LaunchAgent (this interrupts active downloads — do it when idle).
5. Re-verify with `./.build/out/Products/Release/lustre extract <url>` and an app download.
6. Remove the app-side `loopback` special-cases only if you want to rely on the Agent fallback;
   otherwise keep both (belt and suspenders).

### Acceptance criteria

- Requesting a quality label the Agent doesn't expose no longer fails the job when a usable
  quality exists for the requested media kind.
- Existing label-exact matches are unchanged.
- Only genuinely unusable resolutions surface `noSelectedQuality`.

### References

- App interim fix + session write-up: `docs/SESSION_2026_12_01_LPLAYGO_LULUSTREAM_MISROUTE_FIX.md`
- App file: `PMVDL/PMVDL/AgentIntegration.swift` (`loopback`, `LustreAgentProvider.identifier`)
- Agent commits: `e3ec3e5`, `081c12b`, `b3c362a`, `de4a8a9` (`pmvhavencli`)
