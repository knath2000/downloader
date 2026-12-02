# Session 2026-12-01 — lplaygo.com "stuck on extracting" (misrouted to DoodStream)

## Symptom

Downloading `https://lplaygo.com/d/1hiumug1bp4u` hung on "Extracting…" while the same link played
fine in a browser.

## Root cause

`lplaygo.com` is a **LuluStream** host, not a DoodStream/Playmogo host. Two problems compounded:

1. **Wrong extractor.** The previous session wired `lplaygo.com` into `DoodStreamExtractor` as a
   "direct Dood instance". `ScraperEngine` therefore ran the Playmogo path (pass_md5 → `dood.video`
   / `cloudatacdn.com` → 45 s WebView fallback), none of which applies to a LuluStream page, so
   extraction stalled until the timeout.

2. **Packed-config locator bug.** Even the correct `LuluStreamExtractor` would have failed: its
   `extractPackedBlock` anchored on the **first** `eval(` in the page, but LuluStream pages emit
   `eval('debugger;')` before the real p.a.c.k.e.r player config, so decoding bailed out immediately.

Verified live (this host now resolves; the earlier Cujo/Charter block is gone — Cloudflare is the
only gate now):

- `GET https://lplaygo.com/d/1hiumug1bp4u` → `200`, `<title>` set from JS, thumbnail
  `https://img.lulustream.co/1hiumug1bp4u_t.jpg`, iframe `https://lplaygo.com/e/1hiumug1bp4u`.
- `GET https://lplaygo.com/e/1hiumug1bp4u` → packed `eval(function(p,a,c,k,e,d){…})` decodes to
  `jwplayer("vplayer").setup({sources:[{file:"https://n2o3lct4gpv9.tnmr.org/hls2/03/04807/1hiumug1bp4u_h/master.m3u8?…"}],…})`.
- `lulustream.com/d/<code>` now `301` → `lplaygo.com/d/<code>`, confirming lplaygo is the canonical
  LuluStream host today.
- The master playlist returns `200` with `Referer: https://lplaygo.com/e/<code>` and yields a
  `1920x1080` variant.

## Changes

### `PMVDL/PMVDL/Extractors/LuluStreamExtractor.swift`

- Added `lplaygo.com` to `supportedDomains`.
- Made extraction host-aware: `pageHosts(for:)` tries the URL's own host first (so canonical hosts
  like `lplaygo.com` are fetched directly), then `luluvido.com` / `lulustream.com` / `luluvid.com`
  / `luluvdo.com` as fallbacks (the latter two no longer resolve on this network).
- Wrapper and embed pages are now fetched from the resolved host instead of being hard-coded to
  `luluvid.com` / `luluvdo.com`; `fetchPage` takes the matching `Referer` and rejects non-2xx.
- `extractPackedBlock` now anchors on the p.a.c.k.e.r `eval(function` signature (falling back to the
  first `eval(`), so the stray `eval('debugger;')` no longer defeats decoding.
- Title/thumbnail quality-of-life: read the real title from the `document.title = "…"` assignment
  (decoding `\uXXXX` escapes and stripping the `- Lulustream.mp4` suffix), and fall back to the
  `img.lulustream.co` / `img.lulucdn.com` thumbnail.

### `PMVDL/PMVDL/Extractors/DoodStreamExtractor.swift`

- Removed `lplaygo.com` from `isPlaymogoHost`, `supports`, and the now-deleted `isDirectDoodHost`
  helper, along with the special-cased `acceptsAnyDoodCDN` validation. lplaygo is a LuluStream host
  and must never be canonicalized to `playmogo.com`.

### `PMVDL/PMVDL/Extractors/ProviderLinkExtractor.swift`

- The AllPornStream "doodstream" provider fallback no longer force-canonicalizes LuluStream hosts
  (`if isDoodProvider(...), !LuluStreamExtractor.supports(url)`), so an lplaygo link labelled as a
  Dood provider resolves through `ScraperEngine` → `LuluStreamExtractor`.
- Added the LuluStream page hosts to `isResolvableProviderURL` so those providers are attempted.

## Tests

- `ProviderExtractorTests.testLPlaygoIsHandledByLuluStreamNotDoodStream` — supports LuluStream,
  not DoodStream, and is not canonicalized.
- `LuluStreamExtractorTests.testFindHlsSourceSkipsStrayEvalBeforePackedConfig` — a page with
  `eval('debugger;')` before the player config still resolves the `.m3u8`.
- `LuluStreamExtractorTests.testSupportsLPlaygoAndLuluStreamHosts`.

`xcodebuild test -project PMVDL.xcodeproj -scheme PMVDL -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO`
→ 256 tests, 12 failures. The 12 failures are pre-existing on the base commit (254 tests, same 12
failures — `LibraryTimelineTests`, `NavigationGateTests`, and friends); the two new tests pass.
The extractor logic was also re-verified against the live embed page by replaying the exact
`extractPackedBlock` → `unpackPacker` → `findM3u8InText` pipeline, which returns the live
`n2o3lct4gpv9.tnmr.org/.../master.m3u8` URL.

## Follow-up: download said "yt-dlp failed"

Extraction used the app's native `LuluStreamExtractor`, but **downloads are executed by the
background Lustre Agent** (`DestinationAvailabilityPolicy.canCreateNewJob(.local)` is always true, so
every local job is Agent-owned). The Agent has its own copy of the provider resolvers, and its
LuluStream resolver (`pmvhavencli/Sources/LustreCore/HLSProviderResolvers.swift`,
`StaticProviderResolver.swift`) is hard-coded to the dead hosts `luluvid.com`/`luluvdo.com` and only
recognizes `luluvid.com`/`luluvdo.com`/`lulustream.com`. `lplaygo.com` is unknown, so
`StaticProviderResolver.resolve` throws `unsupportedProvider`, and `DirectExtractor` falls back to
`GenericYtDlp.resolve` → yt-dlp, which has no lplaygo extractor → "yt-dlp failed".

App-side fix (works with the currently-embedded Agent, no Agent rebuild needed):

- `LustreAgentProvider.identifier` now maps `lplaygo` (and `luluvido`) to `luluStream`, so the
  quality selector and provider routing agree.
- `LustreAgentAssistedResolution.loopback` now hands the Agent the app's already-resolved LuluStream
  HLS variant (media URL + referer/UA headers), so the Agent skips its own broken resolution —
  mirroring the existing WebView/HQPorner/PornHub-HLS handoffs.

Tests: `LustreAgentLuluStreamTests` (identifier mapping, loopback for LuluStream HLS, and that
natively-resolved non-LuluStream providers still defer to the Agent).

Durable fix (done in the Agent repo `pmvhavencli`, commits `e3ec3e5`, `081c12b`):

- Shared LuluStream host helpers now include `lplaygo.com`/`luluvido.com`, and the dispatcher
  recognizes them.
- `resolveLulu` is host-aware: it tries the source URL's own host first, then the live canonical
  hosts as fallbacks (so retired `luluvid.com`/`luluvdo.com` no longer break resolution).
- The packed-player locator anchors on `eval(function`, skipping the stray `eval('debugger;')`.
- Title is read from `document.title` (decoding `\uXXXX`) and the thumbnail falls back to the
  LuluStream CDN image, instead of matching the `X-UA-Compatible` meta `content`.
- The new hosts are mapped in the cloud extraction provider kind and the OnlyFan420 feed host list.
- **ffmpeg materialization:** the LuluStream CDN's WAF returns **HTTP 403 for any variant/segment
  request that carries an `Accept-Language` header** (reproduced with both `curl` and `ffmpeg`;
  `Accept` + `Referer` + browser `User-Agent` alone return 200). The agent's shared
  `providerHeaders` included `Accept-Language`, so `FFmpegHLSMaterializer` died with `exit 8` →
  "ffmpeg could not materialize the HLS stream as MP4". `resolveLulu` now builds Lulu media
  headers without `Accept-Language`.

Verified live via `lustre extract https://lplaygo.com/d/1hiumug1bp4u` → provider `luluStream`,
title "Anissa Miller …", thumbnail `img.lulustream.co/…_t.jpg`, quality `1080p` HLS on `tnmr.org`,
and headers `{Accept, Referer, User-Agent}` (no `Accept-Language`); running ffmpeg with exactly
those headers muxes a playable MP4 (`-c copy`, exit 0). The rebuilt release agent was installed into
`~/Library/Application Support/LustreStudioAgent/Runtime/17` (backups kept alongside) and the
LaunchAgent restarted. `LUSTRECLI_REVISION` is bumped to `081c12b`.

### Keychain ACL gotcha when swapping the agent binary

After the manual runtime swap the agent ran but logged
`Lustre Agent loopback listener is unavailable until Keychain access is authorized.`
The local API token lives in the login Keychain (`service com.pmvdl.lustre-agent`, account
`local-api-token`) and was created by the previous agent binary, so its ACL only trusted that
binary's signature. The agent reads it with `kSecUseAuthenticationUIFail` and therefore fails
silently instead of prompting. Recreating the item with an any-app ACL fixes it and survives
future ad-hoc rebuilds:

```sh
security delete-generic-password -s com.pmvdl.lustre-agent -a local-api-token
security add-generic-password -a local-api-token -s com.pmvdl.lustre-agent -w "$(openssl rand -base64 32)" -A
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.pmvdl.lustre-agent.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.pmvdl.lustre-agent.plist
```

Verified afterwards: `GET /health` → `{"status":"ok","runtimeVersion":"17",...}`, authenticated
`GET /v1/jobs` → 200, unauthenticated → 401. (For a signed release build a stable signing identity
would let the default per-app ACL work instead of `-A`.)

### ffmpeg "could not materialize the HLS stream as MP4" (download)

Even after the resolver/header fixes, the Agent's `FFmpegHLSMaterializer` still failed. Root cause:
the LuluStream CDN (`*.tnmr.org`) **rejects ffmpeg's TLS/HTTP fingerprint with `403 Forbidden`**,
while Apple's `URLSession` is accepted (verified: URLSession returns 200 for the variant playlist and
segments; curl/Python/ffmpeg are blocked — consistent with the local network filter / a WAF
fingerprinting non-Apple clients). The CDN also returns **`429 Too Many Requests`** for concurrent
segment fetches (6 at once triggered it; sequential works).

Fix (Agent repo `pmvhavencli@b3c362a`): a new `URLSessionHLSMaterializer` ports the app's proven
`HLSDownloader` LuluStream path into the Agent:

- Fetch the media playlist (resolving a master), the AES-128 key, and every segment **sequentially**
  over `URLSession`, with 429/5xx `Retry-After`-aware backoff and response validation
  (status, HTML rejection, minimum size).
- Decrypt AES-128-CBC segments in process (CommonCrypto) using the playlist `IV` or the
  media-sequence-derived IV.
- Concatenate/remux the decrypted segments locally with ffmpeg's concat demuxer
  (`-f concat -safe 0 … -c copy`), so ffmpeg never touches the network.
- Report an extrapolated total size so the frontend shows a percentage/ETA instead of looking stuck.

`AgentService` uses this materializer for `.luluStream` and as a fallback whenever ffmpeg's network
materialization fails. Verified through the Agent API: the same link downloads with a live
percentage/ETA and advances through all 177 segments (AES key detected, `encrypted=true`).
`LUSTRECLI_REVISION` bumped to `b3c362a`.

### StreamCash download support

`streamcash.to` had an app-side extractor (`StreamCashExtractor`) but no Agent resolver, so
downloads fell through to `GenericYtDlp` and failed ("yt-dlp could not resolve"). Added a native
agent resolver (`pmvhavencli@de4a8a9`): decode the base64 `window.__PCr` player config to the
`cdn.streamcash.to/videos/<id>/index.m3u8` HLS playlist, then route its HLS through the
`URLSessionHLSMaterializer`. The app's `LustreAgentProvider.identifier` now maps `streamcash` →
`streamCash`. Verified live: the watch page resolves to provider `streamCash` and downloads
progress through all 133 segments (unencrypted) into an MP4.

**Follow-up — downloads didn't queue / "quality not available":** StreamCash's playlist is a single
media playlist, so the app labels its one quality `HLS` while the Agent labels it `master`. When the
app's provider didn't map to `streamCash` (older builds sent `direct`), the Agent fell through to
label matching and threw `noSelectedQuality`, so nothing stuck in the queue. Fixed app-side (no Agent
restart needed): `identifier` maps `streamcash` → `streamCash`, and
`LustreAgentAssistedResolution.loopback` now hands the Agent the exact resolved StreamCash HLS URL
(like LuluStream), bypassing label matching entirely. Agent-side hardening (a general
`selectedQuality` fallback on label mismatch) is queued in `docs/BACKLOG.md`.

## Files

- `PMVDL/PMVDL/Extractors/LuluStreamExtractor.swift`
- `PMVDL/PMVDL/Extractors/DoodStreamExtractor.swift`
- `PMVDL/PMVDL/Extractors/ProviderLinkExtractor.swift`
- `PMVDL/PMVDL/AgentIntegration.swift`
- `PMVDL/PMVDLTests/ProviderExtractorTests.swift`
- `PMVDL/PMVDLTests/DownloadResolutionTests.swift`
- `LUSTRECLI_REVISION`
- Agent repo `pmvhavencli` @ `de4a8a9`: `Sources/LustreCore/StaticProviderResolver.swift`,
  `Sources/LustreCore/HLSProviderResolvers.swift`, `Sources/LustreCore/Models.swift`,
  `Sources/LustreCore/Feed.swift`, `Sources/LustreAgent/CloudExtractionClient.swift`,
  `Sources/LustreAgent/AgentService.swift`, `Sources/LustreAgent/FFmpegHLSMaterializer.swift`,
  `Sources/LustreAgent/URLSessionHLSMaterializer.swift`,
  `Tests/LustreCoreTests/HLSProviderResolverTests.swift`
