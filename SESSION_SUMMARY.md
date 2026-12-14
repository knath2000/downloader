# Latest Session - 2026-12-13 Vidara ffmpeg HLS Reconnect Loop Fixed

See `docs/SESSION_2026_12_13_VIDARA_FFMPEG_HLS_RECONNECT_FIX.md` for the full record. In summary: a Vidara 720p job never progressed through ffmpeg because the valid 1009-segment VOD manifest used `.woff`-named MPEG-TS segments and `-reconnect_streamed 1` looped forever at the 211,054-byte playlist EOF (`Will reconnect at 211054 ... error=End of file`). The 90-second stall watchdog killed three attempts, then the job fell back to URLSession at ~0.7–1 MB/s. ffmpeg needed `-extension_picky 0` to accept the `.woff` extension/content mismatch, and it must not use stream reconnect for VOD manifests. The Agent now passes `-reconnect_streamed 0` while keeping `-reconnect 1`, and Vidara's allow-list contains both `woff` and `woff2`. `FFmpegHLSMaterializerTests` pass 6/6 and a release build succeeds. The rebuilt Agent was installed into Runtime 23 (backups `*.bak-20261213201328`) and the app's embedded runtime; launchd required a bootout/bootstrap to refresh its cached code requirement. Health reports `ok` with zero active jobs. A temporary Agent job reached 76 MB in 20 seconds with no fallback and was cancelled/deleted; the real restarted Gattouz0 download reached 123.7 MB / 1.69 GB (7.3%) through ffmpeg PID 15198 with `-reconnect_streamed 0`. The app pin is bumped to `a503561`. Also recorded the proposed Feed browser multi-tab design at `docs/plans/2026-12-09-feed-browser-multi-tab.md`; it was not implemented.

# Previous Session - 2026-12-07 PornHub Downloaded Badges for Existing Library Items

See `docs/SESSION_2026_12_07_PORNHUB_BADGE_RETROACTIVE.md` for the full record. In summary: the PornHub browser feed was decorating thumbnail `<img>` elements instead of a renderable container. Current PornHub cards put `thumb` directly on the image, so `image.closest(...)` returned the image itself and the green badge existed in the DOM but was never painted. `findThumbHost` now rejects replaced elements (`img`, `picture`, `video`, `source`) and walks up to an anchor/wrapper. The badge script is also installed at document end and force-reinjected after navigation, because the payload dedupe cache was skipping new documents. PornHub viewkey extraction now tolerates whitespace, escaped `&amp;` query strings, and malformed legacy URLs, so already-downloaded library items light up without a migration. Validation: real PornHub markup replayed in a `WKWebView` harness shows badges on anchors/wrappers at `22×22`; Debug build passed; `PornHubBrowserTests` 25/25 and targeted `DownloadedFeedIndex` tests passed. One unrelated pre-existing `FeedFavoritesTests` shared-state failure remains.

# Previous Session - 2026-12-06 Rentry Provider-Host Fallback and my3cloud Downloads

See `docs/SESSION_2026_12_06_RENTRY_HOST_FALLBACK_MY3CLOUD.md` for the full record. In summary: the OnlyFan420/Allsex24 right-click menu was falling back to Safari’s native menu because the shared `FeedProviderHosts` allow-list had drifted again — `my3cloud.com`, `lulust.com`, and `playmate.to` were present on the live pages but missing from the list. The same list feeds the injected context-menu JavaScript, `FeedBrowserSite.rentry.allows`, the browser feed mapper, and `RentryFeedScraper`, so those rows were rejected on both sides. The live row order explains the symptom: OnlyFan420 starts with `lplaygo.com`/`vidara.so` rows and then switches to `my3cloud.com`/`streamcash.to` blocks; Allsex24 starts with a large `my3cloud.com` block and later switches to `playmogo.com`. A structural Rentry fallback now treats external anchors inside `.entry-text` that wrap an `<img>` as videos even when the host is unknown, so future provider drift still gets the custom menu. `my3cloud.com` is now a `DoodStreamExtractor` host using the static `/pass_md5/` → `cloudatacdn.com` resolver with a `.direct` quality and headers; the parser now ranks `/pass_md5/` patterns above generic `$.get()` so my3cloud’s earlier `/push_open/` call cannot shadow the player request, and my3cloud is excluded from Playmogo canonicalization. `lulust.com` is a LuluStream alias whose file codes fall back to `lplaygo.com`/`lulustream.com` because its DNS no longer resolves. A new `cloudCdnMirrorResolved` assisted handoff sends the exact signed URL to the Agent, so direct downloads use the existing dynamic 8 MB / 4-connection parallel range scheduler. Validation: Debug build succeeded; 47 targeted tests passed; live my3cloud flow returned `200 video/mp4`, `Accept-Ranges: bytes`, and `206` for a range request. **Deployed:** `/Applications/LustreStudio.app` 2.2.12 (build 23) replaced (backup at `/tmp/LustreStudio.app.backup-20261206-200056`); Agent Runtime 23 is running with `status=ok`, `databaseReady=true`, `activeJobs=0`, and the running/bundled binary hash matches (`7ba55955…`). Remaining gap: `playmate.to` is recognized by the feed/menu but has no native extractor because the host currently returns Cloudflare 525 and is a SPA.

# Previous Session - 2026-12-02 Force Start and Transfer Throughput Overhaul

See `docs/SESSION_2026_12_02_FORCE_START_AND_TRANSFER_SPEED.md` for the full record. In summary: queued downloads now expose **Force Start** (Downloads and Home), which bypasses the normal Agent/in-process concurrency admission for that job, with 404 recovery for Agent jobs. Separately, the background Agent's direct-media path moved from a single connection at a ~0.5 MB/s CDN throttle to a dynamic 8 MB range-chunk scheduler with slow-edge connection recycling, sparse preallocation, and safe single-stream fallbacks. Local Runtime 17 was configured with parallel ranges enabled and four streams; live MixDrop testing reached ~10–14 MB/s (77 MB in 8 s, 243 MB in 20 s) versus the old ~0.5 MB/s plateau. StreamCash HLS now uses three segment workers (~4.3 MB/s, up from ~1.2–1.6), LuluStream stays sequential because of CDN 429s but decrypts inline, and Vidara/PMVHaven ffmpeg HLS can use multiple connections. The app build with Force Start is `/Applications/LustreStudio.app`; the new Agent is running separately from Runtime 17. The Agent source changes are uncommitted and the app pin is not yet bumped for packaging.

The focused Force Start record remains at `docs/SESSION_2026_12_02_FORCE_START_QUEUED_DOWNLOADS.md`. Detailed Agent measurements and implementation notes live in `../pmvhavencli/docs/SESSION_2026_12_02_TRANSFER_THROUGHPUT.md`.

Follow-up deployed 2026-12-02 after the queue drained: Eporner now uses an app-assisted media handoff. The app's yt-dlp-resolved `.mp4`/`.m3u8` URL is passed to the Agent as provider `eporner`, so direct media uses the range scheduler and HLS uses the three-worker URLSession path. If the assisted URL expires, the Agent clears it, re-resolves once through generic yt-dlp, and retries. Generic yt-dlp materialization also gets `--concurrent-fragments 4`. App/Agent builds and the new Eporner/assisted-fallback tests pass. Runtime 17 was updated (backup `Runtime/17.backup-20261202-135729`, Agent PID 6050), and `/Applications/LustreStudio.app` was replaced with the new build. A native Eporner resolver and watchlist fast path remain future work.

# Previous Session - 2026-12-01 lplaygo.com "Stuck on Extracting" (Misrouted to DoodStream)

See `docs/SESSION_2026_12_01_LPLAYGO_LULUSTREAM_MISROUTE_FIX.md` for why `https://lplaygo.com/d/<code>` hung on "Extracting…" (`lplaygo.com` is a **LuluStream** host that the previous session mistakenly wired into `DoodStreamExtractor`, and `LuluStreamExtractor`'s packed-config locator locked onto an `eval('debugger;')` before the real player config), and for the follow-up "yt-dlp failed" download error (downloads run in the background Lustre Agent, whose LuluStream resolver still pins the dead `luluvid.com`/`luluvdo.com` hosts and never heard of `lplaygo.com`, so it fell back to yt-dlp). The app now routes lplaygo to `LuluStreamExtractor` and hands the Agent the resolved HLS variant via an assisted resolution. The Agent repo was also fixed (`pmvhavencli@e3ec3e5`, `081c12b`; pin bumped) to resolve `lplaygo.com` natively — host-aware LuluStream resolver, packed-player locator anchored on `eval(function`, JS title/CDN thumbnail, and Lulu media headers that drop `Accept-Language` (the CDN WAF 403s ffmpeg otherwise) — verified live with `lustre extract` and an actual `ffmpeg -c copy` mux. After swapping the agent binary, a stale Keychain ACL blocked the loopback listener ("could not connect to server"); the `local-api-token` item was recreated with an any-app ACL and the agent restarted. Downloads then failed in ffmpeg because the CDN rejects ffmpeg's TLS/HTTP fingerprint (403) and rate-limits concurrent segment fetches (429), so the Agent now fetches Lulu HLS over URLSession, decrypts AES-128 in process, concatenates locally, and reports a live percentage/ETA (`pmvhavencli@b3c362a`). Native StreamCash support was added too (`pmvhavencli@de4a8a9`): the agent decodes the `__PCr` config to the `cdn.streamcash.to` HLS and materializes it to MP4 via the URLSession path. A follow-up fixed StreamCash downloads not queueing (the app labeled the quality `HLS`, the agent `master`, and an old `direct` provider mapping broke label matching): the app now maps `streamcash` → `streamCash` and hands the agent the exact resolved URL via the assisted-resolution path (app-side only). A deferred agent-side hardening (general `selectedQuality` label-mismatch fallback) is queued in `docs/BACKLOG.md`.

# Previous Session - 2026-11-22 PornHub Portrait-HLS "Quality Not Available" Fix

See `docs/SESSION_2026_11_22_PORNHUB_PORTRAIT_HLS_RESOLUTION_FIX.md` for why some PornHub downloads failed with "The requested quality was not available after resolving the source page" (portrait videos expose HLS renditions labelled by their tall-side height, e.g. "1924p HLS", which the Agent's PornHub resolver can never match because it only emits progressive MP4 `ytDlp` qualities), the app-side `assistedResolution` handoff for PornHub HLS, and the batch-quality preference fix.

# Previous Session - 2026-11-20 Agent Crash on Cancel/Pause (readChunk race)

See `docs/SESSION_2026_11_20_AGENT_READCHUNK_CRASH_FIX.md` for why PornHub downloads looked stuck at "Materializing media" (the agent crashed with SIGABRT in `StreamingProcessRunner.readChunk` when `closeReads()` closed a `FileHandle` mid-read, restarting the agent and requeuing jobs), the fix, the regression test, and the redeploy.

# Previous Session - 2026-11-20 yt-dlp Progress Stream Fix (Agent)

See `docs/SESSION_2026_11_20_YTDLP_PROGRESS_STREAM_FIX.md` for why PornHub/yt-dlp downloads showed only "Materializing media" with no percentage (the agent parsed yt-dlp progress from stderr, but yt-dlp writes it to stdout), the `StreamingProcessRunner` fix, new agent tests, and the rebuild/redeploy steps.

# Previous Session - 2026-11-20 StreamCash and lplaygo Extractors

See `docs/SESSION_2026_11_20_STREAMCASH_LPLAYGO_EXTRACTORS.md` for the new `StreamCashExtractor` (`window.__PCr` base64 player config → `cdn.streamcash.to` HLS), `ProviderExtractorTests` (6 passing), and the then-current `lplaygo.com` handling. **Correction (2026-12-01):** lplaygo was misclassified as a DoodStream/Playmogo host here; it is a LuluStream host — see `docs/SESSION_2026_12_01_LPLAYGO_LULUSTREAM_MISROUTE_FIX.md`.

# Previous Session - 2026-11-20 OnlyFan420/Rentry Feed Right-Click Menu Provider Hosts

See `docs/SESSION_2026_11_20_FEED_CONTEXT_MENU_PROVIDER_HOSTS.md` for why only the first few videos on the OnlyFan420 rentry feed showed the custom right-click menu (a short, five-times-duplicated provider host allow-list missing `luluvido.com`, `lplaygo.com`, and `streamcash.to`), the centralized `FeedProviderHosts` fix, and validation.

# Previous Session - 2026-11-20 HQPorner Download Fix (Agent Assisted Resolution)

See `docs/SESSION_2026_11_20_HQPORNER_AGENT_RESOLUTION_FIX.md` for the HQPorner "could not resolve" diagnosis (Agent resolves via Lustre Cloud to a staging-only URL that 404s on local fallback), the app-side `assistedResolution` fix, the batch quality-label and provider-mapping fixes, verification against the running Agent, and the local Debug build/launch path.

# Previous Session - 2026-08-17 Agent-Owned Downloads, Titles, ETAs, and Queue Priority

See `docs/SESSION_2026_08_16_AGENT_WATCHLIST_QUEUE.md` for the persistent Lustre Agent migration, local Watchlist and per-video extraction, authoritative Feed/extraction titles, three-download cap, total and individual ETAs, persisted editable queue priorities, durable removal/retry recovery, commits, validation, and the latest verified installer.

# Previous Session - 2026-07-18 Provider Resolution Observability and MixDrop Fallback

See `docs/SESSION_2026_07_18_PROVIDER_RESOLUTION_OBSERVABILITY.md` for per-result resolver-method labels, trusted Dood provider canonicalization, challenge-only verification behavior, and the MixDrop WebView media-capture fallback for browser-only provider pages.

# Previous Session - 2026-07-17 DoodStream/Playmogo Resolution and Verification

See `docs/SESSION_2026_07_17_DOOD_PLAYMOGO_RESOLUTION.md` for the confirmed AllPornStream provider chain, Playmogo pass_md5/CloudAta resolution, vide0 alias handling, manual Cloudflare verification fallback, and validation.

# Latest Session - 2026-07-14 Queue, Library, Feed, Home, and Reliability

See `docs/SESSION_2026_07_14_QUEUE_LIBRARY_FEED_HOME_RELIABILITY.md` for queue transfer diagnostics, bounded transient retry recovery, WebDAV throughput improvements, Library organization and verification, the controlled-native Feed actions, faster Home extraction, validation, and the current Debug build path.

# Previous Session - 2026-07-12 Personal Pro License, Multi-Destination Transfers, and Menu Bar

See `docs/SESSION_2026_07_12_PERSONAL_LICENSE_TRANSFERS_MENU_BAR.md` for the local rotating Pro-code activation flow, Feed downloaded badges, concurrent Google Drive plus Seedbox transfers, persistent macOS menu-bar controls, version `2.2.4`, and validation.

# Previous Session - 2026-07-12 Modular Refactor and WebDAV Folder Picker

See `docs/SESSION_2026_07_12_MODULAR_REFACTOR_WEBDAV_PICKER.md` for the provider/job/UI modularization, WebDAV folder picker, successful external-Xcode Debug build, and follow-up boundary for Pro/license work.

# Previous Session - 2026-07-12 Security, Seedbox Connections, and Self-Signed WebDAV

See `docs/SESSION_2026_07_12_SECURITY_SEEDBOX_WEBDAV.md` for the Seedbox WebDAV/SFTP settings flow, the self-signed WebDAV ATS finding and narrow endpoint exception, current security-hardening work, and validation.

# Previous Session - 2026-07-10 Feed, Library, Sleep Prevention, and VPN Cleanup

See `docs/SESSION_2026_07_10_FEED_LIBRARY_SHELL.md` for the durable summary of the custom context menus, compact completed-download modal rows, keep-awake hardening, VPN retry removal, Feed shell geometry/extraction behavior, Library shell sizing, version `2.2.3`, and local unsigned DMG validation.

# Latest Session - 2026-07-09 Internal Feed Source Navigation and Shell Alignment

See `docs/SESSION_2026_07_09_FEED_SOURCE_NAVIGATION.md` for the durable summary of in-app queue source navigation, deferred WebView loading, unsupported-source feedback, opaque titlebar fallback, Feed chrome spacing, and validation.

---

# Previous Session - 2026-07-06 Feed Browser, Modal Settings, App Shell Responsiveness, and VidDL 2.2.1 DMG

See `docs/SESSION_2026_07_06_FEED_SETTINGS_DMG.md` for the durable summary of the browser-only Feed cleanup, restored Feed multi-select action overlay, session-persistent Feed selection above the collapsible navigation pill, single-pane extraction loading, extraction result scroll-performance polish, modal-first Settings redesign, instant cold tab placeholders, larger collapsible bottom navigation pill, unsigned personal-use packaging path, and VidDL `2.2.1` local DMG.

---

# Previous Session - 2026-07-04 Startup Deadlock Fix, Home Queue Detail Work, and Local Unsigned DMG

See `docs/SESSION_2026_07_04_STARTUP_QUEUE_DMG.md` for the durable summary of the Home compact queue detail work, singleton-init launch deadlock diagnosis and fix, external-Xcode unsigned Debug build path, and local unsigned/unnotarized DMG packaging.

---

# Latest Session - 2026-05-09 Settings Scope Cleanup, Updater Removal, and Profile Formatting

See `docs/SESSION_2026_05_09_SETTINGS_PROFILE_CLEANUP.md` for the durable summary of the selector-driven Cloud Destinations settings section, legacy upload automation removal, updater removal, legacy companion-scope removal, Profile AI Analysis formatting repair for flattened cached narratives, validation, and launch work.

---

# Previous Session - 2026-05-09 Feed/Profile/PornHub Downloads/Home Controls

See `docs/SESSION_2026_05_09_FEED_PROFILE_PORNHUB_DOWNLOADS_HOME.md` for the durable summary of Feed lazy loading, smoother scrolling, PornHub subscription picker/parser fixes, Profile performer links to PornHub uploaders, PornHub stale CDN download refresh for HTTP 472, Home Resume All, Settings prevent-sleep behavior, validation, and launch work.

---

# Previous Session - 2026-05-07 PornHub Feed, Login, and Preview

See `docs/SESSION_2026_05_07_PORNHUB_FEED.md` for the durable summary of the PornHub feed source, WKWebView cookie login, section picker, flat source-order grid, in-app uploader navigation, hover MP4 previews, parser corrections, and validation.

---

# Earlier Session - 2026-05-07 Floating Navigation

See `docs/SESSION_2026_05_07_FLOATING_NAVIGATION.md` for the durable summary of the full-window shell, floating bottom pill navigation, bottom-strip diagnostics, final zero-inset fix, validation, and launch work.

---

# Earlier Session - 2026-05-07 Feed, Home Queue, HQPorner, and Theming

See `docs/SESSION_2026_05_07_FEED_HOME_HQPORNER.md` for the durable summary of the latest Home, compact queue, thumbnail, Feed, HQPorner, site-capability, site-theming, README, validation, and launch work.

---

# VidDL LuluVid/LuluStream Extractor Fix - Session Summary
**Date:** 2026-05-04
**Project:** VidDL
**Issue:** LuluVid/LuluStream source extraction failing when live embed pages expose direct JWPlayer HLS instead of packed JS only

## Latest Confirmed Fix

The Lulu extractor now searches raw embed HTML for `.m3u8` before falling back to the Dean Edwards p.a.c.k.e.r decoder. This fixes current LuluVid pages that contain a direct JWPlayer `sources: [{ file: "...m3u8..." }]` config and no usable `eval(...)` block.

Key files:
- `PMVDL/PMVDL/Extractors/LuluStreamExtractor.swift`
- `PMVDL/PMVDLTests/DownloadResolutionTests.swift`
- `PMVDL/Resources/LuluStream.md`
- `docs/SESSION_2026_05_04_LULUVID_EXTRACTOR_FIX.md`

Validation:
- Debug build succeeded from `xcodebuild -project PMVDL/PMVDL.xcodeproj -scheme PMVDL -configuration Debug -derivedDataPath /tmp/viddl-run-derived build`.
- Launched `/tmp/viddl-run-derived/Build/Products/Debug/VidDL.app`.
- User confirmed the previously failing LuluVid link now works.

---

# VidDL Playmogo Extraction Fix - Session Summary
**Date:** 2026-04-28
**Project:** VidDL
**Issue:** Playmogo.com video extraction failing

---

# VidDL Generic Frontend and Source Rename Cleanup
**Date:** 2026-04-29
**Project:** VidDL
**Goal:** Present the app as a generic video downloader while keeping existing extraction support and deployed compatibility surfaces intact.

## Product Direction

VidDL is the public brand. The frontend should describe the app as a generic standard video downloader. Source-specific and adult-site support remains available through existing extractors, but should not be advertised in UI text, extension descriptions, changelog/About copy, or user-facing error messages.

## Frontend Cleanup

- Added a display-only source label layer through `VideoSource.displaySiteName` and `SiteDisplayLabels`.
- UI rows render generic labels such as `Video Site`, `Stream Host`, `Hosted Video`, `Direct Stream`, or `Generic Extractor`.
- The real internal `siteName` is preserved for routing, storage, maintenance, and extractor logic.
- `HomeView` result rows use the generic display label.
- Extraction failure messages shown in the UI avoid surfacing provider-specific or adult-domain details.
- Visible app text was moved to `VidDL` or generic video-downloader wording across app UI, app intents, extension copy, changelog/About-style resources, Pro/license text, and user-facing docs.

## Source Rename Cleanup

The source-only rename pass removed stale product/provider names from local source symbols while preserving functionality:

- `PMVDLApp` -> `VidDLApp`
- `PMVScraper` -> `VideoScraper`
- `PMVDLError` -> `VideoExtractorError`
- `PMVHavenExtractor` -> `NativeVideoPageExtractor`
- `AllPornStreamExtractor` -> `ProviderLinkExtractor`
- `PMVHaven` source label -> `NativeVideoPage`
- `AllPornStream` source label -> `ProviderLink`

Renamed files:

- `PMVDL/PMVDL/PMVDLApp.swift` -> `PMVDL/PMVDL/VidDLApp.swift`
- `PMVDL/PMVDL/PMVScraper.swift` -> `PMVDL/PMVDL/VideoScraper.swift`
- `PMVDL/PMVDL/Extractors/PMVHavenExtractor.swift` -> `PMVDL/PMVDL/Extractors/NativeVideoPageExtractor.swift`
- `PMVDL/PMVDL/Extractors/AllPornStreamExtractor.swift` -> `PMVDL/PMVDL/Extractors/ProviderLinkExtractor.swift`
- `pmvdl.py` -> `viddl.py`

The tracked generated file `__pycache__/pmvdl.cpython-313.pyc` was removed.

Local-only temp/cache prefixes were changed from `pmvdl_` to `viddl_` where they were not tied to remote state. Web extraction JavaScript collector globals were likewise moved to `__viddl...` names.

## Compatibility Boundaries

These identifiers are intentionally unchanged and should not be renamed without a separate migration plan:

- `pmvdl://` URL scheme
- `com.pmvdl.app` bundle identity
- CloudKit identifiers and containers such as `PMVDLSettings`, `PMVDLLibrary`, and `iCloud.com.pmvdl.app`
- Stripe worker/env names such as `PMVDL_PRO_PRICE_ID` and `pmvdl-license`
- Stored user remote-path settings may still point at `/Cloud/PMVDL/`; new defaults use `/Cloud/VidDL/`
- Xcode project, target, and product identity under `PMVDL`
- Supported-domain checks such as `pmvhaven.com`

## Validation

Commands and checks completed after cleanup:

- `xcodebuild -project PMVDL/PMVDL.xcodeproj -scheme PMVDL -configuration Debug -derivedDataPath /tmp/viddl-derived-data build`
- Minimal launch smoke of `/tmp/viddl-derived-data/Build/Products/Debug/VidDL.app`
- `python3 viddl.py --help`
- `git diff --check`
- Targeted stale-symbol scan for old source names:
  - `PMVDLApp`
  - `PMVScraper`
  - `PMVDLError`
  - `PMVHavenExtractor`
  - `AllPornStreamExtractor`
  - `PMVHaven`
  - `AllPornStream`
  - `pmvdl_`
  - old visible product/source phrases

The targeted stale-symbol scan was clean. A broad `pmv`/`PMV`/`pmvdl` scan is expected to find only compatibility allowlist items and supported-domain strings.

## Working Tree Notes

Pre-existing unrelated dirty files observed during the cleanup were intentionally left untouched:

- `bfg.jar`
- `PMVDL/Resources/script.js`

## Problem Statement

The app was unable to extract valid dood.video URLs from playmogo.com links. Instead, it was:
1. Returning intermediate CDN URLs (cloudatacdn.com) instead of final dood.video URLs
2. Encountering JavaScript evaluation errors: "A JavaScript exception occurred" (Code: 4)
3. Accepting invalid placeholder URLs like `//i.doodcdn.io/img/no_video_3.svg`
4. Failing to handle Cloudflare turnstile challenges properly

## Root Causes Identified

### 1. JavaScript `'use strict'` Directive
- WKWebView was failing to evaluate JavaScript containing `'use strict'`
- Caused "A JavaScript exception occurred" (Code: 4) errors
- No detailed error message provided by WKWebView

### 2. WebView Deallocation
- WKWebView was created as a local variable in async continuation
- Being garbage collected before JavaScript execution completed
- Caused race conditions and undefined behavior

### 3. No URL Validation
- Any URL containing "dood.video" was accepted
- Placeholder URLs like `no_video_3.svg` passed validation
- Missing check for actual video indicators (`.mp4`, `token=`, `key=`)

### 4. Insufficient Timeout for Cloudflare
- 15-second timeout too short for Cloudflare turnstile challenge
- Page couldn't complete challenge before extraction attempt
- Polling started before player was loaded

### 5. HTML Parsing Returns Invalid URLs
- Direct HTML fetch returns page before Cloudflare blocks it
- But page contains non-video URLs that need filtering
- No fallback when HTML parsing returns invalid results

## Solutions Implemented

### 1. WebViewExtractor.swift - Complete Rewrite

#### Architecture Changes
- **WebViewExtractorTask class**: Retains WKWebView as property throughout async lifecycle
- **Proper memory management**: WebView not deallocated during extraction
- **Delegation pattern**: WKNavigationDelegate methods properly implemented

#### JavaScript Improvements
- **Removed `'use strict'`**: Eliminates WKWebView evaluation failures
- **Individual try-catch blocks**: Each extraction section isolated
  - Prevents one error from stopping entire script
  - Allows multiple strategies to be attempted
- **10+ extraction strategies**:
  1. Video elements (multiple, iterates all)
  2. Source elements within videos
  3. JWPlayer integration
  4. Global variables (videoUrl, mp4, file, src, etc.)
  5. Script tag content parsing
  6. HTML attribute scanning (500 elements)
  7. Page URL fallback
  8. Iframe src detection
  9. Container content (div, section, #player, .player, etc.)
  10. Body text URL matching
  11. Data attributes (data-src, data-url, data-video)

#### Timing & Polling
- **Cloudflare detection**: Checks for `challenges.cloudflare.com` and `turnstile` in URLs
- **Adaptive delays**:
  - 20 seconds after Cloudflare challenge
  - 10 seconds for `/e/` embed pages
  - 5 seconds for regular pages
- **Extended timeout**: 90 seconds for playmogo.com
- **Extended polling**: 60 seconds (up from 30)
- **Retry on JS error**: Continues polling instead of failing immediately

#### URL Validation
- Only accepts URLs containing `dood.video` AND (`.mp4` or `token=` or `key=`)
- Rejects placeholder URLs
- Logs invalid URLs for debugging

#### Error Handling
- Handle `NSURLErrorCancelled` (-999) gracefully during redirects
- Continue polling on navigation failures
- Detailed logging at each step
- `handlePollingExhausted()` for clean fallback logic

### 2. DoodStreamExtractor.swift - Enhanced Strategy

#### HTML-First Approach for Playmogo
1. **Fetch page HTML directly** (bypasses WebView/Cloudflare)
2. **Regex search** for valid dood.video URLs
3. **Standard extraction** (`findVideoUrl`, `findVideoUrlViaPacker`)
4. **WebView fallback** only if HTML parsing fails
5. **URL resolution** for cloudatacdn.com intermediate URLs

#### Multi-Layer Validation (4 Points)
1. **HTML regex**: Must contain dood.video AND (.mp4 or token= or key=)
2. **Standard extraction**: Same validation on found URLs
3. **WebView results**: Validated before accepting
4. **Final check**: Throws error if URL not valid dood.video

#### URL Resolution
- **HEAD request** to follow redirect chain
- **Recursive resolution** for cloudatacdn.com
- **GET fallback** when HEAD fails
- Extracts final dood.video URL from Location header

#### Timeout Configuration
- 90 seconds for playmogo.com
- Allows time for:
  - Cloudflare challenge (30-60s)
  - Redirect chain (5-10s)
  - Video URL generation (10-20s)
  - Polling buffer (10s)

## Technical Details

### Memory Management Pattern
```swift
@MainActor
private class WebViewExtractorTask: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?  // Retained as property
    private var continuation: CheckedContinuation<String, Error>?
    // ... other state
    
    func extract(url: URL, timeout: TimeInterval) async throws -> String {
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            // ... setup
            self.webView = WKWebView(frame: .zero, configuration: configuration)
            self.webView?.load(request)
        }
    }
}
```

### JavaScript Error Isolation
```javascript
// Each section wrapped individually
try {
    var videoElements = document.querySelectorAll("video");
    // ... extraction logic
} catch(e) {}

try {
    var sources = document.querySelectorAll("video source");
    // ... extraction logic
} catch(e) {}
// ... etc
```

### URL Validation Pattern
```swift
if url.contains("dood.video") && 
   (url.contains(".mp4") || url.contains("token=") || url.contains("key=")) {
    // Accept as valid
} else {
    // Reject as invalid/placeholder
}
```

## Testing Results

### Build Verification
- ✅ **Build succeeds** with no errors
- ✅ Only minor warnings (unused variables, etc.)
- ✅ No bundle resource dependencies
- ✅ No regression for other extractors

### Code Coverage
- 4 URL validation points in DoodStreamExtractor
- 1 URL validation point in WebViewExtractor
- 10+ extraction strategies in JavaScript
- 3 fallback layers (HTML → WebView → URL resolution)

## Key Learnings

### WKWebView Behavior
1. `'use strict'` causes evaluation failures in WKWebView
2. Local variables are deallocated during async suspension
3. JavaScript errors don't provide detailed messages
4. Navigation can fail with -999 (cancelled) during redirects
5. Cloudflare challenges load in same WebView context

### URL Validation
1. Not all URLs containing "dood.video" are video URLs
2. Placeholder images use similar domains
3. Must check for video indicators (.mp4, token=, key=)
4. Multiple validation points needed

### Error Handling
1. Isolate JavaScript sections with try-catch
2. Continue polling on errors, don't fail immediately
3. Log everything for debugging
4. Have multiple fallback strategies

### Cloudflare
1. Turnstile challenges block automated access
2. 15 seconds insufficient for challenge completion
3. HTML fetch before challenge can work
4. WebView after challenge requires patience

## Fallback Strategy Hierarchy

```
Playmogo URL
    ↓
1. HTML Parsing (direct fetch)
   ↓
   ├─ Valid dood.video URL? → Return
   ↓
   ├─ Invalid/placeholder URL? → Try next
   ↓
2. Standard Extraction (findVideoUrl)
   ↓
   ├─ Valid dood.video URL? → Return
   ↓
   ├─ No URL found? → Try next
   ↓
3. Packer Decoding (findVideoUrlViaPacker)
   ↓
   ├─ Valid dood.video URL? → Return
   ↓
   ├─ No URL found? → Try next
   ↓
4. WebView Extraction (90s timeout)
   ↓
   ├─ Valid dood.video URL? → Return
   ↓
   ├─ Invalid URL? → Continue polling
   ↓
   ├─ JS error? → Continue polling
   ↓
   └─ Timeout? → Try next
   ↓
5. URL Resolution (cloudatacdn.com)
   ↓
   ├─ Resolves to dood.video? → Return
   ↓
   └─ No resolution? → Fail
   ↓
Result: Valid dood.video URL or Error
```

## Files Modified

- `PMVDL/PMVDL/WebViewExtractor.swift` - Complete rewrite (420 lines)
- `PMVDL/PMVDL/Extractors/DoodStreamExtractor.swift` - Enhanced (759 lines)
- Other files - Minor unrelated changes

## Status

✅ **Build**: Succeeds with no errors  
✅ **WebViewExtractor**: Rewritten with robust error handling  
✅ **DoodStreamExtractor**: HTML-first strategy implemented  
✅ **URL Validation**: Multi-layer validation in place  
✅ **Fallbacks**: Multiple strategies implemented  
⏳ **Testing**: Requires manual testing with playmogo URLs  

## Recommendations

1. **Test with actual playmogo URLs** to verify extraction works
2. **Monitor logs** for which extraction strategy succeeds
3. **Adjust timeouts** if needed based on real-world performance
4. **Consider proxy service** if Cloudflare blocks all automated access
5. **Add metrics** to track which strategies work best

## Conclusion

The extraction system has been completely overhauled with:
- Proper memory management (WebView retained)
- Robust error handling (isolated try-catch, continue on error)
- Strict URL validation (reject placeholders)
- Multiple fallback strategies (HTML → WebView → URL resolution)
- Extended timeouts (90s + 60s polling + 20s Cloudflare delay)

This was the intermediate extraction milestone. The final correction below supersedes the returned-URL target for Playmogo: the app should return a tokenized `cloudatacdn.com` media URL with Playmogo referer headers, not the redirected `dood.video` URL.

---

# Final Playmogo Download Fix - Session Addendum
**Date:** 2026-04-28
**Status:** Implemented and verified

## Correction to Earlier Finding

The final locally downloadable Playmogo URL is not the redirected `dood.video` URL. The redirected URL can include a valid-looking path plus `token` and `expiry`, but the `*.dood.video` host resolves to loopback in this environment (`0.0.0.0` / `127.0.0.1`), so `URLSession` fails with `NSURLErrorDomain Code=-1000` / `bad URL`.

The correct app download URL for Playmogo is the full tokenized `cloudatacdn.com` URL captured from the player:

```text
https://*.cloudatacdn.com/<path>/<file>~<random>?token=<token>&expiry=<timestamp>
```

That URL must be requested with:

```text
Referer: https://playmogo.com/e/<id>
User-Agent: Mozilla/5.0 ... Chrome/125 ...
```

With the Playmogo embed referer, the CDN returns the media directly (`200 OK` for HEAD and `206 Partial Content` for range GET). Without the referer, it redirects to `dood.video`.

## Final Implementation

### DoodStreamExtractor

- Playmogo extraction now prefers WebView first because direct `URLSession` page fetches can be Cloudflare-blocked or incomplete.
- The WebView captures the full tokenized `cloudatacdn.com` media URL generated by the player.
- Playmogo no longer resolves the CDN URL to `dood.video` for the returned source.
- Playmogo returns a direct `VideoSource.Quality` with:
  - `kind: .direct`
  - `url: <full tokenized cloudatacdn URL>`
  - `headers: ["Referer": <playmogo embed URL>, "User-Agent": <browser UA>]`
  - `sourcePageUrl: <playmogo embed URL>`
- Normal DoodStream behavior is preserved: non-Playmogo `cloudatacdn.com` candidates can still resolve to final `dood.video` URLs.

### WebViewExtractor

- Uses a `WKUserContentController` message handler.
- Injects a `WKUserScript` into all frames with `forMainFrameOnly: false`.
- Reports candidates from:
  - DOM and mutation scans
  - `fetch` and `XMLHttpRequest` requests/responses
  - `window.open`
  - `HTMLMediaElement.src`
  - `setAttribute`
  - Video.js/player globals such as `dsplayer.src()` and `currentSource()`
- Reconstructs full media candidates when a `/pass_md5/...` CDN base ending in `~` is combined with Playmogo/Dood's dynamic `makePlay()` suffix.
- Rejects placeholders and obvious assets such as `no_video`, `placeholder`, `favicon`, `.svg`, `.ico`, `.png`, `.jpg`, `.css`, and `.js`.

### Download and Upload Paths

- `DownloadManager.downloadDirect` and `downloadDirectWithDelegate` accept optional request headers and apply them to the `URLRequest`.
- Local direct downloads now pass the selected quality's headers.
- `MegaManager.upload(url:)` accepts optional headers and uses them during the temporary URLSession download before uploading the local file.
- `GDriveManager.upload(url:)` accepts optional headers and uses them during the temporary URLSession download before uploading via rclone.
- Existing direct URLs continue to work because headers default to `nil`.

## Verification

Build:

```sh
xcodebuild -project PMVDL/PMVDL.xcodeproj -scheme PMVDL -configuration Debug -derivedDataPath /tmp/viddl-derived-data build
```

Result:

```text
BUILD SUCCEEDED
```

Manual extraction:

```text
Input: https://playmogo.com/d/j1jj4lltppv6
Output: https://ww297q.cloudatacdn.com/...~...?token=...&expiry=...
Headers: Referer=https://playmogo.com/e/j1jj4lltppv6, User-Agent=Chrome/125-style UA
Kind: direct
```

HTTP verification with the extracted CDN URL and Playmogo referer:

```text
HEAD: 200 OK
Content-Type: video/mp4
Range GET: 206 Partial Content, 1024 bytes
```

## Final Rule of Thumb

For Playmogo:

- Return the tokenized `cloudatacdn.com` media URL.
- Include the Playmogo embed referer and browser user agent.
- Treat `dood.video` redirect targets as diagnostics only.
- Never return bare `dood.video` hosts, bare CDN hosts, placeholders, or asset URLs.

For normal DoodStream domains:

- Keep static extraction first.
- Use WebView fallback when needed.
- Resolve valid CDN intermediates to tokenized `dood.video` URLs when that is the normal direct-download path.

## 2026-08-20 — Current StreamTape resolver and pinned installer

- The persistent Agent now evaluates current StreamTape player assignments instead of selecting intentionally invalid hidden tokens.
- Evaluation is bounded to quoted strings, concatenation, and chained integer-only `.substring(...)`; evaluated assignments outrank static values.
- `/get_video` candidates receive `stream=1` and use HEAD with a one-byte Range fallback. Only public HTTPS `tapecontent.net` MP4 redirects are accepted.
- The original AllPornStream post remains the durable queued source so expiring tokens refresh at execution time.
- Agent commit: `0e16730c29940c1ec547c1edfea72ba1ddac7d4d`; LustreStudio pin commit: `604abf1`.
- Focused tests passed 33/33. Live extraction resolved `STREAMTAPE · Video`; the one-byte media probe returned HTTP 206 and `video/mp4`.
- Verified installer: `LustreStudio-2.2.7-build10-unsigned.dmg`, SHA-256 `5c43314f4fdb0ea07e66f903d302f053c0c738b10216a9d8cddc8ea406855870`.
- Full details: `docs/SESSION_2026_08_20_STREAMTAPE_RESOLUTION_DMG.md`.

## 2026-12-03 — Download speed optimizations: Lulu probe-up, forced range probes, progressive yt-dlp handoff

- Implemented the pending download-speed plan across the Agent and app. Agent commits `f4f1512` and `fa2349a`; app commits `9af88ff` and `5be1fe3`.
- LuluStream HLS now starts at one worker and probes a second after three successful segments. Any 429/403 permanently cancels the probe and drops back to one worker. `AdaptiveConcurrencyController` gained a one-shot `maxLimit`/`probeUpAfterSegments` mode; rate-limit signals set `didReduce` even when the limit is already at the floor so a pending probe cannot fire afterward.
- The range scheduler now probes `bytes=0-1023` even when `Accept-Ranges` is absent, logs the header/status/`Content-Range`, and uses larger chunks for files above 2 GiB and 8 GiB.
- New Agent config keys: `hls.luluProbeUpEnabled` (true), `hls.luluMaxWorkers` (2), `hls.segmentWorkers` (0), `hls.vidaraURLSessionEnabled` (false), `hls.pmvhavenURLSessionEnabled` (false), `download.ytDlpFragments` (8). `download.maxConnectionsPerHost` now defaults to 16.
- Generic yt-dlp materialization uses the configured fragment concurrency and `--continue`; `lustre bench --ranges N` measures real range fan-out.
- The app resolves a deferred yt-dlp quality to one progressive HTTPS URL at queue time (45 s cap) and hands it to the Agent as an assisted `.direct` resolution. `+` selectors, manifests, and non-PornHub sources for the PornHub provider are rejected; failures keep the existing yt-dlp fallback.
- Vidara/PMVHaven URLSession routing ships default-off pending live A/B; ffmpeg remains the fallback.
- Verification: Agent targeted suites 70/70; app progressive-handoff tests 4/4; debug and release builds passed. The full Agent suite still hangs in the pre-existing `PornHubAuthTests.testHelperOutputCapAndTimeoutTerminateChild`; the app full suite has 12 pre-existing shared-state failures.
- Deployed `LustreStudio 2.2.8 (build 19)` to `/Applications`; Agent Runtime 19 is running.
- Full details: `docs/SESSION_2026_12_03_DOWNLOAD_SPEED_OPTIMIZATIONS.md`.

## 2026-12-03 — Extraction pane: stable close button, checkboxes, removal after queue, copy-all URLs

- Fixed the extraction pane close `x` briefly disappearing when a download was added to the active queue. `AppModalOverlay` now renders close and copy-all controls as siblings of the modal surface with explicit z-ordering, so pane re-renders cannot remove or cover them.
- Added `ClipboardManager.copyAll(_:)` (trim, dedupe, one URL per line) and wired a copy-all control into every URL-bearing `AppModalOverlay`: extraction results, active/queued/completed download modals, library detail, browser verification, download diagnostics, and the feed link-extraction window.
- The extraction footer also has a labelled **Copy All URLs** button.
- Added per-video checkboxes, **Select All/Clear**, and **Download Selected (N)** / **Queue Selected** actions. Successfully submitted checked rows are removed from the extraction pane; failed submissions remain visible for retry.
- Added `ExtractionURLSupport` for media/source URL collection and 3 focused tests. App Debug build and tests passed.
- Deployed `LustreStudio 2.2.9 (build 20)` to `/Applications`.
- Details: `docs/SESSION_2026_12_03_EXTRACTION_PANE_SELECTION_COPY.md`.

## 2026-12-03 — PornHub browser feed: one downloaded badge, thumbnail only

- The green "already downloaded" checkmark was appearing twice: on the thumbnail and beside the title.
- Root cause: the badge script used a generic `div` fallback in `anchor.closest(...)`, so a title anchor could resolve to a small title-area container and receive its own badge.
- Fixed the card selector to known card roots only (`li`, `.pcVideoListItem`, `.videoBox`, `.videoUList`, `[data-video-vkey]`, `[data-video-id]`, `article`, `section`, `.phimage`), appended the badge to the actual thumbnail container/anchor, deduplicated by viewkey/URL, and removed stale badges at script injection.
- Deployed `LustreStudio 2.2.10 (build 21)` to `/Applications`.
- Details: `docs/SESSION_2026_12_03_PORNHUB_BROWSER_BADGE.md`.

### Follow-up — badge visibility across feed sites (2026-12-03)

- The first badge fix stopped the duplicate title badge but also hid badges on some cards because the card-root selector was too PornHub-specific.
- Replaced it with a generic resolution: climb from the matching anchor to the nearest known card root or the first ancestor containing a real visual, then attach the badge to the thumbnail container. This keeps badges visible on AllPornStream, HQPorner, and Eporner while still preventing title badges.
- Deployed `LustreStudio 2.2.11 (build 22)` to `/Applications`.

### Follow-up — badge moves to thumbnail top-left (2026-12-03)

- AllPornStream thumbnails already use a top-right screenshot icon, so the green downloaded badge was moved to the thumbnail's top-left corner.
- The badge still appears only on thumbnails, never beside titles.
- Deployed `LustreStudio 2.2.12 (build 23)` to `/Applications`.
