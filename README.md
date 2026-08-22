# TFT Recorder

Menu bar app that automatically records your Teamfight Tactics matches on macOS.

> **Round analysis lives elsewhere.** OCR round detection, augment
> identification, chapter generation, auto-trim, and YouTube upload were
> split out into [tft-analyzer](https://github.com/ash1day/tft-analyzer)
> — a headless CLI with no recording code. This repo is the capture half
> and has no dependency on it. Point the analyzer at a finished file:
>
> ```sh
> tft-analyzer analyze ~/Movies/TFTRecorder/2026-08/2026-08-22_193000_TFT.mp4
> ```

## What it does

- Watches for the TFT game client process and starts recording when a match begins
- Stops and saves the recording when the match ends
- Captures only the TFT window — other apps, notifications, Dock, and the menu bar are not in the output
- Records native resolution H.264 + AAC audio to `~/Movies/TFTRecorder/YYYY-MM/`
- Survives mid-match SCStream aborts by transparently rolling into a new segment and passthrough-concatenating all parts at the end
- Optional capacity-based rotation so recordings don't fill the disk

## Requirements

- macOS Tahoe (macOS 26) or later
- Swift 6.2+ toolchain
- **TFT must run in Window mode** (not Fullscreen, not Borderless). Fullscreen-class modes put the game in a separate Space and ScreenCaptureKit can't deliver continuous frames from a background Space. Change it in TFT: Settings → Video → Window Mode.
- A stable code signing identity if you rebuild frequently — see below.

## Setup

### One-time: signing identity

Ad-hoc signing (the default) produces a new CDHash on every build, which causes macOS TCC to treat each release build as a new app and re-prompt for Screen Recording permission. Use a stable signing identity so the permission sticks.

Check what's already in your keychain:

```sh
security find-identity -v -p codesigning
```

Any `Apple Development: …` line works (free, comes with an Apple ID added to Xcode). A Developer ID or self-signed cert works too. Export the identity so `make install` picks it up:

```sh
# Append to ~/.zshrc (or your shell's rc file) so it sticks across sessions.
export SIGNING_IDENTITY="Apple Development: you@example.com (TEAMID)"
```

Verify after building:

```sh
codesign -dvv /Applications/TFTRecorder.app
# Authority should be your identity, not "adhoc"
```

### Build and install

```sh
make install                    # release build, signed, copied to /Applications/TFTRecorder.app
open /Applications/TFTRecorder.app
```

Other targets:

```sh
make app                        # build dist/TFTRecorder.app but don't install
make run                        # make app + open
make test                       # run the custom test runner (no Xcode required)
swift build                     # quick dev build into .build/debug/ (no Login Items support)
```

### First-launch permissions

On first launch macOS will prompt for Screen Recording permission. Open System Settings → Privacy & Security → Screen & System Audio Recording, enable TFTRecorder, quit from the menu (⌘Q), and relaunch. With a stable signing identity this is a one-time ceremony.

If you ever get stuck in a permission loop after switching identities:

```sh
tccutil reset ScreenCapture com.ash1day.tftrecorder
tccutil reset Microphone com.ash1day.tftrecorder
```

## Menu bar usage

Click the video icon in the menu bar.

- **Start / Stop Recording (⌘R)** — manual toggle
- **Auto Record When TFT Launches** — on by default; the app watches the LoL GameClient process and records automatically from match start to match end
- **Launch at Login** — only shown when running from an .app bundle; toggles `SMAppService` registration
- **Reveal in Finder** — highlights the current or last recording
- **Recent Recordings** — submenu of the five newest `.mp4` files
- **Recordings Folder** — show / change / reset the destination
- **Quit (⌘Q)**

Files are named `YYYY-MM-DD_HHmmss_TFT.mp4`, grouped into `YYYY-MM/` folders.

## CLI

```sh
tft-recorder list
    # list all on-screen windows

tft-recorder record --seconds 10 --output ~/Movies/TFTRecorder/test.mp4
    # headless one-shot recording targeting the LoL GameClient window

tft-recorder record --match safari --seconds 5 --output /tmp/test.mp4
    # record any window matched by title/app substring (useful for testing without TFT)
```

Invoke via the installed app (`/Applications/TFTRecorder.app/Contents/MacOS/TFTRecorder`) or the dev binary (`.build/debug/TFTRecorderApp`).

## How it works

- **Process watch**: `NSWorkspace` launch/terminate notifications for bundle ID `com.riotgames.LeagueofLegends.GameClient` drive the recording state. GameClient only exists during a match, so its lifetime matches the match.
- **Capture**: `ScreenCaptureKit` with `SCContentFilter(display: including: [app])` — display capture filtered to the TFT application. Window-only filters stall in the background on macOS Tahoe; display + app filter keeps frames flowing.
- **Cropping**: `SCStreamConfiguration.sourceRect` is set to the TFT window frame minus a 32 pt top offset to drop the macOS title bar.
- **Encoding**: `AVAssetWriter` → H.264 High profile 16 Mbps + AAC 48 kHz stereo.
- **Segment recovery**: if SCStream aborts mid-match (`-3817` "Stream was stopped by the system") and GameClient is still running, the ViewModel finalizes the current `.partN.mp4`, re-finds the window, and starts recording into `.partN+1.mp4` with locked dimensions. On stop, all parts are passthrough-concatenated into the final `.mp4`.

## Known limitations

- **Window mode is mandatory** (see Requirements)
- No HEVC, no custom resolution/bitrate UI
- Recent Recordings menu shows only the five newest files
