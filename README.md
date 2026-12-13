<p align="center"><img src="docs/images/icon.png" width="128" alt="Rekko's icon: a red record dot inside an arrow turning back counterclockwise"></p>

<h1 align="center">Rekko</h1>

<p align="center">A menu bar app for macOS that records your Teamfight Tactics matches by itself:<br>it starts when you join a match and saves an <code>.mp4</code> when you leave it.</p>

> Rekko isn't endorsed by Riot Games and doesn't reflect the views or opinions of Riot Games or anyone officially involved in producing or managing Riot Games properties. Riot Games, Teamfight Tactics, and all associated properties are trademarks or registered trademarks of Riot Games, Inc.

## What it does — and what it doesn't

- Notices when a match starts and ends by reading TFT's own log file, and records from the one to the other. You can also start and stop by hand.
- Records only the TFT window. Other apps, notifications, the Dock and the menu bar are not in the video.
- Keeps what was recorded if you quit mid-match, if the system stops the capture, or if the app crashes: the next launch saves the pieces as a normal `.mp4`.
- Can move old recordings to the Trash so they don't fill the disk.

It does **not** touch the game. It doesn't read or write the game's memory, inject anything, send input, or draw over the game. It reads TFT's log and the window mode in TFT's settings file, and records the screen, the same as any screen recorder.

## Requirements

- macOS 26 (Tahoe) or later
- The standalone **Teamfight Tactics** app (`/Applications/Teamfight Tactics.app`). TFT started from the League of Legends client is not detected.
- TFT set to **Windowed** mode: in TFT, Settings → Video → Window Mode → Windowed. In Fullscreen and Borderless, macOS gives the game a Space of its own, and the recording stops whenever you switch away from it.

## Install

There is no download yet; build it from source. The Command Line Tools are enough (`xcode-select --install`):

```sh
git clone https://github.com/ash1day/rekko.git
cd rekko
make install      # builds Rekko.app and copies it to /Applications
```

See [Build from source](#build-from-source) for keeping the screen recording permission across builds.

## First launch

The app lives in the menu bar (the video camera icon); it has no Dock icon. On first launch a **Setup** window lists what it needs and re-checks every couple of seconds, so each item turns green as soon as it is in place:

<img src="docs/images/setup.png" width="520" alt="The Setup window, with all four items checked">

1. **Screen recording** — click *Open System Settings* and turn on Rekko under Privacy & Security → Screen & System Audio Recording. macOS asks you to reopen the app; do so.
2. **Teamfight Tactics** — installed.
3. **TFT in Windowed mode** — read from TFT's settings file, so it shows once TFT has been opened.
4. **TFT's log** — found and readable.

Turn on **Launch at login** there (or in Settings) so no match is missed, and allow notifications when macOS asks: they are how the app tells you a recording could not be made or saved.

The Setup window opens again at launch while screen recording is not allowed, and from Settings → General (*Show Setup Checklist…*) at any time.

## Using it

With **Record TFT Matches Automatically** on (the default), there is nothing to do: play, and the recording is saved when you leave the match. The menu shows the state and how long the current recording has run.

<img src="docs/images/menu.png" width="303" alt="The menu bar menu while idle">

| Menu item | |
|---|---|
| Start Recording / Stop Recording (⌘R) | Record by hand, whether or not a match is on |
| Record TFT Matches Automatically | Start and stop with each match |
| Show *file* in Finder | The last recording; while recording, the folder it is being written to |
| Recent Recordings | The five newest |
| Open Recordings Folder | |
| Show Setup Checklist… | Appears, under a description of the problem, when something keeps matches from being recorded |
| Settings… (⌘,) | |
| Quit | Saves the recording in progress first |

The menu bar icon turns into a warning when something keeps a match from being recorded — TFT's log is missing, TFT is not in Windowed mode, or the last recording failed — and the menu says what it is.

### Settings

<img src="docs/images/settings-recording.png" width="520" alt="Settings, Recording tab: quality and resolution">

- **General** — record automatically, launch at login.
- **Recording** — quality (Standard 10 Mbps, High 16 Mbps, Maximum 30 Mbps) and resolution (up to 1080p, up to 1440p, or the window's native size: 4K on a Retina display). The default is High, up to 1080p. Changes apply from the next recording.
- **Storage** — the recordings folder, and moving old recordings to the Trash to keep the folder under 20–200 GB. Turning this on, or lowering the limit, first says how many recordings would go and asks. Only files this app made are moved, oldest first (with a `.rounds.json` file of the same name, if another tool left one beside a recording), and the space comes back when you empty the Trash.

### Where recordings go

`~/Movies/Rekko/YYYY-MM/YYYY-MM-DD_HHmmss_TFT.mp4` unless you choose another folder. H.264 video and AAC audio (the game's sound only; the microphone is not used).

If the chosen folder is on a drive that is not connected, the recording goes to the default folder instead, and a notification says so.

## Privacy

- The app reads `~/Library/Logs/TFT/TFT.log`. That file also holds account identifiers and other details, but the app uses only the lines where you join and leave a match server, and keeps nothing from them.
- It reads `FullscreenMode` from TFT's `GameUserSettings.ini`, to tell you when TFT is not in Windowed mode. It never writes to TFT's files.
- Recordings stay on your Mac. The app sends nothing anywhere: no analytics, no crash reports, no network requests.
- Its own log is `~/Library/Logs/Rekko/recorder.log`.

## Troubleshooting

**A match was not recorded.** Open *Show Setup Checklist…* and fix anything that isn't green. Make sure *Record TFT Matches Automatically* is on, and that you are playing in the standalone TFT app. If a TFT update changes its log, the menu says the log "no longer reads as expected"; record by hand (⌘R) until the app is updated.

**The video freezes or goes black when I switch apps.** TFT is in Fullscreen or Borderless mode. Switch it to Windowed (see Requirements).

**macOS keeps asking for screen recording permission.** Each build signed differently counts as a new app. Remove the old entry and start over:

```sh
tccutil reset ScreenCapture com.ash1day.rekko
```

**One match became two files.** Resizing the TFT window, or switching it between fullscreen and windowed, changes the size of the picture, which a single video file can't do; the match continues in a second file. Moving the window does not split the file.

**Something else.** Look in `~/Library/Logs/Rekko/recorder.log`, and attach it to an issue.

## Build from source

You need the Swift 6.2 toolchain or later; the Command Line Tools are enough (`xcode-select --install`).

```sh
make app          # build "dist/Rekko.app"
make install      # build and copy to /Applications
make test         # run the tests
swift build       # debug build into .build/debug/ (no launch at login)
```

`make app` signs ad hoc by default. macOS then treats every build as a new app and asks for screen recording permission again. To keep the permission across builds, sign with an identity from your keychain (`security find-identity -v -p codesigning`):

```sh
make install SIGNING_IDENTITY="Apple Development: you@example.com (TEAMID)"
```

`swift scripts/make-icon.swift` redraws the icon (`Resources/AppIcon.icns` and `docs/images/icon.png`).

`scripts/release.sh` builds a release: signed with a Developer ID, notarized, stapled and zipped. The top of the script lists what it needs.

### Testing without a match

The app takes `-tftLogPath` and `-recordingsFolderPath` on the command line, so the whole begin → record → end → save path can be run against a log you write yourself. It records the TFT window, so TFT must be open (any screen works, not a match).

```sh
mkdir -p /tmp/fake && : > /tmp/fake/TFT.log
.build/debug/TFTRecorderApp -tftLogPath /tmp/fake/TFT.log -recordingsFolderPath /tmp/rec
echo '[2026.01.01-00.00.00:000][  0]LogGlobalStatus: Browse Started Browse: "1.2.3.4:7000/Mode_Bootstrap/Bootstrap"' >> /tmp/fake/TFT.log   # starts recording
echo '[2026.01.01-00.10.00:000][  0]LogGlobalStatus: Browse Started Browse: "/Mode_Bootstrap/Bootstrap?closed"' >> /tmp/fake/TFT.log        # stops and saves
```

Run from Terminal, the debug binary uses Terminal's screen recording permission.

### Command line

The same executable has a few subcommands, for testing and diagnosis:

```sh
rekko list                                     # on-screen windows
rekko record --seconds 10 --output test.mp4    # record the TFT window once
rekko record --match safari --seconds 5 --output test.mp4   # any window, by title or app name
rekko watch-log                                # print match starts and ends from TFT.log as they happen
rekko watch-log --once ~/Library/Logs/TFT/TFT-backup-<time>.log   # replay an old log
```

Here `rekko` is `/Applications/Rekko.app/Contents/MacOS/Rekko`, or `.build/debug/TFTRecorderApp` in a source build.

## How it works

- **Match detection.** The standalone client is one process that hosts both the lobby and the match, so whether it is running says nothing about a match. The app reads TFT's log every 5 seconds instead: `Browse Started Browse: "<ip>:<port>/…"` (joining the game server) starts a match, and a browse back to a local map (`"/Mode_Bootstrap/Bootstrap?closed"`) ends it. TFT moves the log to `TFT-backup-<time>.log` on every launch, so a new inode means a new log to read from the top. On launch the app reads the log so far, so it picks up a match that is already on.
- **Capture.** ScreenCaptureKit with a display filter that includes only the TFT app; filters on the window alone stall in the background. The stream is cropped to the TFT window, without its title bar, on whichever display it is on, and follows the window when it moves.
- **Encoding.** `AVAssetWriter` writes H.264 and AAC into fragmented QuickTime segments (`.partN.mov`), so a crash or power cut loses at most the last couple of seconds. When the recording ends the segments are joined, without re-encoding, into the final `.mp4`. Segments left behind by a crash are saved the same way at the next launch.
- **When the system stops the capture.** If macOS stops the stream mid-match (error `-3821`), the recording continues in a new segment and the segments are joined at the end. A stop from the system's screen sharing control (`-3817`) is respected until the next match.

## License

[MIT](LICENSE)
