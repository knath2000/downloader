# Session 2026-11-20 — OnlyFan420/Rentry feed right-click menu provider hosts

> **Follow-up (2026-12-06):** the same allow-list drifted again with `my3cloud.com`, `lulust.com`,
> and `playmate.to`. That session added the hosts plus a structural `<img>`-based Rentry fallback
> so the context menu no longer depends solely on the host list. See
> `docs/SESSION_2026_12_06_RENTRY_HOST_FALLBACK_MY3CLOUD.md`.

## Summary

On the browser feed for the OnlyFan420 site (`https://rentry.co/OnlyFan420`), only the first few
videos showed the LustreStudio custom right-click menu. The rest fell through to WebKit's default
context menu. Cause: the provider host allow-list was hard-coded and short, and the page now links
providers that were not in it.

## Diagnosis

The context-menu script only calls `event.preventDefault()` (and posts `viddlContext`) when it
recognizes the right-clicked link as a video URL. On rentry pages it does this through a hard-coded
host check. The page's providers are:

| Host | Links | Previously recognized |
| --- | ---: | --- |
| `playmogo.com` | 446 | yes |
| `vidara.so` | 335 | yes |
| `luluvido.com` | 179 | **no** |
| `lplaygo.com` | 84 | **no** |
| `luluvid.com` | 76 | yes |
| `streamcash.to` | 49 | **no** |
| `clenchinfer.com` | 1 | ad, not a video |

The first rows of the page happen to use `vidara.so`/`playmogo.com` (recognized), which is why the
first handful worked; everything after the first run of unrecognized providers showed the default
menu. The list was also duplicated in five places, so it had drifted.

## Fix

Single source of truth `FeedProviderHosts` (in `PMVDL/PMVDL/Feed/PornHubBrowserView.swift`) listing
the LuluStream, DoodStream/Playmogo, Vidara, and aggregator provider hosts plus their rotating
aliases, with helpers for Swift matching and for injecting the list into the JavaScript:

- `PMVDL/PMVDL/Feed/PornHubBrowserView.swift`
  - Added `FeedProviderHosts` (`all`, `matches(_:)`, `javascriptArray`, `javascriptAnchorSelector`).
  - `FeedBrowserSite.allows` (rentry), `FeedBrowserContextResolver.isVideoURL`, and
    `PornHubBrowserFeedMapper.rentryProviderID` now use `FeedProviderHosts.matches(_:)`; removed the
    three duplicated `rentryProviderHosts` sets.
  - `videoDetectionScript`, `downloadedIndicatorScript`, and `contextMenuScript` now interpolate the
    shared host list instead of hard-coding it.
- `PMVDL/PMVDL/Feed/RentryFeedScraper.swift`
  - Removed its local `videoHosts` set and uses `FeedProviderHosts.matches(_:)`.
- `PMVDL/PMVDL/Extractors/LuluStreamExtractor.swift`
  - Added `luluvido.com` to `supportedDomains` (the current LuluStream alias on the page; the
    extractor is host-agnostic and rebuilds the embed URL from the file code).

## Verification

- Full-module `swiftc -typecheck` clean; `xcodebuild` Debug **SUCCEEDED**.
- Confirmed every provider host on the live page matches `FeedProviderHosts` and the ad host
  (`clenchinfer.com`) does not.
- Generated the interpolated JavaScript fragments and validated them with `node --check`.

## Known gaps

- Resolved in `docs/SESSION_2026_11_20_STREAMCASH_LPLAYGO_EXTRACTORS.md`: `lplaygo.com` and
  `streamcash.to` now have extractors (a new `StreamCashExtractor` and `lplaygo.com` as a direct
  DoodStream/Playmogo-family host), so "Extract download links" works for them.
