# Changelog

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
