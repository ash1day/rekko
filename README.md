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

- Follows the standalone TFT client's log and starts recording when you join a match
- Stops and saves the recording when you leave the match (or the client quits)
- Captures only the TFT window — other apps, notifications, Dock, and the menu bar are not in the output
- Records native resolution H.264 + AAC audio to `~/Movies/TFTRecorder/YYYY-MM/`
- Survives mid-match SCStream aborts by rolling into a new segment and joining the parts at the end; quitting mid-match saves what was recorded
- Optional capacity-based rotation so recordings don't fill the disk

## Requirements

- macOS Tahoe (macOS 26) or later
- Swift 6.2+ toolchain
- The standalone Teamfight Tactics client (`/Applications/Teamfight Tactics.app`, bundle ID `com.riotgames.league.teamfighttactics`). TFT launched from the League of Legends client is not detected.
- **TFT must run in Window mode** (not Fullscreen, not Borderless). Fullscreen-class modes put the game in a separate Space and ScreenCaptureKit can't deliver continuous frames from a background Space. Change it in TFT: Settings → Video → Window Mode (`FullscreenMode=2` in `~/Library/Application Support/Epic/TFT/Saved/Config/MacClient/GameUserSettings.ini`).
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
make test                       # swift test (works with Command Line Tools alone)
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
- **Auto Record TFT Matches** — on by default; records automatically from joining a match to leaving it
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
    # headless one-shot recording targeting the TFT window

tft-recorder record --match safari --seconds 5 --output /tmp/test.mp4
    # record any window matched by title/app substring (useful for testing without TFT)

tft-recorder watch-log
    # print the match begin/end edges the app reads from ~/Library/Logs/TFT/TFT.log
tft-recorder watch-log --once ~/Library/Logs/TFT/TFT-backup-2026.12.04-15.19.17.log
    # replay an old log once
```

To exercise the whole begin → record → end path without playing a match, point the app at a log you write yourself:

```sh
.build/debug/TFTRecorderApp -tftLogPath /tmp/fake/TFT.log -recordingsFolderPath /tmp/rec
echo '… LogGlobalStatus: Browse Started Browse: "1.2.3.4:7000/Mode_Bootstrap/Bootstrap"' >> /tmp/fake/TFT.log   # starts recording
echo '… LogGlobalStatus: Browse Started Browse: "/Mode_Bootstrap/Bootstrap?closed"' >> /tmp/fake/TFT.log        # stops and saves
```

Invoke via the installed app (`/Applications/TFTRecorder.app/Contents/MacOS/TFTRecorder`) or the dev binary (`.build/debug/TFTRecorderApp`).

## How it works

- **Match detection**: the standalone client is one process that hosts the lobby and the match in the same window, so its lifetime says nothing about matches. Instead the app polls `~/Library/Logs/TFT/TFT.log` every 5 seconds. `Browse Started Browse: "<ip>:<port>/…"` (joining the game server) starts a match; a browse back to a local map (`"/Mode_Bootstrap/Bootstrap?closed"`) ends it. TFT moves the log to `TFT-backup-<time>.log` on every launch, so a new inode means a new log to read from the top. A client quit (`NSWorkspace` terminate) also ends the match. On launch the app reads the log so far, so it picks up a match that is already on.
- **Capture**: `ScreenCaptureKit` with `SCContentFilter(display: including: [app])` — display capture filtered to the TFT application. Window-only filters stall in the background on macOS Tahoe; display + app filter keeps frames flowing.
- **Cropping**: `SCStreamConfiguration.sourceRect` is the TFT window frame, in the coordinates of the display it is on, minus the title bar (its height is inferred from how far the window is taller than 16:9; 32 pt otherwise). Moving the window updates the stream in place.
- **Encoding**: `AVAssetWriter` → H.264 High profile 16 Mbps + AAC 48 kHz stereo, written as a fragmented QuickTime segment (`.partN.mov`) so a crash or a power cut loses only the last couple of seconds. When the recording ends the segments are remuxed, without re-encoding, into the final `.mp4`; segments left behind by a crash are saved the same way at the next launch.
- **Segment recovery**: if the system stops the stream mid-match (`-3821`), the recording continues in the next segment at the same size, and the segments are joined at the end. A stop from the system's screen-sharing control (`-3817`) is honoured until the next match. A resize, or a fullscreen toggle that recreates the window, starts a second recording of the match.

## Known limitations

- **Window mode is mandatory** (see Requirements)
- No HEVC, no custom resolution/bitrate UI
- Recent Recordings menu shows only the five newest files
