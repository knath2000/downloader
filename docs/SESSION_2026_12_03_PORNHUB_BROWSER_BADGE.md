# Session 2026-12-03 — PornHub browser feed downloaded badge

## Problem

Extracted/downloaded videos showed the green LustreStudio checkmark twice in the PornHub browser
feed: once on the video thumbnail and once beside the video title.

## Cause

The `downloadedIndicatorScript` in `PornHubBrowserView.swift` located a card with:

```js
anchor.closest("li, .pcVideoListItem, .videoBox, .videoUList, .phimage, article, section, div")
```

Because the selector ended in a generic `div`, a title link could resolve to a small title-area
`div` instead of the card containing the thumbnail. The script then appended another badge to that
title container. Multiple matching anchors (thumbnail link and title link) could therefore produce
two badges for the same video.

## Fix

- Removed the generic `div` fallback from the badge card selector.
- Added explicit card roots: `li`, `.pcVideoListItem`, `.videoBox`, `.videoUList`,
  `[data-video-vkey]`, `[data-video-id]`, `article`, `section`, `.phimage`.
- Resolve the actual thumbnail image and append the badge to its closest thumbnail container /
  anchor, not to a title node.
- Deduplicate by viewkey/normalized URL within each decoration pass, and skip anchors that only
  resolve to a title node until a thumbnail-bearing anchor is found.
- Remove badges from the older script at injection time so a stale title-area badge cannot survive
  an app update.

## Verification

- App Debug build passed.
- Deployed `LustreStudio 2.2.10 (build 21)` to `/Applications`.
- Manual check: reload the PornHub feed and confirm the green badge appears only in the thumbnail's
  top-right corner, never beside the title.
