# Changelog

## 0.2.2

- When a moved app had been quiet for half a minute, the beginning of its next sound was cut off. Short
  sounds like notifications started with a click. They now play in full.

## 0.2.1

- With Chrome on another speaker, dragging one tab back to the Mac's own speaker took the other tabs
  along for a moment. They stay where they are now.
- If one of those other tabs was open before the extension, nothing moves, and that tab has a Reload
  first button. It reloads the tab and then moves the one you dragged.
- Moving an app away from a multi-channel audio interface (more than two channels) now keeps its full
  loudness instead of dropping in level during stereo mixdown.
- Speakers that share the same name are now labeled separately in the panel (by connection kind when
  they differ, or numbered in stable order) and route apps independently.
- Renamed the "Everything else" chip to "Default" so it takes less room on the default speaker row.

## 0.2.0

- Volume now belongs to speakers, from 0 to 200. Up to 100 it is the speaker's own volume in macOS, and
  above that Router boosts it. Monitors without a volume get one. The volume per app and per tab is gone.
- Chrome tabs keep playing on their speaker with the next track and after a pause. Before, they went
  silent. SoundCloud works.
- A tab that can't be moved because it was open before the extension has a Reload button.
- A tab on the same speaker as Chrome stays inside Chrome's icon.
- App icons have no light border any more.
- A long list of Chrome tabs no longer runs off the screen: the ones that play come first.
- A Mac without any speaker gets a message instead of an empty panel.

This version comes with a new Chrome extension. Click Chrome in Router and press Set up to replace the
old one.

## 0.1.1

- On macOS 26, a moved app or tab could go silent after a while, until you reopened Router. The fault is
  in macOS. Router now notices within about two seconds and brings the sound back.

## 0.1.0

The first public version.
