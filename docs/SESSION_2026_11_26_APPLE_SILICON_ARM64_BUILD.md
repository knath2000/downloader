# Session 2026-11-26 — Apple Silicon (arm64) build and packaging repair

## Summary

LustreStudio had only ever been produced as an `x86_64` binary. After moving the project to an
M5 MacBook Air, `scripts/build-dmg.sh` could not run at all, and the resulting app was not
native. The app is now built, packaged, and installed as a native `arm64` binary.

Nothing in the Xcode project pinned an architecture. The Intel-only artifacts were produced by
configuration and tooling, not by target settings:

- `Debug` sets `ONLY_ACTIVE_ARCH = YES`, so every build produced on the previous Intel machine
  was `x86_64` only. `scripts/build-dmg.sh` builds `Debug`, so every DMG was Intel-only.
- `scripts/build-dmg.sh` hard-coded `DEVELOPER_DIR` to an external-drive path that does not
  exist on the new machine.

Final state: LustreStudio `2.2.7` (build `17`), `arm64`, ad-hoc signed, installed at
`/Applications/LustreStudio.app`, running natively (no Rosetta; `sysctl.proc_translated = 0`).

## Diagnosis

### Architecture settings

`xcodebuild -showBuildSettings` on the M5:

| Configuration | `ARCHS` | `ONLY_ACTIVE_ARCH` |
|---|---|---|
| `Debug` | `arm64` | `YES` |
| `Release` | `arm64 x86_64` | `NO` |

`project.pbxproj` contains no `ARCHS`, `EXCLUDED_ARCHS`, or `VALID_ARCHS` overrides. The
implication is that `Release` built without an explicit destination is universal, while `Debug`
is single-architecture — and on an Intel host that single architecture was `x86_64`.

### Tooling blockers

- `scripts/build-dmg.sh` defaulted `DEVELOPER_DIR` to
  `/Volumes/WD/Applications/Xcode.app/Contents/Developer`. That volume does not exist here, so
  the script failed before compiling anything.
- `xcode-select -p` on this machine points at `/Library/Developer/CommandLineTools`, which has
  no `xcodebuild`:
  `xcode-select: error: tool 'xcodebuild' requires Xcode, but active developer directory
  '/Library/Developer/CommandLineTools' is a command line tools instance`.
  A `DEVELOPER_DIR` default of `$(xcode-select -p)` alone would therefore still fail.

### Runtime-behaviour side effect

`PerformanceProfile.automatic(reduceMotion:isLowPowerModeEnabled:)` returns `.reducedEffects`
when `#if arch(x86_64)` is true (`PMVDL/PMVDL/GlassComponents.swift`). An `x86_64` build
therefore suppressed shimmer sweeps, travelling progress effects, and the loading animation.
Note that this flag keys on the **build** architecture, not the host CPU, so it tracked
"Intel binary", not "Intel machine". A native `arm64` build takes the `.normal` path and gets
the full animation set.

### Missing runtime dependencies

A fresh machine had no Homebrew at all, so `yt-dlp`, `ffmpeg`/`ffprobe`, and `mega-exec`
(`/Applications/MEGAcmd.app`) were absent. `ToolLocator` already searches `/opt/homebrew/bin`
and `/opt/homebrew/sbin` before `/usr/local/bin`, so no code change was needed for Apple
Silicon Homebrew paths; the tools simply had to be installed. `DependencySetupPanel` surfaces
these as setup checks with copyable `brew install …` commands.

### Tooling gotcha: a dangling `PBXFileReference` is silently dropped

While adding a new test file, a `PBXBuildFile` entry was inserted whose `fileRef` pointed at a
`PBXFileReference` that was never written (a scripted edit matched the wrong indentation and
no-oped). The result:

- `plutil -lint PMVDL.xcodeproj/project.pbxproj` → **OK**
- `xcodebuild build-for-testing` → **TEST BUILD SUCCEEDED**, no warning
- The test target's `PBXSourcesBuildPhase` listed **21** files, but the generated
  `VidDLTests.SwiftFileList` contained **20** — the new test was never compiled, so
  `-only-testing:VidDLTests/<NewClass>` reported `Executed 0 tests` and passed vacuously.

Diagnosis that worked: compare the phase entry count against the generated
`Build/Intermediates.noindex/…/<Target>.build/Objects-normal/arm64/<Target>.SwiftFileList`, and
check every `fileRef = ` target resolves to an object definition. A `dangling fileRefs` scan
over the project file found it immediately.

## Changes

### `scripts/build-dmg.sh`

| Change | Reason |
|---|---|
| `DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"`, then fall back to `/Applications/Xcode.app/Contents/Developer` when that directory has no `xcodebuild` | Works on any machine, including one whose `xcode-select` points at the Command Line Tools |
| `export DEVELOPER_DIR` | The embedded Agent runtime build now uses the same toolchain and SDK as the app instead of the Command Line Tools |
| `APP_ARCHS="${APP_ARCHS:-arm64}"`, passed as `ARCHS=… ONLY_ACTIVE_ARCH=YES` | Native builds by default, explicit and overridable |
| `lipo -archs` assertion after the build | Fails loudly instead of silently shipping the wrong architecture |
| `CONFIGURATION="${CONFIGURATION:-Debug}"` | `CONFIGURATION=Release` is now possible without editing the script |

### Direct build commands

```sh
# Debug, native
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project PMVDL/PMVDL.xcodeproj -scheme PMVDL -configuration Debug \
  -derivedDataPath /tmp/lustre-build \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build

# Release, native (equivalent to passing -destination 'platform=macOS,arch=arm64')
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project PMVDL/PMVDL.xcodeproj -scheme PMVDL -configuration Release \
  -derivedDataPath /tmp/lustre-release \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
```

## Verification

| Check | Result |
|---|---|
| Debug build (macOS 14.0 target, arm64) | `BUILD SUCCEEDED` |
| Release build (arm64) | `BUILD SUCCEEDED` |
| `lipo -archs` / `file` | `arm64` / `Mach-O 64-bit executable arm64` |
| Signature | `Signature=adhoc` (required on Apple Silicon; `CODE_SIGNING_ALLOWED=NO` still yields ad-hoc) |
| Launch | starts and stays running, native |
| Bundle | `2.2.7` (build `17`), 16 MB Release, 49 MB packaged with the Agent runtime |
| Agent runtime embedded | `lustre-agent`, `lustre-browser-bridge`, `lustre-auth-helper` all `arm64` |

## Follow-up

1. Distribution builds should use `CONFIGURATION=Release APP_ARCHS=arm64`; the script still
   defaults to `Debug` because that is how earlier local DMGs were produced.
2. The app remains unsigned/unnotarized by design. `spctl` rejects the bundle; open it once via
   System Settings → Privacy & Security.
3. MEGAcmd is still required for the `.mega` destination, which is not Agent-owned (see the
   destination-policy note in `SESSION_2026_08_23_DESTINATION_REMOVAL_REFACTOR.md`).