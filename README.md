<p align="center">
  <img src="Gapir/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="Gapir icon">
</p>

<h1 align="center">Gapir</h1>

<p align="center">
  Push-to-talk dictation for macOS that never leaves your Mac.<br>
  Hold a key, speak, release: what you said is typed into whatever window is focused.
</p>

<p align="center">
  <a href="https://github.com/dilkhushvakhabov/gapir/releases/latest"><img src="https://img.shields.io/github/v/release/dilkhushvakhabov/gapir?label=download&color=7B4FE0" alt="Latest release"></a>
  <a href="https://github.com/dilkhushvakhabov/gapir/actions/workflows/ci.yml"><img src="https://github.com/dilkhushvakhabov/gapir/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-555555" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue" alt="GPL-3.0-or-later"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.uz.md">Özbekça</a>
</p>

<p align="center">
  <img src="docs/capsule.png" width="720" alt="The Gapir capsule while listening, while recognizing, and when the text has been typed">
</p>

Gapir (Uzbek for "speak") is a small menu bar app. Speech recognition is done by
[tinyasr](https://github.com/dkaraush/tinyasr), which runs entirely on your Mac: no account,
no server, no audio sent anywhere.

- **Uzbek first.** The default model writes Uzbek in Latin, in Cyrillic, or in Latin with
  Russian words left as they are. The other tinyasr models (English, Russian, Ukrainian and
  more) can be picked in Settings.
- **Works in every app.** The text is typed as keystrokes, or pasted when it is long, into
  whatever has keyboard focus.
- **Out of the way.** Nothing is on screen until you hold the key. The capsule never takes
  keyboard focus and never catches a click.
- **Private.** Gapir uses the network for two things only: downloading a model when you ask
  for it, and keeping itself up to date from GitHub (which you can turn off).
- **Updates itself.** A new version is downloaded and checked in the background; one click
  installs it and brings Gapir back.
- **Native.** Swift 6, SwiftUI and AppKit, no third-party Swift dependencies. Liquid Glass on
  macOS 26 and later, a material blur before.

## Install

1. Download `Gapir-x.y.z.dmg` from the [latest release](https://github.com/dilkhushvakhabov/gapir/releases/latest).
2. Open it and drag **Gapir** to **Applications**.
3. Start Gapir. Onboarding asks for the permissions it needs and downloads the Uzbek model
   (34 MB).

Requires a Mac with Apple Silicon and macOS 14 or later. Releases are signed with a
Developer ID and notarized by Apple.

## Using it

1. Hold **Right Option**. After 150 ms a capsule appears at the bottom of the screen. The
   microphone is only ever open while the key is down.
2. Speak. The capsule shows the text as it is recognized.
3. Release. The whole recording is recognized once more with full context, and that text is
   typed into the focused app.

Esc while holding cancels. Pressing any other key, or clicking before anything was recognized,
cancels silently, so Option+letter and Option-click keep working as usual. Holds shorter than
0.3 s are ignored; a recording stops by itself after 120 s.

The menu bar icon shows the state, and its menu holds the last transcript (click to copy),
Settings, About and Quit.

<p align="center">
  <img src="docs/onboarding.png" width="330" alt="Onboarding: the welcome page">
  &nbsp;
  <img src="docs/settings.png" width="330" alt="Settings: General">
</p>

### Settings

| | |
| --- | --- |
| Hotkey | Right Option, Left Option, Right Command or Fn |
| Typing | Keystrokes, or paste (the clipboard is put back afterwards). Text over 300 characters is always pasted |
| Text | A space after the text; apostrophe style; dropping a trailing `...` |
| Model | Download another model or use your own file; which scripts to recognize; beam search on or off |
| Capsule | At the bottom above the Dock, or at the top near the notch |
| Interface | Uzbek or English; launch at login |
| Updates | A daily check for a newer version, on by default. A new version is downloaded and checked, then Gapir asks: “Install and Relaunch” or “Later” |

### Uzbek spelling

The Uzbek model writes the new Latin alphabet: `ö ğ ş ç` (and `ʼ` for the tutuq belgisi).
Gapir types that exactly as it is. Settings › Text can change the apostrophe only (keep it,
`ʻ` U+02BB, or ASCII `'`), and can drop the `...` the model puts at the end of a sentence that
was cut off.

## Permissions and privacy

| Permission | Why | Without it |
| --- | --- | --- |
| Microphone | Recording while the key is held | The capsule says so; nothing is recorded |
| Accessibility | Typing the text, and listening for the hotkey | The hotkey is not seen. If only typing fails, the text is left on the clipboard |
| Input Monitoring | Only if the hotkey is still not seen with Accessibility granted | - |

Onboarding walks through them on first launch, and Settings › Permissions shows their state
live. A permission granted while Gapir runs takes effect at once, without a restart.

What Gapir keeps: your settings, and the downloaded models in
`~/Library/Application Support/Gapir/models/`. Recordings exist only in memory, and so does the
last transcript, until you quit. There is no analytics.

Once a day Gapir asks GitHub for the number of the latest release, and downloads that release
when it is newer. The requests say nothing about you or your Mac. Nothing is installed without
asking, and Settings › General turns all of it off.

A downloaded version is installed only if macOS confirms that it is Gapir, unchanged, signed
with the same Developer ID as the copy that is running. If the installed copy cannot replace
itself (it was built from source, or sits in a folder you may not write to), it only tells you
about the new version and opens its page.

## Building from source

Requirements: Xcode 26 or later (the macOS 26 SDK, for Liquid Glass),
[XcodeGen](https://github.com/yonaskolb/XcodeGen), and Rust with the Apple Silicon target.

```sh
brew install xcodegen
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh   # if Rust is not installed
rustup target add aarch64-apple-darwin

git clone --recurse-submodules https://github.com/dilkhushvakhabov/gapir.git
cd gapir
scripts/setup-signing.sh        # optional, see below
xcodegen generate
open Gapir.xcodeproj            # then Run
```

Or from the command line:

```sh
xcodebuild -project Gapir.xcodeproj -scheme Gapir -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Gapir.app
```

The Xcode project is generated from `project.yml` and is not committed. Its `TinyASR` target
runs `scripts/build-tinyasr.sh`, which builds the Rust library with
`cargo build --release --features c-api --target aarch64-apple-darwin` and stages
`libtinyasr.a`, `tinyasr.h` and a module map in `Vendor/tinyasr-build/`, so that Swift can
`import TinyASR`.

macOS ties permission grants to the app's code signature. An ad-hoc signed development build
gets a new signature on every rebuild and loses them each time: run `scripts/setup-signing.sh`
once to sign development builds with your own Apple Development certificate instead.

### Models

Models are not in this repository. On first run Gapir downloads the selected one and the
Silero VAD from the tinyasr repository, at the revision the submodule is pinned to, checks
their SHA-256 and unpacks them to `~/Library/Application Support/Gapir/models/`.
Settings › Model can download another model or use a `.tzf` / `.tzf.gz` file of your own.

### Checking that it works

```sh
# Unit tests (hotkey state machine, text processing, transcript strip, versions, gzip, tinyasr JSON, catalog)
xcodebuild -project Gapir.xcodeproj -scheme Gapir -derivedDataPath build test

# Every string in the code has an English translation (run after a build)
scripts/check-strings.py

# The tinyasr binding alone, on audio files
xcodebuild -project Gapir.xcodeproj -scheme gapir-cli -derivedDataPath build build
M="$HOME/Library/Application Support/Gapir/models"
build/Build/Products/Debug/gapir-cli --model "$M/uz.tzf" --vad "$M/silero_vad.onnx" --lang uz-Latn recording.wav
```

Debug builds of the app also take these launch arguments (run the binary inside the bundle,
`build/Build/Products/Debug/Gapir.app/Contents/MacOS/Gapir`):

| Argument | What it does |
| --- | --- |
| `--selftest recording.wav` | Runs the file through the real pipeline (model download and load, live recognition, final pass, capsule) with no microphone, hotkey or typing; prints the text, the release-to-text time, memory and idle CPU |
| `--demo-capsule` | Plays every capsule state with a made-up voice and prints where keyboard focus is. Add `--demo-hold listening\|processing\|done\|nospeech\|cancelled\|error`, `--demo-top`, `--demo-appearance light\|dark`, `--legacy-surface` |
| `--show-settings`, `--settings-tab 0…3`, `--show-about`, `--onboarding-step 0…5`, `--no-onboarding` | Open or skip windows at launch |
| `--check-update` | Asks GitHub for the latest release once, prints the answer and quits. `--pretend-version 0.0.1` sets the version it compares against |
| `--self-update` | Lets this development build update itself and checks at launch, to try the updater out: run it on a **copy** of the app, with `--pretend-version`. `--install-update` installs without asking, `--update-from file.dmg` takes the update from a file, `--verify-update Some.app` only says whether that app would be accepted |

Typing into other apps has to be tried by hand: hold the key in TextEdit, Notes, Safari,
Chrome, VS Code, Telegram and Terminal.

### Releasing

```sh
scripts/release.sh --local   # Release build and DMG, signed as in development, not notarized
scripts/release.sh           # Developer ID signing, DMG, notarization, stapling
```

The full release needs a Developer ID Application certificate and a `notarytool` keychain
profile; the top of the script says how to create one. The app is not sandboxed (event taps and
posting keystrokes do not work in the sandbox) and uses the Hardened Runtime with the
audio-input entitlement.

To publish a version: raise `MARKETING_VERSION` in `project.yml`, add it to `CHANGELOG.md`,
run `scripts/release.sh`, then

```sh
gh release create v0.1.1 dist/Gapir-0.1.1.dmg --title "Gapir 0.1.1" --notes "…"
```

The tag must be `v` and the version, and the disk image must keep the name the script gave it
(`Gapir-0.1.1.dmg`): installed copies find the release by the tag and download exactly that
file. They look at the repository named by `GapirRepository` in `project.yml`; a fork puts its
own there, and its copies then accept only updates signed by the fork's own team.

## How it is put together

```
Gapir/
  App/          GapirApp, AppDelegate, AppState (state machine), AppSettings, DictationController
  Hotkey/       HotkeyStateMachine (pure logic), HotkeyMonitor (listen-only CGEventTap)
  Audio/        AudioRecorder (AVAudioEngine → 16 kHz mono Float32), LevelMeter
  ASR/          ASREngine (tinyasr wrapper), TranscriptionService (actor), ModelManager,
                ModelCatalog, Gzip
  Output/       TextInjector (keystrokes or paste), TextPostProcessor, TextChunker
  Permissions/  PermissionsManager
  Updates/      UpdateChecker (daily look at GitHub releases), UpdateInstaller, UpdatePackage
                (download, check, replace), CodeSignature, ReleaseVersion
  UI/           CapsulePanel, CapsuleView, WaveformView, TranscriptTicker, MenuBarController,
                SettingsView, OnboardingView, AboutView
  Resources/    Localizable.xcstrings, InfoPlist.xcstrings, Assets
Tools/gapir-cli/  command-line check of the binding
Tests/GapirTests/
Vendor/tinyasr    (submodule), Vendor/tinyasr-build (generated)
scripts/          build-tinyasr.sh, setup-signing.sh, release.sh, check-strings.py, make-icon.swift
```

`AppState` moves through `idle → arming → listening → processing → done / noSpeech /
cancelled / error → idle`. Audio and recognition never run on the main thread: tinyasr lives
in an actor on its own serial queue.

Where tinyasr differs from what one might expect:

- Its results are JSON events (`commit`, `partial`, `language`, `eou`), decoded in `ASREngine`.
- The streaming session shows text while you speak; the final text comes from its separate
  file API, which sees the whole recording at once.
- Models ship gzip-compressed, and a Silero VAD file is needed next to the recognizer.
- The `uz` model also lists `en`, which it was not trained for; Gapir hides it.
- The recognizer needs a little silence before the first word, so every recording starts
  with 200 ms of it.

## Contributing

Bug reports and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). What changed
between versions is in [CHANGELOG.md](CHANGELOG.md).

## License

Copyright © 2026 dilkhushvakhabov.

Gapir is free software under the **GNU General Public License, version 3 or later**
(GPL-3.0-or-later); see [LICENSE](LICENSE).

It is built on [tinyasr](https://github.com/dkaraush/tinyasr) by dkaraush and its models,
which are GPL-3.0-or-later as well. The Uzbek model was trained in collaboration with
[kotib.ai](https://kotib.ai/). Voice activity detection is
[Silero VAD](https://github.com/snakers4/silero-vad) (MIT). The models were trained mostly on
[YODAS v3](https://huggingface.co/datasets/espnet/yodas3) (CC BY 3.0).
