# Session 2026-11-22 — PornHub portrait-HLS "quality not available" fix

## Summary

Downloading some PornHub videos through the Agent failed with:

> Download failed: The requested quality was not available after resolving the source page.

The failure was not a network or provider block. For portrait PornHub videos, yt-dlp lists
HLS renditions whose **height is the tall side** (e.g. `1080x1924` → `height = 1924`). The
app's `YtDlpExtractor` labels those `"1924p HLS"` and sorts them by that number, so they
outrank every progressive MP4 (`240p/480p/720p/1080p MP4`). The app then queued the Agent
with `preferredQualityLabel = "1924p HLS"` and `mediaKind = hls`. The Agent's own PornHub
resolver (`PornHubYtDlp`) only ever surfaces progressive MP4 qualities (`"1080p MP4"`, …)
as `mediaKind = ytDlp`, so nothing matched → `AgentServiceError.noSelectedQuality`.

Test link: `https://www.pornhub.com/view_video.php?viewkey=6963f46589a5b`

## Diagnosis

### Evidence

Agent `~/Library/Application Support/LustreStudioAgent/jobs.sqlite3` and the app's persisted
`downloadQueue` (UserDefaults) both held the failing job:

```
id: 7307F648-…  sourcePageURL: …/view_video.php?viewkey=6963f46589a5b
qualitySelector: { provider: "pornhub", mediaKind: "hls" }
preferredQualityLabel: "1920p HLS"
status: failed  message: "Download failed: The requested quality was not available after resolving the source page."
```

A second item in the same batch (`viewkey=66ee21468bafa`) failed identically with
`preferredQualityLabel = "1924p HLS"`. Every *successful* PornHub job in the same database used
`preferredQualityLabel = "1080p MP4"` with `mediaKind = direct`.

### Where the label comes from

`yt-dlp` on a portrait PornHub video intermittently returns both progressive MP4 and HLS
renditions:

```
240p     mp4  h=240   https
hls-572  mp4  h=428   w=240   m3u8_native
480p     mp4  h=480   https
hls-1276 mp4  h=854   w=480   m3u8_native
720p     mp4  h=720   https
hls-2327 mp4  h=1282  w=720   m3u8_native
1080p    mp4  h=1080  https
hls-3803 mp4  h=1924  w=1080  m3u8_native   ← portrait tall side
```

`YtDlpExtractor.isHLSFormat` treats `protocol = m3u8_native` as HLS, and
`qualityLabel(height:ext:kind:)` builds `"1924p HLS"`. Sorting (`resolution(from:)`) reads the
leading number, so the HLS rendition sorts above the progressive MP4s. When yt-dlp's default
`url` is the HLS rendition, `source.mp4` is `nil`, and `HomeView.preferredBatchTarget` fell
through to `source.hls.first { $0.kind != .pageUrl }` → the `"1924p HLS"` entry.

### Why the Agent can't match it

The Agent (`pmvhavencli/Sources/LustreAgent`) resolves PornHub through `PornHubYtDlp`, whose
`parseMetadata` only emits qualities with `mediaKind = .ytDlp` and labels like `"1080p MP4"`
(it skips `m3u8_native` formats that have no paired audio). `AgentService.selectedQuality`
first filters by `quality.mediaKind == selector.mediaKind`; `hls` never equals `ytDlp`, so the
selector finds no candidate, and the label fallback (`"1924p HLS"`) never matches the Agent's
`"…p MP4"` labels. The result is `noSelectedQuality`.

This is the same class of bug as the 2026-11-20 HQPorner fix: the app's local resolution and
the Agent's resolution disagree, and the app only hands an assisted resolution over for
WebView providers and HQPorner.

## Fix

App-side only; no Agent rebuild.

### `PMVDL/PMVDL/AgentIntegration.swift`

`LustreAgentAssistedResolution.loopback` now also returns an assisted resolution for
`provider == "pornhub" && isHLS`. The Agent's `extractionForJob` accepts the supplied URL +
headers + `mediaKind` verbatim, so the exact HLS rendition the app resolved is downloaded
(via the Agent's ffmpeg HLS materializer) instead of being re-resolved into an unmatchable
MP4-only set.

### `PMVDL/PMVDL/HomeView.swift`

`preferredBatchTarget` now prefers a `.direct` progressive quality when `source.mp4` is absent
before falling back to HLS, then to a deferred `.pageUrl`. Batch downloads therefore keep
using the Agent's well-supported progressive MP4 path, and only explicit HLS selections rely
on the new assisted handoff.

## Verification

- Reproduced the exact Agent failure and confirmed the label/kind mismatch against the running
  Agent's `jobs.sqlite3` and the app's persisted queue.
- `xcodebuild` Debug build **SUCCEEDED** (x86_64, `com.pmvdl.app` 2.2.7 build 17).
- **No Agent rebuild/restart required.** The fix is app-side only; the Agent already supports
  `assistedResolution` (from the HQPorner fix), and the running runtime (17) matches the app's
  `CFBundleVersion` (17), so no update/restart is triggered.
- Test app: `/tmp/lustrestudio-typecheck-build/Build/Products/Debug/LustreStudio.app`
  (built with `-derivedDataPath /tmp/lustrestudio-typecheck-build`).
- **User confirmed the download now works** after quitting the installed app, launching the
  Debug build, and re-adding the link.

## Follow-ups

- Existing failed queue rows keep their stored `"…p HLS"` label and no assisted resolution, so
  they must be removed and re-added to pick up the fix.
- The Agent's `PornHubYtDlp.parseMetadata` could expose portrait HLS renditions (with a label
  matching the app's) so the two resolvers agree without an assisted handoff.
