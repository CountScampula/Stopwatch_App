<p align="center">
  <img src="assets/AppIcon.png" width="160" alt="Stoppuhr app icon">
</p>

<h1 align="center">Stoppuhr</h1>

<p align="center">
  A simple stopwatch and timer for macOS.<br>
  Native SwiftUI app · macOS 12 or later · Apple Silicon &amp; Intel<br>
  Plus a portable version for Windows and Linux (a single HTML file)
</p>

<p align="center">
  <a href="https://github.com/CountScampula/Stopwatch_App/releases/latest/download/Stoppuhr.dmg"><b>⬇︎ macOS (DMG)</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/CountScampula/Stopwatch_App/releases/latest/download/Stoppuhr-portabel.zip"><b>⬇︎ Windows / Linux (portable ZIP)</b></a>
</p>

---

## Features

- **Stopwatch** with a dial: a seconds ring with tick marks and a glowing dot, total time and the current lap. Lap times come with bars for comparison; the fastest lap is marked green ▲, the slowest red ▼.
- **Multiple timers with full-screen view**. Run up to 12 timers at once, each with its own label, duration, color and icon, for example one per group on a projector. Each card drains like a glass of liquid as time runs out. A finished timer flashes red until you acknowledge it.
- **Timer (countdown)** with a ring that shifts from green to orange to red and pulses in the last 10 seconds. Set the duration by dragging on the ring, with preset chips or recently used durations; the timer also shows when it will finish.
- **Accent colors** (orange, blue, green, purple, rosé, graphite) with an optional colored glow behind the glass, icon buttons with spring animations and haptic feedback on Force Touch trackpads.
- **Alarm**: when the time is up you get an alarm sound (selectable, optionally repeated) and a notification if the app is in the background.
- **Floating mini window** as a slim capsule, either with a progress ring or with the whole capsule filling up and draining (selectable). Its buttons appear when the mouse hovers over it. Stays on top of all other windows, on every desktop and above full-screen apps. Clicking it does not take focus away from the app you are working in.
- **Menu bar icon** with the running time next to it. Left-click opens the clock as a popover, right-click opens a menu, for example to start a timer quickly.
- **Minimize to the menu bar** instead of the Dock. If you like, you can hide the Dock icon completely.
- **Design inspired by Apple's Liquid Glass**. On macOS 26 the app uses the real Liquid Glass material for buttons, cards and the mini window, while older macOS versions get a frosted-glass look. The windows are translucent. The portable version recreates the style in CSS.
- **Appearance**: System, Light or Dark.
- **Automatic updates** via [Sparkle](https://sparkle-project.org).

The user interface is in German.

## Installation

1. Download `Stoppuhr.dmg` from the [latest release](https://github.com/CountScampula/Stopwatch_App/releases/latest).
2. Open the DMG and drag **Stoppuhr** into the **Applications** folder.
3. The app is not notarized by Apple, so macOS blocks it on first launch. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the message about Stoppuhr. You only need to do this once.

After that, the app checks for updates once a day and installs them after asking you. To check manually, choose **Stoppuhr → Nach Updates suchen …** (Check for Updates).

## Portable version (Windows, Linux, any browser)

`web/Stoppuhr.html` is the whole app in a single HTML file that works offline. No installation and no admin rights are needed, so it can live on a USB stick or in a cloud folder.

1. Download [`Stoppuhr-portabel.zip`](https://github.com/CountScampula/Stopwatch_App/releases/latest/download/Stoppuhr-portabel.zip) and unzip it.
2. **Windows:** double-click `Stoppuhr starten.cmd`. It opens the stopwatch in Microsoft Edge or Google Chrome as its own app window (no tabs, no address bar). If Windows SmartScreen appears, click **More info → Run anyway**.
   **Linux / Mac:** open `Stoppuhr.html` in Chrome, Edge, Brave or Firefox.

It has the same core features as the Mac app: stopwatch with laps, timer with alarm sound and notifications, System/Light/Dark appearance, and the same keyboard shortcuts.
The **floating mini window** uses the browser's Document Picture-in-Picture API and stays on top of all other windows. It only works in Chrome and Edge.
There is no tray icon. Settings and the running state are stored in the browser on each computer.

Changes to `web/` are uploaded to the latest release automatically by `.github/workflows/web-release.yml`, without a new Mac release.

## Keyboard shortcuts

| Key   | Action                       |
|-------|------------------------------|
| Space | Start / stop                 |
| L     | Lap                          |
| R     | Reset                        |
| T     | Switch stopwatch / timer     |
| M     | Show / hide mini window      |
| ⌘,    | Settings                     |
| ⌘1    | Main window                  |
| ⌘2    | Timer board (multiple timers) |
| ⌘N / ⌘↩ / ⌃⌘F | Timer board: new timer / start or pause all / full screen |
| ⌘Q    | Quit                         |

## Build from source

You need the Xcode Command Line Tools. A full Xcode installation is not required.

```sh
xcode-select --install
```

Clone the repository and build the app:

```sh
git clone https://github.com/CountScampula/Stopwatch_App.git
cd Stopwatch_App
./build.sh
open Stoppuhr.app
```

`build.sh` downloads the Sparkle framework into `vendor/` on the first run, compiles a universal binary (arm64 + x86_64), assembles `Stoppuhr.app` and signs it ad hoc for your own Mac.

Optional arguments:

```sh
./build.sh 1.4.0        # build with version number 1.4.0
./build.sh 1.4.0 dmg    # additionally create Stoppuhr.dmg
```

A self-built app still points to this repository's update feed. Updates will replace it with the official release build.

## Releasing a new version

1. Increase the version number in the `VERSION` file (for example `1.4.0`).
2. Commit and push to `main`.

The GitHub Actions workflow in `.github/workflows/release.yml` then builds the app, creates the DMG, signs it with the Sparkle key (repository secret `SPARKLE_PRIVATE_KEY`) and publishes a release with `Stoppuhr.dmg` and `appcast.xml`. Installed apps find the update via
`https://github.com/CountScampula/Stopwatch_App/releases/latest/download/appcast.xml`.

Each release needs a higher version number than the previous one.

## Project structure

| Path                            | Contents                                        |
|---------------------------------|-------------------------------------------------|
| `Stoppuhr.swift`                | The whole app (SwiftUI + AppKit)                |
| `build.sh`                      | Builds the app bundle and, optionally, the DMG  |
| `assets/`                       | App icon (PNG and SVG source)                   |
| `scripts/make_appcast.py`       | Signs the DMG and writes the Sparkle appcast    |
| `.github/workflows/release.yml` | Release workflow                                |
| `web/`                          | Portable version (HTML + Windows launcher)      |
| `.github/workflows/web-release.yml` | Uploads the portable version to the latest release |
| `VERSION`                       | Current version number                          |
