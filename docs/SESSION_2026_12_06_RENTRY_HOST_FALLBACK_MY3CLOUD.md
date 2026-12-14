# 2026-12-06 — Rentry provider-host drift, structural fallback, and my3cloud downloads

## Symptom

On the OnlyFan420 browser feed, only the first rows showed the LustreStudio right-click menu;
scrolling further down fell back to WebKit's native Safari context menu. The same happened after
navigating the feed browser to `https://rentry.co/Allsex24`.

## Root cause

`FeedProviderHosts` (`PMVDL/PMVDL/Feed/PornHubBrowserView.swift`) is a hard-coded allow-list shared
by the injected context-menu JavaScript, `FeedBrowserSite.rentry.allows`, the browser feed mapper,
and `RentryFeedScraper`. Hosts that are not in it never reach `event.preventDefault()`, and the
Swift side would also reject their URLs.

The live pages had drifted again:

| Page | Host | Links | Previously recognized |
| --- | --- | ---: | --- |
| OnlyFan420 | `my3cloud.com` | 84 | **no** |
| Allsex24 | `my3cloud.com` | 46 | **no** |
| Allsex24 | `lulust.com` | 7 | **no** |
| Allsex24 | `playmate.to` | 3 | **no** |
| Allsex24 | `playmogo.com` | 780 | yes |
| Both | `clenchinfer.com`, `nedflirtingnursery.com` | ads | correctly excluded |

The row order explains the "first few work" report: OnlyFan420 starts with rows of
`lplaygo.com`/`vidara.so` (recognized) and then switches to blocks of `my3cloud.com`/`streamcash.to`.
Allsex24 starts with a large `my3cloud.com` block and later switches to `playmogo.com`.

Every video row on these pages wraps its thumbnail in an `<img>`; ad rows are text-only. That
structure is now used as a fallback so a future provider host does not silently lose the menu.

## Changes

### Feed browser (`PMVDL/PMVDL/Feed/PornHubBrowserView.swift`)

- Added `my3cloud.com`, `lulust.com`, and `playmate.to` to `FeedProviderHosts`.
- Added a rentry structural fallback:
  - The context-menu script treats an external anchor inside `.entry-text` that contains an
    `<img>` as a video link even when its host is unknown.
  - The posted message carries `structural: 1`; the coordinator lets that context through
    `viddlContext` and maps it with `allowStructuralRentry`.
  - `PornHubBrowserFeedMapper.item/preferredItem/feedItemForSite` accept a structural rentry URL
    from an unknown host and derive a stable `rentry-browser-<host>:<last-path-component>` ID.
  - Only rentry is relaxed; other feed sites keep their strict host checks. The fallback is
    restricted to `.entry-text` so site chrome links with images are not picked up.
- Structural state resets on every new navigation.

### DoodStream extractor (`PMVDL/PMVDL/Extractors/DoodStreamExtractor.swift`)

- `my3cloud.com` is now supported by `DoodStreamExtractor`.
- `my3cloud` is excluded from Playmogo canonicalization; its file codes are not valid on
  `playmogo.com`.
- `my3cloud` uses the same static `/pass_md5/` -> `cloudatacdn.com` resolver as Playmogo, producing
  a `.direct` quality with `Referer` + Chrome `User-Agent` headers.
- `my3cloud` keeps the signed `cloudatacdn.com` URL instead of trying the normal DoodStream
  `dood.video` redirect path.
- The `/pass_md5/` patterns now take priority over the generic `$.get()` pattern. On `my3cloud` the
  first `$.get()` call is `/push_open/...`, which previously made the static resolver miss.
- Titles ending in ` - DoodStream` are cleaned.

### LuluStream extractor (`PMVDL/PMVDL/Extractors/LuluStreamExtractor.swift`)

- Added `lulust.com` as a supported alias. It is not a page-fetch host because its DNS no longer
  resolves; the extractor falls back to `lplaygo.com`/`lulustream.com` with the same file code.
  Verified live with `lulust.com/coz3u70kqjzn` resolving through `lplaygo.com`.

### Fast download handoff (`PMVDL/PMVDL/AgentIntegration.swift`)

- Added `LustreAgentAssistedResolution.cloudCdnMirrorResolved(...)` for DoodStream clones the Agent
  does not know. It hands the signed `cloudatacdn.com` URL and headers to the Agent so the job uses
  the existing `ParallelRangeDownloader` instead of failing to resolve the page host.
- Wired into `DownloadJobRunner.enqueueAgent` and the browser "Download links" panel.
- No Agent code change was needed. Local Agent config already has
  `downloadParallelRangeEnabled=true` and `downloadMaxStreamsPerJob=4`; the range scheduler uses
  dynamic 8 MB chunks with a range probe and slow-connection recycling.

## Verification

- Live page inspection: OnlyFan420 and Allsex24 host distribution and row order.
- Verified `my3cloud` `/d/` -> `/e/` -> `/pass_md5/` returns a `cloudatacdn.com` base, and the built
  `base + random10 + ?token=...&expiry=...` URL responds `200 video/mp4`,
  `Accept-Ranges: bytes`, and `206` for `Range: bytes=0-1023`.
- `xcodebuild` Debug build: **BUILD SUCCEEDED**.
- Targeted tests: **47 passed, 0 failures**
  - `ProviderExtractorTests`
  - `DoodStreamExtractorTests`
  - `PornHubBrowserTests`
- Generated the three injected scripts and validated each with `node --check`.

## Packaging and deployment

- `scripts/build-dmg.sh` produced `LustreStudio-2.2.12-build23-unsigned.dmg` (Debug, arm64).
- The embedded Agent runtime was built from the pinned `pmvhavencli` revision
  `c657e146f841e277c2e36fb5d7b124570b00fa00` (checkout clean and exactly at the pin).
- `/Applications/LustreStudio.app` was replaced with the new build; the previous app was backed up
  to `/tmp/LustreStudio.app.backup-20261206-200056`.
- Runtime `23` was already running under launchd, and its binary hash matched both the freshly
  built app bundle and the installed bundle:
  `7ba55955164162bdbea5064fd09b8c8d54a40ac77a647ca72da438d9d9ebe8a5`.
  No runtime swap or LaunchAgent restart was required.
- Health after launch: `status=ok`, `databaseReady=true`, `activeJobs=0`, `runtimeVersion=23`.
- The installed debug dylib was checked for the new `my3cloud.com`, `lulust.com`, and
  `Static DoodStream cloud resolver` strings.

## Lessons

- This is the second documented Rentry provider-host drift incident (`2026-11-20` was the first).
  Any hard-coded provider list will eventually miss a host; the structural `<img>` fallback is now
  the durable guard for the context menu and feed mapping.
- Menu detection is not enough: new hosts also need extractor routing. `my3cloud` is a DoodStream
  clone and shares Playmogo's `/pass_md5/` -> `cloudatacdn.com` flow, but its file codes do not
  exist on `playmogo.com`, so it must not be canonicalized there.
- Provider pages can issue unrelated `$.get()` calls before the player request. Generic AJAX
  patterns must rank below provider-specific `/pass_md5/` patterns.
- The Agent's runtime install is keyed by `CFBundleVersion`. Shipping a new app build with the same
  bundle version does not refresh `Runtime/<version>`; verify the running/bundled hashes. Bump the
  build number if the Agent source changes.
- A dead alias (`lulust.com`) can still be supported when the file code resolves through the
  family's live hosts (`lplaygo.com`/`lulustream.com`).

## Known gaps

- `playmate.to` is recognized by the feed/menu but has no native extractor. The host currently
  returns Cloudflare `525` and is a SPA, so it falls back to yt-dlp for now.
- Structural rentry detection is best effort: an image-bearing external link inside `.entry-text`
  would be treated as a video. No such ad rows exist on the current pages.
- Signed `cloudatacdn.com` URLs expire; long-paused my3cloud jobs may need re-extraction. The page
  URL remains the durable source.
