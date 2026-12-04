# Changelog

Notable changes to Gapir. Versions follow [Semantic Versioning](https://semver.org/).

## 0.1.0 - 2026-12-04

The first public release.

- Push-to-talk dictation: hold Right Option, speak, release, and the text is typed into the
  focused app. The hotkey can be Right Option, Left Option, Right Command or Fn.
- Offline recognition with [tinyasr](https://github.com/dkaraush/tinyasr): live text while you
  speak, and a full-context pass over the whole recording when you release.
- Uzbek model by default (Latin, Cyrillic, or Latin with Russian words left as they are); the
  other tinyasr models can be downloaded in Settings, or a model file of your own used.
- A floating capsule with a live waveform and transcript that never takes keyboard focus.
  Liquid Glass on macOS 26 and later.
- Typing as keystrokes or by paste with the clipboard put back; optional trailing space;
  apostrophe style; dropping a trailing `...`.
- Menu bar item with the last transcript, Settings, onboarding for permissions and the model,
  launch at login.
- A daily check for a newer version, which only tells you and can be turned off.
- Interface in Uzbek and English.
