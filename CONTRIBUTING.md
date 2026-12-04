# Contributing to Gapir

Thanks for wanting to help. Bug reports, fixes, translations and new ideas are all welcome.

## Reporting a bug

Open an issue and say:

- your Mac (chip) and macOS version, and the Gapir version (menu bar › About Gapir);
- what you did, what you expected, and what happened instead;
- for typing problems: which app the text was going into, and whether Settings › General ›
  typing method was keystrokes or paste;
- for recognition problems: the model and language, and roughly what you said. Do not attach
  recordings of anything private.

Wrong words in the transcript usually come from the model, not from Gapir: those are best
reported to [tinyasr](https://github.com/dkaraush/tinyasr).

## Setting up

Follow [Building from source](README.md#building-from-source). Two things to know:

- `Gapir.xcodeproj` is generated and not committed. Change `project.yml` and run
  `xcodegen generate`; anything changed in Xcode's project editor is lost on the next run.
- Run `scripts/setup-signing.sh` once, or macOS forgets the app's permissions on every rebuild.

## Before you open a pull request

```sh
xcodebuild -project Gapir.xcodeproj -scheme Gapir -derivedDataPath build test
scripts/check-strings.py
```

Both must pass, and the build should have no warnings. Then try the change in the running
app. The debug launch arguments in the README (`--demo-capsule`, `--selftest`,
`--show-settings`) show most of the interface without a microphone or permissions; typing into
other apps has to be tried by hand.

Keep a pull request to one change, and say in its description what you tested and how.

## Conventions

- **Swift 6 with strict concurrency.** Interface and state live on the main actor; audio and
  recognition never do. Do not silence the compiler with `@unchecked Sendable` or
  `nonisolated(unsafe)` without a comment that says why it is safe.
- **No third-party Swift dependencies.** Ask in an issue first if you think one is needed.
- **Logic apart from the system.** What can be decided without the system (the hotkey state
  machine, text processing, the transcript strip) is plain code with unit tests; the files that
  touch event taps, audio and windows stay thin.
- **Comments say why**, not what the next line does.

### Interface text

The source language of the interface is Uzbek in the new Latin alphabet: `ö ğ ş ç`, and `ʼ`
for the tutuq belgisi (not `oʻ gʻ sh ch`). The Uzbek text is the key in
`Gapir/Resources/Localizable.xcstrings`; every key needs an English translation there.
`scripts/check-strings.py` reports strings that have none, entries no code uses any more, and
translations whose format specifiers differ.

### The capsule

The capsule must never take keyboard focus or catch a click, whatever state it is in.
`--demo-capsule` prints where focus is at each step: the frontmost app must not change and
`gapirActive` must stay `false`.

Motion should be calm: one thing moves at a time, text never bounces, and everything has a
plain fade for Reduce Motion.

## License

Gapir is GPL-3.0-or-later. By contributing you agree that your contribution is distributed
under the same license. New source files start with

```swift
// SPDX-License-Identifier: GPL-3.0-or-later
```
