# Session 2026-11-20 — StreamCash and lplaygo extractors

> **Correction (2026-12-01):** the lplaygo section below is **wrong**. `lplaygo.com` is a
> **LuluStream** host (its `/d/<code>` page embeds `https://lplaygo.com/e/<code>` and decodes to a
> `*.tnmr.org` HLS master; `lulustream.com/d/<code>` now 301-redirects to `lplaygo.com`). It was
> originally added to `DoodStreamExtractor` because the host was network-blocked and could not be
> probed. It now routes through `LuluStreamExtractor`. See
> `docs/SESSION_2026_12_01_LPLAYGO_LULUSTREAM_MISROUTE_FIX.md`.

## Summary

Follow-up to the OnlyFan420/rentry right-click-menu fix. The menu already recognized the page's
providers, but `lplaygo.com` and `streamcash.to` had no extractor, so "Extract download links"
failed for them. This adds both.

## streamcash.to — new `StreamCashExtractor`

`PMVDL/PMVDL/Extractors/StreamCashExtractor.swift` (registered in `ScraperEngine` after
`DoodStreamExtractor`).

The watch page embeds a base64 player config in `window.__PCr`. Decoding it yields JSON whose
`src` is an HLS playlist on `cdn.streamcash.to`:

```json
{"vid":"--y54CCaiy","src":"https://cdn.streamcash.to/videos/--y54CCaiy/index.m3u8","typ":"application/x-mpegURL", ...}
```

The extractor:

1. Fetches the watch page.
2. Extracts `__PCr` / `window.__PCr`, base64-decodes it (standard or URL-safe), and reads `src`.
3. If `src` is an `.m3u8`, parses `#EXT-X-STREAM-INF` variants (falling back to the media
   playlist itself when there are no variants — which is what streamcash serves today); otherwise
   returns the URL as a direct quality.
4. Attaches `Referer` + `User-Agent` headers (the CDN works without a referer, but this keeps
   downloads consistent with the other extractors).

Verified live with the exact Swift code paths: page `HTTP 200`, config decoded, `src` =
`.../index.m3u8`, playlist `HTTP 200`, title `Sweet Vickie Sharing BBC Cumload With Step Sister`,
poster `/uploads/thumbnails/--y54CCaiy.jpg`.

## lplaygo.com — DoodStream/Playmogo-family host

lplaygo uses the same `/d/<code>` shape as Playmogo/DoodStream and appears alongside playmogo
links on OnlyFan420, but its file codes are **not** shared with playmogo (verified: 0 overlap
between the 82 lplaygo codes and 446 playmogo codes on the page). So it must be fetched directly
rather than canonicalized to `playmogo.com`.

Changes in `PMVDL/PMVDL/Extractors/DoodStreamExtractor.swift`:

- `isPlaymogoHost` now includes `lplaygo.com` → it uses the Playmogo extraction path (pass_md5 +
  WebView fallback + Dood CDN fallbacks) and is not canonicalized.
- Added `isDirectDoodHost` (lplaygo) used to skip canonicalization in `alternatePlaymogoURL` and to
  accept either Dood CDN (`dood.video` or `cloudatacdn.com`) in the final validation, since the
  exact CDN could not be probed.

## Tests

`PMVDL/PMVDLTests/ProviderExtractorTests.swift` (registered in the test target):

- StreamCash: player-config decoding (both `__PCr='...'` and `window.__PCr='...'`), host support,
  and resolution labels.
- DoodStream: `lplaygo.com` is supported and is **not** canonicalized; `dood.wf` still canonicalizes
  to `playmogo.com`.

`xcodebuild test -only-testing:VidDLTests/ProviderExtractorTests` → **6 tests, 0 failures**.

## Caveat: lplaygo is network-blocked on this machine

`lplaygo.com` is intercepted by the local network filter (Cujo/Charter): plain HTTP 302s to
`block.charter-prod.hosted.cujo.io/warn.html` and TLS fails with `WRONG_VERSION_NUMBER`, so it
could not be probed from curl/Python/URLSession here. The extractor is correct for the DoodStream
family and will work when the network allows it (the in-app browser works via a different
resolver/DoH). StreamCash is reachable and verified.

## Files

- `PMVDL/PMVDL/Extractors/StreamCashExtractor.swift` (new)
- `PMVDL/PMVDL/Extractors/DoodStreamExtractor.swift`
- `PMVDL/PMVDL/ScraperEngine.swift`
- `PMVDL/PMVDL.xcodeproj/project.pbxproj`
- `PMVDL/PMVDLTests/ProviderExtractorTests.swift` (new)
