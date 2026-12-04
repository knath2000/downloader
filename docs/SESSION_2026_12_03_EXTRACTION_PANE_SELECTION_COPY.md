# Session 2026-12-03 — Extraction pane selection, removal, and copy-all

## Problems reported

- Clicking Download for an extracted link briefly removed the pane's top-right close button while
  the job was being added to the active queue.
- Link-bearing panes did not consistently offer a "Copy All URLs" action.
- The extraction pane had no per-video checkbox selection, and queued rows stayed in the pane.

## Changes

### Stable modal chrome

- `AppModalOverlay` now renders the close button and the optional copy-all button as siblings of the
  modal surface, not as an overlay attached to the re-rendering pane content. The chrome has an
  explicit `zIndex`, so content updates cannot remove or cover it.
- The modal content reserves extra trailing space when copy-all is available, preventing the
  chrome from overlapping pane controls.
- Result: the close `x` stays visible for the entire download/queue transition.

### Copy all URLs

- Added `ClipboardManager.copyAll(_:)`, which trims, deduplicates, and copies one URL per line and
  returns the count copied.
- Added a reusable top-right copy-all icon to every `AppModalOverlay` that provides URLs, plus a
  labelled "Copy All URLs" button in the extraction footer.
- Panes covered:
  - Extraction results (media quality URLs + source page URLs)
  - Active, queued, and completed download modals
  - Library detail modal
  - Browser-verification modal
  - Download diagnostics sheet
  - Feed link-extraction window

### Extraction selection and removal

- Added a checkbox to every successful extraction row.
- Added `Select All` / `Clear` selection controls.
- Added `Download Selected (N)` and `Queue Selected` actions. They use the existing batch resolver
  and target picker.
- After a checked item is successfully handed to the queue/download runner, its extraction slot is
  removed from the pane and the remaining results are re-projected. Failed submissions stay visible
  so the user can retry them.
- Starting a fresh extraction clears the previous selection.

## Verification

- App Debug build passed.
- `ExtractionURLSupportTests` (3 tests) passed:
  - progressive, HLS, and source-page URL collection
  - selected-index-only collection
  - repeated media URL preservation before clipboard deduplication
- Deployed `LustreStudio 2.2.9 (build 20)` to `/Applications`.

## Notes

- The extraction pane intentionally copies both media quality URLs and the durable source page URL.
  `ClipboardManager.copyAll` removes duplicates, so a progressive MP4 that also appears as a quality
  is copied only once.
- The queue modals already had their own "Copy URLs" button; the shared top-right copy-all icon is
  additive and uses the same deduplicating helper.
