# Session 2026-12-07 — PornHub downloaded badges for every existing library item

## Problem

The PornHub browser feed still did not paint the green downloaded check on video
thumbnails, including videos that were already in the library. The check was
missing for essentially all cards on a freshly loaded feed page.

## Root causes

Two independent issues combined:

1. **The badge was appended to an `<img>` element.** Current PornHub markup puts
   a bare `thumb` class directly on the thumbnail image, e.g.
   `class="js-pop js-videoThumb thumb js-videoPreview"`. `findThumbHost` called
   `image.closest(thumbSelector + ', picture, a')`, and because the image itself
   matched `[class*="thumb"]`, the image was returned as the host. The badge was
   then appended as a child of the replaced `<img>` element. It existed in the
   DOM but was never painted.
2. **Badges were not reinjected after navigation.** `updateDownloadedIndicators`
   skipped reinjection when the library payload had not changed. The first
   injection usually ran against the previous/blank document, so a normal feed
   page load (or moving between feed pages) never received a badge pass.

The old build did add `.viddl-downloaded-badge` nodes to the page, which made
the DOM look correct in debugging while the checks stayed invisible on screen.

## Fix

- `findThumbHost` now walks up from the thumbnail image and only returns a
  renderable container (anchor, thumbnail wrapper, card, etc.). It explicitly
  rejects `img`, `picture`, `video`, and `source` as badge hosts.
- The downloaded-badge script is installed as an `atDocumentEnd` user script so
  every document gets decorated automatically.
- `didFinish` forces a badge reinjection instead of relying only on the payload
  deduplication cache. Library changes still inject immediately through
  `updateNSView`.
- PornHub viewkey extraction now tolerates legacy rows with surrounding
  whitespace, HTML-escaped `&amp;` query strings, and URL strings that
  `URLComponents` rejects, while still requiring the URL host to be PornHub.
- No migration is needed: existing `LibraryItem.url` values already contain the
  PornHub `viewkey`, so the fixed index decorates already-downloaded videos on
  the next feed load.

## Verification

- Replayed the real PornHub card markup in a `WKWebView` harness. Before the
  fix, badges were appended to `<img>` elements. After the fix, all decorated
  cards use anchors/wrappers; visible badges measured `22×22` over the
  thumbnail, and the page produced one badge per video viewkey.
- Debug build succeeded.
- `PornHubBrowserTests` passed (25 tests), including a regression check that the
  generated script refuses replaced-element hosts.
- Targeted `DownloadedFeedIndex` tests passed, including escaped/whitespace
  legacy URL matching and the foreign-host guard.
- `FeedFavoritesTests.testFeedFavoritesStoreRemoveDeletesAddedFavorite` remains a
  pre-existing shared-state failure unrelated to this change.
