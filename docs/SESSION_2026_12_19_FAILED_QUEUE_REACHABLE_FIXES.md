# 2026-12-19 — Failed queue items: direct HLS, StreamCash CDN, and PornOne generic yt-dlp

## Symptom

The Home queue showed 5 failed downloads. All were rechecked against the live network:

| Queue item | Live check | Outcome |
| --- | --- | --- |
| `https://cdn.streamcash.to/videos/2OgK0zZqnG/index.m3u8` | `200`, valid 6000-byte VOD playlist | **fixed** |
| `https://s10-s501740.97bf1.com/hls/bKgOttQk34jq4PQ3z1M23Mrx5BAXNZrV/index_1280x720.m3u8` | `200`, 1462-segment playlist (`seg_*.woff` MPEG-TS) | **fixed** |
| `https://s1-s501740.97bf1.com/hls/OD0s9lAvWlRXBzWNf1dBhVhO8IASK0Uv/index_1280x720.m3u8?token=…` | `404` (signed token expired) | ignored (not directly reachable) |
| `https://s1-s501740.97bf1.com/hls/jBqo2IIKUn0YXHuGY0xMOZZhQ7iTIUnR/index_404x720.m3u8?token=…` | `404` (signed token expired) | ignored (not directly reachable) |
| `https://pornone.com/threesome/persia-paradise-and-juicy-juice/279922833/` | `200`; yt-dlp returns 720p/480p MP4, ffprobe confirms H.264 + AAC | **fixed** |

## Root causes

### 1. Direct StreamCash CDN `.m3u8` routed to the wrong extractor

`StreamCashExtractor.supports` matched every `*.streamcash.to` host, including
`cdn.streamcash.to`. For a direct CDN playlist URL the extractor fetched the playlist and
looked for the watch page's `window.__PCr` base64 config, then threw
`StreamCash could not extract a video source`. The URL is already the HLS playlist that
`M3U8Extractor` handles.

### 2. Direct HLS job had no Agent-assisted resolution and lost its media kind

For a bare `.m3u8` link, `M3U8Extractor` returns a quality labelled `stream` with kind
`hlsManifest`. `DownloadJobRunner.enqueueAgent` computed the provider as `direct` (the CDN
host has no native provider) and had no assisted-resolution helper for `direct` providers:

- `directLink` only accepted `DirectMediaExtractor.mediaURL` (mp4/mov/webm/mkv).
- `loopback` is restricted to special providers (LuluStream, StreamCash, Eporner, etc.).

The Agent therefore re-resolved the `.m3u8` URL with its own `StaticProviderResolver`.
That direct-media branch returned a `ResolvedQuality` with the default `mediaKind: .direct`
and label `Video`, while the job selector asked for `mediaKind: hls` / label `stream` —
so `selectedQuality` returned `nil` and the job failed with
`The requested quality was not available after resolving the source page.`

The `.woff` segments on the 97bf1 CDN are MPEG-TS (same trick as Vidara). Agent runtime
23 only enabled the `.woff`/`woff2` ffmpeg extension workaround for `provider == .vidara`,
so direct-provider HLS would also fall back to URLSession unnecessarily.

### 3. PornOne (generic yt-dlp) rejected because of JSON `null` codec fields and label mismatch

`yt-dlp`'s `html5` extractor for PornOne emits formats with:

```json
{"format_id":"720p","ext":"mp4","height":720,"vcodec":null,"protocol":"https",
 "video_ext":"mp4","audio_ext":"none","url":"https://s313.pornone.com/…mp4"}
```

- The `acodec` key is absent and `vcodec` is JSON `null`.
- In `PornHubYtDlp.parseMetadata`, `hasVideo` only checked `vcodec` or `height` (height
  works here), `hasAudio` required an `acodec` string, and `isCombinedFormat`'s guard
  `format["vcodec"] == nil, format["acodec"] == nil` failed because JSON `null` decodes to
  `NSNull`, not `nil`. Every PornOne format was skipped →
  `yt-dlp found no complete audio-and-video formats.`
- Even after parsing, the app's UI offers the top progressive source as `MP4`
  (`VideoResultPresentation`), while provider metadata labels it `720p MP4`. The Agent's
  `selectedQuality` only did an exact label match, so legacy jobs would fail with
  `noSelectedQuality`.
- The app also did not hand the resolved progressive MP4 URL to the Agent for the
  `direct` provider (`html5` site name + `pornone.com` host), so the Agent had to run its
  own yt-dlp metadata pass instead of using the URL the app already resolved.

## Changes (app)

- `PMVDL/PMVDL/Extractors/StreamCashExtractor.swift`
  - `supports` now excludes direct media/playlist URLs handled by `M3U8Extractor` /
    `DirectMediaExtractor`.
- `PMVDL/PMVDL/AgentIntegration.swift`
  - new `LustreAgentAssistedResolution.directProviderResolved(...)` hands concrete
    HLS/MP4 media URLs to the Agent when the provider is `direct`.
- `PMVDL/PMVDL/Downloads/DownloadJobs.swift`, `HomeView.swift`,
  `Feed/PornHubBrowserView.swift`
  - chain `directProviderResolved` into every Agent queue path.
- `PMVDL/PMVDL/Info.plist`
  - bumped `CFBundleVersion` 23 → **24** so existing installs roll the new runtime forward.
- `LUSTRECLI_REVISION` pinned to `c63e7ab828567592c6672f068ceb3ecfd6e08dda`.

## Changes (Agent / LustreCLI `c63e7ab`)

- `Sources/LustreCore/StaticProviderResolver.swift`
  - direct `.m3u8` URLs resolve with label `stream` and `mediaKind: .hls`.
- `Sources/LustreAgent/PornHubYtDlp.swift`
  - `isAbsentJSONValue` treats both missing keys and JSON `null` (`NSNull`) as absent.
  - `hasVideo` accepts `video_ext` (not `none`) in addition to `vcodec`/`height`.
- `Sources/LustreAgent/AgentService.swift`
  - `selectedQuality` matches labels case-insensitively and falls back to token matching
    for generic labels (`MP4`, `Video`, `HLS`, `stream`, …) so legacy `MP4` jobs select
    `720p MP4`.
- `Sources/LustreAgent/FFmpegHLSMaterializer.swift`
  - `.woff`/`.woff2` MPEG-TS allow-list and `-extension_picky 0` also apply to
    `provider == .direct` (and nil), matching direct `.m3u8` playlists on the 97bf1 CDN.

## Verification

- App tests (targeted): `ProviderExtractorTests`, `DirectMediaExtractorTests`,
  `DoodStreamExtractorTests`, `LuluStreamExtractorTests`, `LustreAgentLuluStreamTests`,
  `LustreAgentEpornerTests`, `LustreAgentProgressiveHandoffTests`: all pass.
- Live app extraction check (temporary XCTest, removed): `ScraperEngine.extract` on
  `https://cdn.streamcash.to/videos/2OgK0zZqnG/index.m3u8` returns `HLS Stream` / `stream`
  in 0.55 s.
- Agent tests: new cases for direct HLS resolution, PornOne null-codec parsing, and legacy
  no-assisted HLS/`MP4` jobs all pass (one unrelated pre-existing
  `testFeedEndpointsExposeSitesAndRequestedPage` browser-extension failure).
- Live Agent runtime 24 temporary jobs (same legacy payloads as the failed queue rows):
  - s10 `.m3u8` (no assisted, selector `direct`/`hls`, label `stream`): began
    materializing and reached **66.8 MB / ~1.5 GB** in ~20 s; partial file grew steadily.
  - PornOne page (no assisted, selector `direct`/`direct`, label `MP4`): resolved via
    generic yt-dlp and started materializing the 720p MP4, reaching 19.9 MB before
    cancellation.
  - Both temporary jobs were cancelled and deleted; temp output removed.

## Deployment

- Built `LustreStudio-2.2.12-build24-unsigned.dmg` (Debug, arm64) with the embedded
  Agent runtime.
- Installed `/Applications/LustreStudio.app` build 24 (old build backed up to
  `/tmp/LustreStudio.app.backup-20261219-085111`).
- Installed runtime 24 at
  `~/Library/Application Support/LustreStudioAgent/Runtime/24/`, updated
  `~/Library/LaunchAgents/com.pmvdl.lustre-agent.plist` to point at it, and
  bootout/bootstraped `com.pmvdl.lustre-agent`.
- Health: `{"status":"ok","runtimeVersion":"24","databaseReady":true,"activeJobs":0}`.

## Queue notes

- The s10 HLS and PornOne failed queue rows can be retried in the app; the Agent
  re-resolves them with runtime 24 (existing agent DB jobs keep their original payloads).
- The StreamCash CDN extraction failure has no Agent job; retrying it in the Home queue
  re-runs extraction with build 24 and now uses `M3U8Extractor`.
- The two `s1-s501740.97bf1.com` signed URLs are expired (`404`); re-extract them from
  their source page or paste them again once the VPN/network changes if they still matter.
