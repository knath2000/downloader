# Session 2026-12-13 — Vidara ffmpeg HLS reconnect loop fixed and Agent Runtime 23 redeployed

## Problem

A Vidara 720p download (`Gattouz0 Fucked A Colombian Girl Video Leaked`,
source `https://vidara.so/v/OnbAFXdsP0ALQ`) never made progress through the
Agent's ffmpeg HLS materializer. Each attempt was killed after 90 seconds with
`The HLS stream stopped delivering data after three attempts`, then the job fell
back to the URLSession segment downloader. The URLSession path worked but ran at
roughly 0.7–1 MB/s, so the 1.7 GB file took tens of minutes.

The ffmpeg attempts also produced no `*.mp4.part` file: ffmpeg never reached the
first segment.

## Root causes

The live playlist was healthy:

```text
HTTP 200, 1009 VOD segments, #EXT-X-ENDLIST
playlist bytes: 211,054
segment URLs: seg_1280x720_000.woff … seg_1280x720_1008.woff
```

The `.woff` URLs contain MPEG-TS (`ffprobe` reported `mpegts`, H.264 + AAC), not
font data. Two independent ffmpeg issues combined:

1. **`.woff` is outside ffmpeg's default segment allow-list.** Default settings
   fail immediately with `... is not in allowed_segment_extensions`. The Vidara
   path already passes `-extension_picky 0`, which permits the format/extension
   mismatch. Adding `woff` to the allow-list alone is **not** sufficient because
   ffmpeg also compares the detected MPEG-TS format against the URL extension.
2. **`-reconnect_streamed 1` created an infinite playlist reconnect loop.** On
   the VOD manifest ffmpeg reaches EOF at byte 211,054, logs
   `Will reconnect at 211054 in 0 second(s), error=End of file`, and reconnects
   to the playlist instead of opening segments. `FFmpegProgressCapture` sees no
   progress for 90 seconds, reports `stalled`, and the Agent retries three times
   before falling back to `URLSessionHLSMaterializer`.

`-reconnect_streamed` is meant for continuous live streams. HLS already retries
segment requests, and `-reconnect 1` covers transient network failures without
treating a clean manifest EOF as a disconnect.

### Reproduction matrix

| Arguments | Result |
|---|---|
| Default allow-list, default picky | immediate `is not in allowed_segment_extensions` |
| Agent allow-list + `-extension_picky 0` + `-reconnect_streamed 1` | hangs at `Will reconnect at 211054 ... End of file` |
| Same with `-reconnect_streamed 0` | exit 0 in ~3.6 s; reads 720p H.264/AAC, duration `02:20:08.88` |
| `-reconnect 1` without `-reconnect_streamed` | exit 0 |
| Add `woff` to both allow-lists but keep default picky | still fails the format/extension check |

## Fix

Agent repo `pmvhavencli` commit `a5035617b492a0e8062ba3cf8347fffa599f52d3`
(`fix(hls): disable stream reconnect for VOD manifests`):

- `Sources/LustreAgent/FFmpegHLSMaterializer.swift`
  - changed `-reconnect_streamed 1` to `-reconnect_streamed 0` for HLS;
  - kept `-reconnect 1`, `-reconnect_delay_max`, `-reconnect_max_retries`, and
    `-reconnect_delay_total_max` for transient connection errors;
  - kept `-extension_picky 0` for Vidara;
  - added `woff` alongside `woff2` in Vidara's allowed segment extensions;
  - documented both failure modes in comments.
- `Tests/LustreCoreTests/FFmpegHLSMaterializerTests.swift`
  - asserts `-reconnect_streamed` is `0`;
  - asserts Vidara allows both `woff` and `woff2`;
  - adds `testVidaraDoesNotUseStreamReconnectForVODPlaylists`.
- Agent docs: `../pmvhavencli/docs/SESSION_2026_12_13_VIDARA_HLS_RECONNECT_FIX.md`.

## Verification

- `swift test --filter FFmpegHLSMaterializerTests`: **6/6 pass**.
- `swift build -c release`: pass.
- Live ffmpeg reproduction with the corrected arguments exits `0` and reads the
  720p H.264/AAC stream.
- Temporary end-to-end job through the Agent:
  - ffmpeg PID used `-reconnect_streamed 0` and `woff,woff2`;
  - reached **76,283,952 bytes / 1,671,940,677 (~4.6%) in 20 seconds** with no
    URLSession fallback;
  - reached **105,381,936 bytes** at cancellation; the partial file grew
    27.8 MB in 5 seconds (~5.5 MB/s);
  - the test job was cancelled and deleted through `DELETE /v1/jobs/:id`, and
    its partial file was removed.
- The real restarted Gattouz0 job then used ffmpeg PID 15198 with
  `-reconnect_streamed 0`; the `.part` grew to **123.7 MB / 1.69 GB (7.3%)** in
  about 30 seconds, with no new fallback log entry.

## Deployment

- Runtime 23 installed at
  `~/Library/Application Support/LustreStudioAgent/Runtime/23/`; old binaries
  backed up as `*.bak-20261213201328`.
- The app's embedded runtime at
  `/Applications/LustreStudio.app/Contents/Resources/LustreAgentRuntime/` was
  also updated, with matching backups.
- Launchd initially rejected the replaced binary with
  `OS_REASON_CODESIGNING`. A `launchctl bootout` + `bootstrap` of
  `com.pmvdl.lustre-agent` refreshed the cached code requirement and the Agent
  started normally.
- Health: `{"status":"ok","runtimeVersion":"23","databaseReady":true,"activeJobs":0}`.
- The running and bundled `lustre-agent` hashes match the rebuilt release:
  `653b9b7fbe65e1cc72baab4cc2c753800af39e645ed38b6dd5e970c940bba17b`.

## Release notes

- App version remains **2.2.12 (build 23)**; the local runtime was hot-patched.
- `LUSTRECLI_REVISION` is bumped to `a503561` so the next app build embeds the
  fixed Agent.
- Existing installations already running Runtime 23 will not automatically
  replace it unless the app build number is bumped or the runtime is reinstalled.
  A future release should bump `CFBundleVersion` (for example to 24) so the
  normal install/repair path rolls the Agent forward.

## Follow-up

- Surface the bounded ffmpeg stderr capture in the job and Agent logs, with
  signed tokens redacted. It currently discards the output that would have
  shown both the reconnect loop and the extension rejection.
- Classify known manifest-reconnect and extension failures as fast failures
  instead of spending three 90-second attempts before falling back.
