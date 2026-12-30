# Building Router

```sh
swift test                      # the board's rules, the first run, the boost and its limiter
scripts/build_application       # build/Router.app, signed
build/Router.app/Contents/MacOS/Router --demo --open        # the panel with pretend speakers and apps
build/Router.app/Contents/MacOS/Router --snapshots FOLDER   # pictures of every state, without a display
```

You need Xcode 26.3 or later. Without the release certificate the app is signed ad hoc. That works,
but macOS then asks for the audio permission again after every build.

| Folder | What is in it |
|---|---|
| `Sources/RouterCore` | The board's rules (`RoutingBoard`), the first run (`FirstRun`), and the Core Audio side (`CoreAudioRouter`) |
| `Sources/RouterCore/Browser` | The app's side of the Chrome extension: setup, relay, messages |
| `Sources/RouterCore/Fader` | Tap code adapted from [Fader](https://github.com/pantafive/fader), MIT licensed |
| `Sources/Router` | The panel, the menu bar icon, updates |
| `Sources/audio_route_check` | Plays silent test tones, measures which speaker they reach, and drives the panel |
| `Resources/Chrome Extension` | The extension: `page.js` runs in pages, `background.js` talks to the app |
| `Packaging` | The picture behind the disk image window. `scripts/draw_disk_image_background.swift` draws it, and `scripts/draw_icon.swift` draws the icon |

## How the sound gets there

A placed app gets a Core Audio process tap, which silences its normal output, and a private aggregate
device that plays the tapped sound on the chosen speaker. Apps nobody placed get neither. Quitting
removes the taps.

Volumes belong to speakers. Up to 100, the slider sets the speaker's own volume in macOS, and nothing
is tapped. Above that the speaker stays at full volume, and one tap takes everything that plays on it,
except for placed apps, whose own taps boost them. Turning the speaker down in macOS ends the boost. A
speaker without a volume in macOS gets all of it from the taps.

A boost adds up to 10 dB, and a limiter that looks 2 ms ahead turns loud peaks down before they would
crackle, so music that is already at full scale gets denser rather than much louder.

For tabs, Chrome starts the app's executable a second time as a relay, which passes messages between
the extension and the running app over a socket only you can open.

- Tabs need no macOS permission. The exception is a speaker that is also a microphone, like some USB
  headsets: when Chrome first opens one, macOS asks about the microphone. The extension tries again
  every few seconds, and the tab moves after either answer.
- When a tab stays behind on the very speaker Chrome is moved away from, a tap would take that tab
  along. In that case the extension moves Chrome's other tabs one by one instead. The tap
  stays until those that play have arrived, or they would be heard from the old speaker meanwhile.
- Chrome checks whether a page may use a speaker each time a player opens it, also for the next track
  and after a pause of about 15 seconds. Without the permission at that moment the player stays silent
  for good. So `page.js` lets every player open on the Mac's own speaker, muted, and the extension moves
  it from there.
- A player takes a few milliseconds to change speakers. Until then Chrome ignores a request to go back
  to where the player still is, so `page.js` repeats a request that came in that time.
- An audio context (Web Audio) loses its speaker as soon as the permission is gone. `page.js` sends its
  sound through a hidden player instead, which keeps it. SoundCloud needs this. Chrome says that such a
  player has moved up to 20 ms before it opens the speaker, so the extension keeps the permission for
  300 ms, and checks after three seconds that the tab can be heard.
- The hidden player would keep the speaker open, and the Mac awake, while the page is paused. So it
  lets go after 20 seconds, as Chrome does by itself.
- What a page set up before the extension came can be out of reach. Then the panel offers to reload the
  tab. It does the same when a tab claims to have moved but Core Audio shows Chrome on another speaker.
- An app update replaces the extension's files, but Chrome keeps running the old ones. The two compare
  versions, and an old extension restarts itself once. So raise the version in `manifest.json` whenever
  the extension changes.

## Checks with real sound

GitHub runs the sound checks on macOS 15 and 26 after every push. To run them yourself
you need a second Mac that nobody is using, with [BlackHole](https://existential.audio/blackhole/) as a
silent speaker. `scripts/copy_to_macbook` copies everything they need.

```sh
./check_routes                  # drags test tones around and measures where they arrive
./check_tabs                    # the same for tabs, with a stand-in browser and without the mouse
./check_handoff                 # what is heard while one tab leaves a browser that was moved
./check_long_play               # leaves both playing on a busy Mac and looks for silence
./check_wake                    # a short sound after the speaker went to sleep
node check_extension.mjs        # the extension in a test Chrome; needs playwright in node_modules
./record_panel                  # a video of the panel with pretend apps
```

## Releasing

1. Raise both versions in `Resources/Info.plist`, and describe the release in `CHANGELOG.md`.
2. Run `scripts/build_release`. It puts the disk image, the update archive, the update feed and their
   checksums into `build/release`, and publishes nothing.
3. Create the GitHub release `vVERSION` with every file from that folder.

Installed copies read `appcast.xml` from the latest release once a day, download the new version, and
install it when Router quits or when someone presses Restart in the panel.

### Signing

`scripts/create_release_keys` made two secrets in `~/.config/router_release`, once:

- **The certificate "Router"**, self-signed. macOS ties the audio permission to it, so with another
  certificate everybody is asked again.
- **The update key.** Installed copies accept only updates signed with it. If it is lost, nobody can
  be updated any more, and if it leaks, someone else can update them. Back the folder up.

Gatekeeper blocks a self-signed download until someone presses Open Anyway in System Settings. To get
rid of that, join the Apple Developer Program, save a login with
`xcrun notarytool store-credentials router`, and change one line in `scripts/release_settings`:

```sh
signing_identity="Developer ID Application: NAME (TEAM)"
```

`scripts/build_release` then also has Apple notarize the app and the disk image. Everybody is asked for
the audio permission once more after that update.

### Testing an update

Build an older version, install it, and point it at a folder on your Mac instead of GitHub:

```sh
DOWNLOAD_ADDRESS=http://127.0.0.1:8765/ scripts/build_release
python3 -m http.server 8765 --bind 127.0.0.1 --directory build/release
defaults write com.exgota.router SUFeedURL http://127.0.0.1:8765/appcast.xml
```

Then choose Check for Updates. Delete the setting afterwards with
`defaults delete com.exgota.router SUFeedURL`.
