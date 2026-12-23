# Speaker Router

A menu bar app for the Mac that sends each app's sound to the speaker you drop it on.

- Each row is a speaker. Drag an app to a row and it plays there from then on, also after a restart.
- "Everything else" is the Mac's own output. Drag it, and every app you never placed goes along.
  Drop an app on it to make that app follow it again.
- Click an app for its volume. 100 is the sound as it is and sits in the middle; up to 200 boosts it,
  which is about twice as loud. Click a speaker for the speaker's own volume, which ends at 100.
- Click Chrome to see its tabs, and drag one onto another speaker. It stays there until the tab is
  closed. Drop it on Chrome's row to put it back.
- Unplug a speaker and its apps move to "Everything else". Plug it back in and they return.
- Right-click the menu bar icon for Open at Login and Quit.

Needs macOS 15 or later and the System Audio Recording permission, which macOS asks for the first
time an app is moved. Nothing is recorded or sent anywhere.

## How it works

Apps nobody placed are left alone and never pass through this app. For a placed app, a Core Audio
process tap silences its normal output and hands its sound to this app, which plays it on the chosen
speaker through a private aggregate device. Quitting removes the taps, so everything goes back to the
Mac's output.

A volume other than 100 needs such a tap too. A boost adds up to 10 dB, and a limiter that looks 2 ms
ahead turns loud peaks down before they would crackle, so music that is already at full scale gets
denser rather than much louder.

Chrome plays all tabs from one process, so a tap cannot tell them apart. For tabs there is a Chrome
extension, which the app sets up from Chrome's row ("Set up"). It tells the app which tabs play, and
moves a page's sound with `setSinkId`. Chrome shows a page other speakers only while that page may
use the microphone, so the extension allows that for the moment it takes, makes the page wait if it
wants the microphone right then, and removes its setting again. Chrome itself needs macOS's
microphone permission for the same reason. App and extension talk through a relay: Chrome starts this
app's executable a second time, and that one passes messages on over a socket only you can open.

When a tab stays behind on the very speaker Chrome is moved away from, a tap would take that tab
along. In that case the extension moves Chrome's other tabs one by one instead.

A page cannot make itself louder than it is. To boost a tab, a tap boosts everything Chrome plays on
that tab's speaker, and other tabs there are turned down in their page by the same amount.

| Folder | What is in it |
|---|---|
| `Sources/SpeakerRouterCore` | The board's rules (`RoutingBoard`), and the Core Audio side of it (`CoreAudioRouter`) |
| `Sources/SpeakerRouterCore/Browser` | The app's side of the Chrome extension: setup, relay, messages |
| `Resources/Chrome Extension` | The extension: `page.js` runs in pages, `background.js` talks to the app |
| `Sources/SpeakerRouterCore/Fader` | Tap code adapted from [Fader](https://github.com/pantafive/fader), MIT licensed |
| `Sources/SpeakerRouter` | The panel and the menu bar icon |
| `Sources/audio_route_check` | Plays silent test tones, measures which speaker they reach, and drives the panel with the mouse |

## Working on it

```sh
swift test                      # the board's rules, the boost and its limiter
scripts/build_application       # build/Speaker Router.app, signed
scripts/copy_to_macbook         # then, on the MacBook, in ~/Developer/speaker_router_test:
./check_routes                  # drags test tones around and measures where they arrive
./check_tabs                    # the same for tabs, with a stand-in browser and without the mouse
node check_extension.mjs        # the extension in a test Chrome; needs playwright in node_modules
./record_panel                  # a video of the panel with pretend apps
```

`SpeakerRouter --demo --open` opens the panel with pretend speakers and apps. `--snapshots FOLDER`
draws its states to pictures.

## Known limits

- Tabs work in Chrome only. Other browsers move as one app.
- A video embedded from another site cannot be moved as a tab. The panel says so.
- A few pages make sound without a player (Web Audio). A tab like that cannot be turned down on its
  own, and is boosted along with a boosted tab on the same speaker.
- The first fraction of a second of a freshly launched app can come out of the Mac's own output.
- Bluetooth speakers have a delay, so an app on one is slightly behind an app on a wired one.
