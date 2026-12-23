# Router

Drag an app onto a speaker, and it plays there. Router is a free, open-source menu bar app for Macs
with more than one speaker. It also does single Chrome tabs.

<img src="docs/drag.gif" width="506" alt="Dragging QuickTime to the living room speaker, then one Chrome tab to the headphones">

## Install

Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/exgota/router/main/install.sh | sh
```

It puts the [latest release](https://github.com/exgota/router/releases/latest) in Applications and
opens it. [Read it first](install.sh) if you like, it is 26 lines.

Or download [Router.dmg](https://github.com/exgota/router/releases/latest/download/Router.dmg) and
double-click Router inside it. I don't pay Apple for a developer certificate, so macOS blocks it the
first time:

1. Press Done.
2. Open System Settings > Privacy & Security and scroll to the bottom.
3. Press Open Anyway, twice, and enter your password.
4. Router opens in the menu bar. Press Move, and it moves itself into Applications.

The Terminal line skips all of that.

You need an Apple silicon Mac with macOS 15 or later. Updates install themselves.

## What it does

- **One row per speaker.** An app's icon sits on the speaker it plays on. Drag it to move it. It
  stays there, also after a restart.
- **Everything else.** This chip stands for every app you never placed. Drag it, and they all move
  along. Drop an app on it to make that app follow again.
- **Volume per speaker, up to 200.** Click a speaker, or an app on it. Up to 100 it is the speaker's own
  volume, the same as in Control Center. 200 is about twice as loud. Monitors that have no volume in
  macOS get one too.
- **Chrome tabs.** Click Chrome to see its tabs, and drag one to its own speaker. Drag it back to
  Chrome's speaker, and it is one of Chrome's tabs again.
- **Unplugging is fine.** The apps on that speaker move to "Everything else", and go back when you
  plug it in again.

Right-click the menu bar icon for Open at Login and Quit.

## What it asks for

- **System Audio Recording**, when you move the first app or go above 100. The sound then passes
  through Router on the way to the speaker. Router records nothing.
- **An extension in Chrome**, only if you want single tabs. Chrome warns that it can read every site.
  It looks for tabs that play, and tells Router their titles and icons.
- **The microphone, for Chrome**, only if the speaker is a headset with a microphone in it. macOS asks
  because Chrome opens the whole headset. Say no if you like, the tab moves anyway.

Nothing about your sound, apps or tabs leaves your Mac. Once a day Router asks GitHub whether there is
a new version.

## Known limits

- Tabs work in Chrome only. Other browsers move as one app.
- A video embedded from another site, or a page without https, can't be moved as a tab. The panel says
  so.
- Some tabs that were open before the extension have to be reloaded once. The panel has a button for it.
- Router has no volume per app. Most apps and sites have their own.
- A monitor that has no volume in macOS is at full volume whenever Router isn't running.
- Two speakers with the same name look the same in the panel, and a Chrome tab can only go to one of them.
- An app that normally plays on a device with more than two channels, like a larger audio interface,
  gets quieter when you move it.
- On macOS 26, a moved app can drop out now and then, usually for less than two seconds, and for up to
  seven if the sound has silent pauses. That is a
  [fault in macOS](https://developer.apple.com/forums/thread/825780) that Router repairs as it happens.
- The first fraction of a second of a freshly opened app can come out of the Mac's own output.
- Bluetooth speakers have a delay, so an app on one is slightly behind an app on a wired one.

## How it works

Apps you never placed are left alone and don't pass through Router, unless you boost their speaker. For
a placed app, a Core Audio process tap silences its normal output and hands the sound to Router, which
plays it on the chosen speaker. Quit Router and everything goes back to the Mac's output.

Chrome plays all tabs from one process, so a tap can't tell them apart. The extension moves a page's
sound with `setSinkId`. Chrome allows that only to pages that may use the microphone, so the extension
gives the page that right for a moment, makes the page wait if it wants the microphone right then, and
takes the right back.

[BUILD.md](BUILD.md) has the details, and how to build, test and release it.

## License

[MIT](LICENSE). The process tap code is adapted from [Fader](https://github.com/pantafive/fader), also
MIT, with [its notice](Sources/RouterCore/Fader/LICENSE).
