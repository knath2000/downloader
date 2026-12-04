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
- Badge resolution now walks up from the matching anchor to the nearest known card root or the first
  ancestor that actually contains a visual (`img`, `picture`, `video`, or inline background image).
  This keeps title links attached to the same card as their thumbnail without badging title-only
  wrappers.
- The badge is appended to the actual thumbnail container/anchor (`img` → closest thumb class,
  `picture`, or link), not to a title node.
- Deduplicates by PornHub viewkey / normalized URL within each decoration pass and checks the
  thumbnail host before adding another badge.
- Removes badges from the older script at injection time so a stale title-area badge cannot survive
  an app update.
- The fallback works across the other browser feed sites (AllPornStream, HQPorner, Eporner) because
  it no longer depends on a site-specific card class.

## Verification

- The badge is positioned at the thumbnail top-left so it does not overlap provider-owned top-right controls (e.g. AllPornStream screenshot icons).
- App Debug build passed.
- Deployed `LustreStudio 2.2.12 (build 23)` to `/Applications`.
- Manual check: reload each feed site and confirm the green badge appears only in the thumbnail's
  top-left corner, never beside the title and never over the provider's top-right screenshot icon.
