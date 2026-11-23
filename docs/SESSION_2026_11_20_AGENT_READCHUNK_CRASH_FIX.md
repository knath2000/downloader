# Session 2026-11-20 — Agent crash on cancel/pause (readChunk race)

## Summary

PornHub downloads appeared stuck at **"Materializing media"** and the Agent kept restarting.
Root cause: the Agent **crashed** (SIGABRT) whenever a running job was cancelled or paused while
yt-dlp was producing output. Fixed in the Agent, rebuilt, and redeployed.

## Why it happened

Crash report (`~/Library/Logs/DiagnosticReports/lustre-agent-2026-11-20-192502.ips`):

```
EXC_CRASH (SIGABRT), abort() called
  ...
  NSFileHandleRaiseOperationExceptionWhileReading
  -[NSConcreteFileHandle fileDescriptor]
  closure #1 in static StreamingProcessRunner.readChunk(_:lifecycle:)
  static StreamingProcessRunner.readChunk(_:lifecycle:)
```

`RunnerLifecycle.closeReads()` called `stdout.closeFile()` / `stderr.closeFile()` while the read
tasks were still in `readChunk`, which then called `handle.fileDescriptor`. Accessing a closed
`NSFileHandle`'s `fileDescriptor` raises an **uncatchable Objective-C exception**
(`NSFileHandleRaiseOperationExceptionWhileReading`), which terminates the whole agent.

Trigger: cancelling or pausing a job mid-materialization (the abort path calls `closeReads()`).
The Agent's launchd `KeepAlive` then restarts it, which requeues running jobs
(`recoverDurableJobs`), resets their progress, and makes them look stuck at "Materializing media".

This was a latent race, made much more likely by the earlier yt-dlp progress fix (stdout now
suspends on the progress channel between reads).

## Fix (agent: `pmvhavencli`)

`Sources/LustreAgent/StreamingProcessRunner.swift`:

- `RunnerLifecycle.closeReads()` no longer closes the `FileHandle`s. It only sets the `readsClosed`
  flag. Closing the handle is what raced with `readChunk`. Reads unblock when the child process
  exits and its pipe write ends close (abort always `terminate()`s the process first).
- `readChunk` now short-circuits (`if lifecycle.isReadsClosed { return nil }`) before touching the
  handle, and gained a `RunnerLifecycle.isReadsClosed` accessor.

## Tests (agent)

`Tests/LustreCoreTests/StreamingProcessRunnerTests.swift`:

- `testCancellationDuringHeavyStdoutProgressDoesNotCrash` — floods stdout with progress lines and
  cancels the run 25×; before the fix this aborted the process with SIGABRT.

`xctest -XCTest StreamingProcessRunnerTests .build/.../LustreAgentPackageTests.xctest` →
**11 tests, 0 failures**.

## Verification

- Reproduced the crash trigger (cancel a materializing job) against the running Agent and confirmed
  the Agent PID was unchanged afterward: `AGENT SURVIVED (no crash)`.
- yt-dlp progress is still reported during materialization.
- 27 PornHub jobs completed with full byte sizes, 0 failures.

## Deployment (local)

1. `swift build -c release` in `pmvhavencli` (new `lustre-agent` sha256 `98f91fbe…`).
2. Copy the runtime into `/Applications/LustreStudio.app/Contents/Resources/LustreAgentRuntime`.
3. `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.pmvdl.lustre-agent.plist`,
   `rm -rf ~/Library/Application Support/LustreStudioAgent/Runtime/17`, relaunch the app.

## Environment notes

- The `/Volumes/WD` drive is flaky: an `edit` to `StreamingProcessRunner.swift` appended 518 NUL
  bytes (the compile error was `value of type 'RunnerLifecycle' has no member 'isReadsClosed'` plus
  `nul character embedded in middle of file`). Repaired by stripping NULs and re-applying.
- `swift test` (SwiftPM wrapper) hangs on this drive; running the `.xctest` bundle directly via
  `xctest -XCTest <Suite> <bundle>` works.
