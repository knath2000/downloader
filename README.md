# LustreStudio

LustreStudio is a macOS video downloader for streaming sites.

Minimum macOS version: macOS 14.0 Sonoma.

## Installation

Build a local unsigned DMG from this checkout:

```sh
bash scripts/build-dmg.sh
```

The script builds `arm64` by default and requires a full Xcode installation; it resolves
`DEVELOPER_DIR` automatically and falls back to `/Applications/Xcode.app` when `xcode-select`
points at the Command Line Tools. Both settings are overridable:

```sh
CONFIGURATION=Release APP_ARCHS=arm64 bash scripts/build-dmg.sh
```

Release builds without an explicit architecture are universal (`arm64 x86_64`); the script
always passes `ARCHS` explicitly and fails if the produced binary does not match.

Then:

1. Open the generated `LustreStudio-<version>-build<build>-unsigned.dmg`.
2. Open the DMG and drag LustreStudio into `Applications`.
3. Open LustreStudio from `Applications`.

On first launch, macOS may say LustreStudio is from an unidentified developer because the local DMG is unsigned and unnotarized. Open System Settings, go to Privacy & Security, then allow LustreStudio from the security prompt. After that, open LustreStudio again.

## Required Dependencies

LustreStudio uses external command-line tools for extraction, HLS downloads, and video processing. Install them with Homebrew.

If Homebrew is not installed:

```sh
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

Install `yt-dlp` for video extraction from streaming sites:

```sh
brew install yt-dlp
```

Install `ffmpeg` for HLS stream assembly and video processing:

```sh
brew install ffmpeg
```

## Download Destinations

LustreStudio supports downloads to a local folder and uploads to Mega. Remote
destinations backed by `rclone` are not supported.

## Download acceleration

The bundled Lustre Agent downloads direct media with a parallel byte-range scheduler when the
provider honors range requests. It probes a small range even when `Accept-Ranges` is missing,
recycles slow connections, and records per-host range support. HLS providers use bounded
URLSession segment workers; LuluStream starts at one worker and may probe a second, permanently
falling back to one on a 429/403. Deferred yt-dlp qualities that resolve to one progressive HTTPS
file are handed to the range scheduler at queue time; yt-dlp remains the fallback for manifests,
multi-stream formats, and cookie-dependent sources.

Tuning keys live in the Agent's `agent_config.json` and are available through `lustre config`:
`download.maxConnectionsPerHost`, `hls.luluProbeUpEnabled`, `hls.luluMaxWorkers`,
`hls.segmentWorkers`, `hls.vidaraURLSessionEnabled`, `hls.pmvhavenURLSessionEnabled`, and
`download.ytDlpFragments`.

## First Launch

The Home tab shows a Setup panel when LustreStudio finds missing tools.

The setup panel includes copyable install or setup commands, such as:

```sh
brew install yt-dlp
brew install ffmpeg
```

After installing or configuring tools, click Refresh Checks to verify them.

Notifications, download options, Pro licensing, and app info are configured in Settings.

## Licensing

LustreStudio includes 3 free downloads.

LustreStudio Pro unlocks unlimited downloads with a one-time $0.99 purchase. Purchase or activate Pro from the in-app upgrade prompt or the Pro section in Settings.

## Keeping Dependencies Updated

Keep command-line dependencies current with:

```sh
brew upgrade yt-dlp ffmpeg
```

## Automation URL Scheme

LustreStudio retains this custom URL scheme for local automation:

```text
pmvdl://extract?url=<encoded-url>
```
