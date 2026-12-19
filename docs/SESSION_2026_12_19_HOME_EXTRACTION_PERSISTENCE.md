# 2026-12-19 — Persist Home extraction pane and results across tab switches

## Symptom

After extracting URLs, dismissing/leaving the extraction pane and switching to Feed (or any
other tab), returning to Home showed an empty input and no results; the links had to be
extracted again.

## Root cause

`ContentView.contentForDestination(_:)` renders only the selected destination via a `switch`,
so switching tabs destroys `HomeView`. Its extraction state (`results`, `extractionSlots`,
`showResultsSheet`, input text, progress, selection, retry indices, generation token) lived in
`@State` properties owned by that view instance and was discarded with it.

## Fix

Added `HomeExtractionSession` (shared `ObservableObject` in `HomeView.swift`) and moved the
Home extraction UI state into it:

- `urlText`, `results`, `extractionSlots`
- `isLoading`, `loadProgress`, `queueAllWhenExtractionCompletes`
- `retryingResultIndices`, `extractionGeneration`
- `showResultsSheet`, `modalAddURLText`, `batchTarget`, `selectedExtractionResultIndices`

`HomeView` observes the shared session through forwarding computed properties; bindings use
`$session.*`. In-flight extraction tasks already run against the session reference, so they
keep updating progress/results even if the Home view is off-screen, and returning to Home shows
the current pane/results (or the "Review Downloads" button if the pane was dismissed).

Also guarded Home's clipboard auto-fill so it only runs when the session is empty, preventing
it from overwriting a persisted URL when returning to Home.

## Verification

- Debug build succeeded.
- `VideoResultPresentationTests`, `ExtractionPulseTests`, `HomeURLInputModelTests` pass,
  including a new test asserting the shared session retains pane/results/selection across
  view reloads.
- Rebuilt `LustreStudio-2.2.12-build24-unsigned.dmg` and reinstalled `/Applications/LustreStudio.app`
  (Agent runtime 24 remains running and hash-matched).
