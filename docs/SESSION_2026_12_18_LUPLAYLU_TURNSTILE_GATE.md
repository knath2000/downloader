# 2026-12-18 — LuluStream host rotation (`luplaylu.com`) and DoodStream Turnstile player gate

## Symptom

Pasting these provider links into Home returned `Source failed • stage: page extraction` even
though the pages play in a normal browser:

```
https://luplaylu.com/d/zw3rwyfrbluv
https://luplaylu.com/d/yidf7vbd8spt
https://my3cloud.com/d/yv5ojss2g627
```

The links came from the Rentry feed (`rentry.co/Allsex24`, 11 `luplaylu.com` rows and 223
`my3cloud.com` rows at the time of writing).

## Root causes

### 1. LuluStream rotated its canonical host to `luplaylu.com`

Live redirect checks:

| Request | Response |
| --- | --- |
| `https://lulustream.com/d/<code>` | `301` → `https://lplaygo.com/d/<code>` |
| `https://lplaygo.com/d/<code>` | `301` → `https://luplaylu.com/d/<code>` |
| `https://lplaygo.com/e/<code>` | `301` → `https://luplaylu.com/e/<code>` |
| `https://luluvido.com/d/<code>` | `200` (serves the wrapper/player directly) |

`LuluStreamExtractor.supportedDomains` did not contain `luplaylu.com`, and
`ProviderLinkExtractor.isResolvableProviderURL` did not either. `ScraperEngine.findExtractor`
therefore returned `nil` (or the provider was skipped), which surfaces as a generic
"Source failed" with no extractor attached.

The two issue codes also resolve through the family mirrors: `luluvido.com/d/zw3rwyfrbluv` and
`luluvido.com/d/yidf7vbd8spt` return the same wrapped JWPlayer config (`tnmr.org` HLS, same
titles), which confirms the file-code space is shared across the family.

### 2. `my3cloud.com` now gates its player behind Cloudflare Turnstile

The live `/e/<code>` HTML is a DoodStream player shell with no `/pass_md5/` request:

```html
<script src="//challenges.cloudflare.com/turnstile/v0/api.js" async defer></script>
<div class="video-js vjs-big-play-centered" id="video_player">
  <button class="vjs-big-play-button captcha_l" type="button"></button>
  <div class="captcha-player"><div id="turnstile-container"></div></div>
</div>
<script>
  $(".captcha_l").click(function () {
    turnstile.render("#turnstile-container", {
      sitekey: "0x4AAAAAACFq32tMjwLTJaKk",
      callback: function (response) {
        $.get("/dood?op=validate&gc_response=" + response, function () {
          location.reload();
        });
      }
    });
  });
</script>
```

In a browser the visitor clicks play, Turnstile clears silently (managed mode), the page reloads
and *then* contains the player config with `/pass_md5/...`. The app's static parser found no
`pass_md5`, and `WebViewExtractor` never clicked play — so the WebView fallback also found no
media URL and the extraction failed. Worse, the page contains the word "turnstile", so
`pageLooksLikeCloudflareChallenge` classified it as an unpassable Cloudflare interstitial.

`my3cloud.com` is otherwise unchanged: the signed `cloudatacdn.com` delivery and the
`/d/` → `/e/` → `/pass_md5/` flow still match the existing cloud-CDN resolver.

## Changes

### LuluStream (`PMVDL/PMVDL/Extractors/LuluStreamExtractor.swift`)

- Added `luplaylu.com` to `supportedDomains` and `pageDomains`.
- Split the fallback order into `fallbackPageDomains`, led by `luluvido.com` (the only current
  host that serves the wrapper/player directly instead of 301ing to another host).
- `pageHosts(for:)` keeps the URL's own host first, then tries the direct-serving mirror and the
  rest of the family with the same file code.
- `refreshHlsUrl` now retries sibling page hosts when the stored page URL is dead/redirecting,
  and uses the page's own origin as `Referer` instead of the retired `https://luluvid.com`.
- DEBUG helper `pageHostsForTesting`.

### DoodStream (`PMVDL/PMVDL/Extractors/DoodStreamExtractor.swift`)

- New `hasTurnstilePlayerGate(_:)` detects the gated player shape
  (`turnstile`/`gc_response` plus a DoodStream player container).
- When a gate is detected the WebView fallback is told to activate the gate
  (`activatePlayerGate: true`) and gets a longer timeout.
- The WebView fallback now loads `/e/<code>` directly (`equivalentEmbedPlayerURL`) so the gate
  click happens in the top frame instead of inside the `/d/` wrapper's iframe.
- The verification pane now opens on the embed URL, too.

### WebView (`PMVDL/PMVDL/WebViewExtractor.swift`)

- `extractVideoUrl(..., activatePlayerGate:)`: after load, clicks `.captcha_l` /
  `.vjs-big-play-button` once per document so the Turnstile widget renders and the player fires
  its `/pass_md5/` request. Clicked again after the challenge reload.
- `pageHasPlayerGate(_:)` separates a provider's own Turnstile player from a real Cloudflare
  interstitial; player pages are no longer treated as "Just a moment" blocks, but a gate that
  never clears still raises `WebViewError.cloudflareChallenge` so the interactive verification
  pane is offered.
- Turnstile gate pages poll after 4s instead of 20s.

### Fetch/feed plumbing

- `FeedProviderHosts` now includes `luplaylu.com` (feed context menu, rentry mapping).
- `ProviderLinkExtractor.isResolvableProviderURL` recognizes `luplaylu.com` (AllPornStream
  provider lists).
- `LustreAgentProvider.identifier` maps `luplaylu` to `luluStream`, so the app's resolved HLS
  variant is handed to the Agent instead of letting it fall back to yt-dlp.
- `HLSDownloader` identifies LuluStream sources through the extractor's host list (the old
  `contains("lulu")` check missed `luplaylu`).
- Provider tint helper recognizes `luplaylu`.

## Verification

- Live redirect matrix and page shapes above were checked against the live hosts.
- The live `luplaylu`/`luluvido` packed player decodes to
  `https://0pukd9a3ay5y.tnmr.org/hls2/03/04948/zw3rwyfrbluv_h/master.m3u8?...`.
- Live extraction check (temporary XCTest, since direct `luplaylu.com` is blocked here): calling
  `LuluStreamExtractor.extract` on the exact failing link
  `https://luplaylu.com/d/zw3rwyfrbluv` fell back through `luluvido.com` and returned the
  `720p https://…tnmr.org/…/index-v1-a1.m3u8?...` variant in ~2.3 s.
- `xcodebuild` Debug build: **BUILD SUCCEEDED**.
- Targeted tests: `LuluStreamExtractorTests`, `LustreAgentLuluStreamTests`,
  `ProviderExtractorTests`, `DoodStreamExtractorTests` — all passed.
  - New coverage: live packed-player shape with leading empty dictionary slots, `luplaylu.com`
    support/host order, Turnstile gate detection, `/d/` → `/e/` WebView URL.
- Full suite: 292 tests, 12 failures — all pre-existing and unrelated (queue status expectations,
  Seedbox resume strategy, watchlist navigation, library timeline, favorites). No extractor,
  feed-host, or download-resolution regressions.

## Network note (observed on this Mac)

From this machine `luplaylu.com` and `my3cloud.com` are currently blocked by the network's
content filter (Spectrum/CUJO):

- `http://my3cloud.com/` → `302 https://block.charter-prod.hosted.cujo.io/warn.html?...`
- TLS ClientHello with SNI `my3cloud.com`/`luplaylu.com` → `tlsv1 alert protocol version`

`luplaylu.com` publishes an ECH configuration (`cloudflare-ech.com`) while `my3cloud.com` does
not, which explains why an ECH-capable browser can still render the LuluStream page while
`curl`/`URLSession` cannot. Safari's playback may have been tested on another network/device (or
before the filter updated) — `nscurl` (CFNetwork, the app's stack) fails too.

The LuluStream fix is resilient on a filtered network because the extractor falls back to
`luluvido.com`. `my3cloud.com` has no mirror, so the app cannot fetch it while the filter is
active; disable the filter (Spectrum app → Security Shield / parental controls) for that host.

## Lessons

- Provider host rotation is the recurring failure mode for both families. A hard-coded host list
  needs a direct-serving mirror in its fallback order, not just "the canonical host" (which may
  301 into an unreachable one).
- Substring checks (`contains("lulu")`) silently miss later aliases. Route through
  `LuluStreamExtractor.supports` instead.
- Provider player Turnstile widgets are not Cloudflare interstitials. Detect the player shell
  before classifying the page as a challenge, and click play in the WebView so managed challenges
  can clear themselves.
- The interactive verification pane shares `WKWebsiteDataStore.default()` with
  `WebViewExtractor`, so solving the gate once makes the retry work even though `URLSession`
  never sees the cookie.
