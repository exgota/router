<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Router app icon">
</p>

<h1 align="center">Router</h1>

<p align="center">
  Drag-and-drop audio routing for macOS
</p>

<p align="center">
  <a href="https://github.com/exgota/router/releases/latest"><img src="https://img.shields.io/github/v/release/exgota/router?style=flat-square&label=release&labelColor=171d19&color=6a55dc" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-2d3430?style=flat-square&labelColor=171d19" alt="macOS 15+ Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2d3430?style=flat-square&labelColor=171d19" alt="MIT License"></a>
</p>

<p align="center">
  <img src="docs/drag.gif" width="506" alt="Dragging apps and a Chrome tab to different speakers, then boosting a speaker past 100 in Router">
</p>

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/exgota/router/main/install.sh | sh
```

Installs the [latest release](https://github.com/exgota/router/releases/latest) into Applications and opens it ([read `install.sh`](install.sh), 26 lines). Updates install automatically.

Requires macOS 15 or later on Apple silicon. Single-tab routing works in Chrome; other browsers move as one app.

<details>
<summary>Manual download (Router.dmg)</summary>

Download [Router.dmg](https://github.com/exgota/router/releases/latest/download/Router.dmg) and double-click **Router** inside it. Because Router is self-signed without a paid Apple Developer certificate, macOS blocks the first launch:

1. Click **Done** on the warning dialog.
2. Open **System Settings > Privacy & Security** and scroll to the bottom.
3. Click **Open Anyway** twice and enter your password.
4. Router opens in the menu bar. Click **Move** so it can copy itself into Applications.

The Terminal install command above skips these steps.

</details>

## Features

Pretty self-explanatory from the GIF:

- **Drag to route:** Drop any app (or click Chrome to drag a single tab) onto a speaker. Layouts persist across restarts and unplugs.
- **Default:** Drag the `Default` chip to change macOS's default output, or drop an app back onto it.
- **Per-speaker volume (0–200%):** Click a speaker or app for its slider. 0–100 controls macOS volume; 100–200 boosts up to +10 dB with a peak limiter.

Right-click the menu bar icon for **Open at Login** and **Quit**.

## Privacy and permissions

- **System Audio Recording:** Asked once, the first time you move an app or boost past 100%.
- **Chrome extension (optional):** Needed only for per-tab routing.
- **Chrome microphone prompt:** Appears only when moving a tab to a headset with a mic; you can deny it and the tab still moves.

No telemetry, no audio saved, and nothing leaves your Mac.

<details>
<summary>Known limits &amp; troubleshooting</summary>

- **macOS 26 audio dropouts:** On macOS 26, a moved app can briefly drop out (usually under two seconds, or up to seven when audio has silent pauses). This is a [macOS bug](https://developer.apple.com/forums/thread/825780) that Router detects and repairs automatically.
- **Embedded and non-HTTPS players in Chrome:** Videos embedded from another domain or pages without HTTPS cannot be moved as individual tabs. The panel notes this on the tab row.
- **Monitors without hardware volume:** Displays that have no volume control in macOS return to full volume whenever Router isn't running. Turn on **Open at Login** from the menu bar icon if you use Router to keep a monitor quiet.
- **Two speakers with the same name in Chrome:** Router labels duplicate speakers separately in the panel and routes apps to each one, though Chrome's audio API matches outputs by name, so single Chrome tabs can only target one of them.

</details>

## How it works

Moved apps run through a Core Audio process tap while unplaced apps stay untouched unless you boost their speaker; quit Router and everything returns to your Mac's default output. For Chrome, the optional extension routes individual tabs with `setSinkId` while holding any microphone requests during the switch.

See [BUILD.md](BUILD.md) for architecture details, building from source, and tests.

## License

[MIT](LICENSE). The process tap code is adapted from [Fader](https://github.com/pantafive/fader) (MIT, see [its license notice](Sources/RouterCore/Fader/LICENSE)).
