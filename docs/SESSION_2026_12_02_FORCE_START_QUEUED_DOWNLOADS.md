# Session 2026-12-02 - Force Start for Queued Downloads

> This remains the focused record for Force Start. The combined Force Start + Agent throughput record, live numbers, deployment, and remaining work are in `docs/SESSION_2026_12_02_FORCE_START_AND_TRANSFER_SPEED.md`.

## Problem

Queued downloads could be started manually ("Start Now"), but the normal runner still waited for a free concurrency slot. With three transfers already running, a queued item that the user explicitly started stayed queued until one of the active transfers finished.

## Changes (app-side only)

- Added `DownloadQueue.forceStart(_:seedboxWebdavPassword:)`, which starts a queued item immediately and bypasses the configured concurrency limit.
- Agent-owned downloads (the default for new local downloads) call the background Agent's existing `forceStart` action. The running Agent runtime already supports this action, so no Agent rebuild or restart was required.
  - If the Agent does not know about the job yet (HTTP 404, e.g. during launch), the app re-creates the job and retries the force-start action.
- Legacy in-process jobs start their queued run directly instead of going through `processNextIfNeeded()`'s `inFlightCount < limit` check (`DownloadJobRunner.startQueuedNow(..., force: true)`).
- `startNow(_:)` keeps its normal slot-respecting behavior for "Start All"; only the explicit Force Start entry points bypass the limit.
- The Downloads row for a queued item now shows a prominent **Force Start** button, and the context menu (Downloads and Home queue rows) exposes **Force Start**.
- Added `DownloadQueueManualStartPolicy.canForceStart` and coverage in `DownloadQueueProjectionTests`.

## Validation

- `xcodebuild -project PMVDL/PMVDL.xcodeproj -scheme PMVDL -configuration Debug -destination 'platform=macOS' build` succeeded.
- `DownloadQueueProjectionTests/testManualStartRequiresProPendingStatusAndPayload` passed.
- Other failures in `DownloadQueueProjectionTests` / `DownloadQueueResumeTests` are pre-existing expectations that were not touched by this change.

No Agent process was restarted as part of the Force Start change; existing downloads continued running. (The later throughput deployment documented in `SESSION_2026_12_02_FORCE_START_AND_TRANSFER_SPEED.md` did restart the Agent once the queue was idle.)