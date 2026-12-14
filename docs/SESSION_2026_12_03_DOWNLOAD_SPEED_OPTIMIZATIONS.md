# Session 2026-12-03 — Download Speed Optimizations (HLS probing, range handoff, progressive yt-dlp)

> **Provider follow-up (2026-12-06):** `my3cloud.com` (a DoodStream clone) now resolves to a signed
> `cloudatacdn.com` MP4 through the app extractor and is handed to the Agent via
> `cloudCdnMirrorResolved`. It therefore uses the dynamic 8 MB / 4-connection range scheduler
> described here. See `docs/SESSION_2026_12_06_RENTRY_HOST_FALLBACK_MY3CLOUD.md`.

## Scope

Implemented the pending download-speed plan across the Lustre Agent (`../pmvhavencli`) and the
LustreStudio app (`PMVDL`). The work closes the provider throughput gaps that were identified on
2026-12-03 without changing URL safety, provider trust, or URL persistence rules.

## Agent changes (`pmvhavencli`)

Commits:

- `f4f1512` — `feat(download): upward HLS probing, range-probe fallbacks, and progressive handoff support`
- `fa2349a` — `test(range): cover forced range probe when Accept-Ranges is absent`

### LuluStream upward-adaptive HLS probing

- `AdaptiveConcurrencyController` now supports a one-shot upward probe:
  - `init(initialLimit:maxLimit:floor:probeUpAfterSegments:)`
  - `recordSuccess()` raises the limit by one after the configured number of successful segments,
    never above `maxLimit`, and never more than once per job.
  - `recordRateLimit()` permanently sets `didReduce` and drops to the floor. Importantly, it sets
    `didReduce` even when the limit is already at the floor; otherwise a pending probe could still
    fire after a 429.
- `URLSessionHLSMaterializer`:
  - LuluStream starts at one worker and probes to `hls.luluMaxWorkers` (default 2) after three
    successful segments.
  - Surplus workers park briefly while a probe is pending instead of retiring, so the extra worker
    can actually take the raised slot.
  - A 429/403 permanently cancels the probe for that job.
  - Logs show `workers=1 probeUpTo=2`, `probe up to 2 HLS workers after N successful segments`, and
    `CDN rate limited (429/403); reducing HLS workers to 1`.

### Forced range probing

- `ParallelRangeDownloader` now probes a small `Range: bytes=0-1023` GET even when the HEAD response
  omits `Accept-Ranges`. Several CDNs honor ranges without advertising them.
- The probe distinguishes `206`, `200`, and transport errors, and logs:
  `range probe: host=… header=… result=…` plus the raw status and `Content-Range`.
- A `200` response is still abandoned without consuming the body.
- Very large files use larger chunks (16 MB above 2 GiB, 32 MB above 8 GiB) to reduce per-request
  overhead.

### Configuration

New `AgentConfiguration` keys (decoded with `decodeIfPresent`, so old configs keep loading):

| Key | Default | Meaning |
|---|---|---|
| `download.maxConnectionsPerHost` | `16` (was `0`) | Process-wide per-host governor budget. `0` disables it. |
| `hls.luluProbeUpEnabled` | `true` | Enable the LuluStream 1→2 probe. |
| `hls.luluMaxWorkers` | `2` | Upper bound for the LuluStream probe (1…4). |
| `hls.segmentWorkers` | `0` | Global URLSession HLS worker override; `0` keeps provider defaults. |
| `hls.vidaraURLSessionEnabled` | `false` | Opt-in URLSession path for Vidara (ffmpeg fallback retained). |
| `hls.pmvhavenURLSessionEnabled` | `false` | Opt-in URLSession path for PMVHaven. |
| `download.ytDlpFragments` | `8` | Generic yt-dlp fragment concurrency (1…16). |

All keys are exposed through `lustre config get|set`.

### Other agent changes

- Generic yt-dlp materialization uses `download.ytDlpFragments` and passes `--continue`.
- `lustre bench <url> [concurrency] [trials] [--ranges N]` now measures a real parallel range
  fan-out through the same scheduler as a download job.
- Injected downloaders now skip the direct-media range path. This makes HLS tests hermetic even when
  the developer's real `agent_config.json` has `downloadParallelRangeEnabled=true`.
- Vidara/PMVHaven URLSession routing is implemented but default-off pending live A/B, with ffmpeg
  retained as the fallback.

## App changes (`pmvhavendownloader`)

Commits:

- `9af88ff` — `feat(downloads): resolve progressive yt-dlp media then hand off to range scheduler`
- `5be1fe3` — `chore: pin LustreCLI range-probe diagnostics`

- Added `LustreAgentAssistedResolution.progressiveResolved(...)`.
- For `.ytDlp` qualities with a local target, `DownloadJobRunner.enqueueAgent` resolves one
  progressive HTTPS media URL at queue time (45 s cap) and enqueues an assisted `.direct`
  resolution. The Agent then uses the range scheduler instead of a single yt-dlp stream.
- The handoff rejects:
  - selectors containing `+` (separate audio/video),
  - manifests (`.m3u8`),
  - non-PornHub sources when the provider is `pornhub`.
- If resolution fails, the job enqueues unchanged and yt-dlp remains the fallback.
- `YtDlpExtractor.resolveTemporaryMediaURL` accepts a bounded timeout.
- Added `LustreAgentProgressiveHandoffTests` (4 tests, all passing).

## Verification and deployment

- Agent targeted suite: **70 tests, 0 failures** across adaptive concurrency, config, range probing,
  HLS transfer, yt-dlp arguments, and static resolvers.
- App progressive-handoff tests: **4/4 passing**.
- `swift build` (debug) and `swift build -c release` passed.
- App build script produced `LustreStudio-2.2.8-build19-unsigned.dmg`.
- Installed `/Applications/LustreStudio.app` **2.2.8 (build 19)**; bundled Agent Runtime **19** is
  installed and running.
- Effective config after deployment: `hls.luluProbeUpEnabled=true`, `hls.luluMaxWorkers=2`,
  `download.ytDlpFragments=8`, `download.maxConnectionsPerHost=16`.

## Known issues / lessons

- The full agent suite still hangs in the pre-existing
  `PornHubAuthTests.testHelperOutputCapAndTimeoutTerminateChild` helper-process test. It is unrelated
  to the throughput changes. Targeted suites were used for acceptance.
- The app full suite reports 12 pre-existing shared-state failures (queue projection, resume,
  favorites, timeline, navigation). The new tests pass.
- The range end-to-end fixture initially always saw `200` because the test server read one socket
  chunk and could miss the `Range` header when headers arrived split across packets. The fixture now
  reads until `\r\n\r\n` and sends `Content-Range`, which makes the 206/fan-out path deterministic.
- The App still keeps the resolution page URL as the durable source. Signed media URLs are only
  used for the current job and are cleared on completion or after the Agent's existing
  re-resolve-once fallback.

## Remaining follow-ups

- Live A/B for the default-off Vidara/PMVHaven URLSession paths.
- Live Lulu check to confirm whether the probe stays at 2 or falls back to 1 on the current edge.
- Full C3 resume for yt-dlp/HLS work directories (the plan's M7 item).
- Upload throughput work is intentionally out of scope for this download milestone.
