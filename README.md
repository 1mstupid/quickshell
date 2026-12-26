# Quickshell desktop shell

A Quickshell desktop shell in QML, for NixOS.

## Credits

- **Lyrics widget** (`widgets/lyrics/`, `widgets/lyrics/LyricsMath.js`): adapted from
  [sekaipop](https://github.com/blapples/sekaipop) by blapples, GPL-3.0. `LyricsMath.js` is its
  lyric timing maths, and `LyricsLine.qml` and `LyricsWidget.qml` follow its stack, sung-colour
  and marker design. The word stickers, diamonds and bursts (`LyricsWord.qml`, `DiamondDot.qml`,
  `Burst.qml`), the lrclib fetch and the wiring to this shell are written for this repository.
  Because this code is GPL-3.0, the repository is licensed under GPL-3.0 as well (see `LICENSE`).
- **Emoji shortcodes** (`widgets/app_launcher/EmojiData.js`): generated from
  [gemoji](https://github.com/github/gemoji) by GitHub (MIT); its notice is in the file.

## Licence

This repository is licensed under the GNU General Public License v3.0 (see `LICENSE`).
