# Speaker Router

A menu bar app for the Mac that sends each app's sound to the speaker you drop it on.

- Each row is a speaker. Drag an app to a row and it plays there from then on, also after a restart.
- "Everything else" is the Mac's own output. Drag it, and every app you never placed goes along.
  Drop an app on it to make that app follow it again.
- Click an app or a speaker for its volume.
- Unplug a speaker and its apps move to "Everything else". Plug it back in and they return.
- Right-click the menu bar icon for Open at Login and Quit.

Needs macOS 15 or later and the System Audio Recording permission, which macOS asks for the first
time an app is moved. Nothing is recorded or sent anywhere.

## How it works

Apps nobody placed are left alone and never pass through this app. For a placed app, a Core Audio
process tap silences its normal output and hands its sound to this app, which plays it on the chosen
speaker through a private aggregate device. Quitting removes the taps, so everything goes back to the
Mac's output.

| Folder | What is in it |
|---|---|
| `Sources/SpeakerRouterCore` | The board's rules (`RoutingBoard`), and the Core Audio side of it (`CoreAudioRouter`) |
| `Sources/SpeakerRouterCore/Fader` | Tap code adapted from [Fader](https://github.com/pantafive/fader), MIT licensed |
| `Sources/SpeakerRouter` | The panel and the menu bar icon |
| `Sources/audio_route_check` | Plays silent test tones, measures which speaker they reach, and drives the panel with the mouse |

## Working on it

```sh
swift test                      # the board's rules
scripts/build_application       # build/Speaker Router.app, signed
scripts/copy_to_macbook         # then, on the MacBook, in ~/Developer/speaker_router_test:
./check_routes                  # drags test tones around and measures where they arrive
./record_panel                  # a video of the panel with pretend apps
```

`SpeakerRouter --demo --open` opens the panel with pretend speakers and apps. `--snapshots FOLDER`
draws its states to pictures.

## Known limits

- A browser moves as one app, not tab by tab.
- The first fraction of a second of a freshly launched app can come out of the Mac's own output.
- Bluetooth speakers have a delay, so an app on one is slightly behind an app on a wired one.
