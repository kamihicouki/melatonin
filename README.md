# Melatonin

Melatonin is a macOS menu bar app that dims your MacBook’s built-in display to 0% based on rules you choose. It restores your previous brightness when the last active rule stops applying.

[日本語](README.ja.md) · [Downloads](https://github.com/kamihicouki/melatonin/releases) · [Issues](https://github.com/kamihicouki/melatonin/issues)

## Rules

- **When the lid closes.** Applies if the Mac is configured to stay awake with the lid closed.
- **When a selected external display is connected.** Register the monitors you want to use as triggers. Each rule can be enabled independently.

The rules work together. Opening the lid while a registered external display is still connected leaves the display dimmed. The app controls the built-in display and leaves your system’s sleep settings and external display brightness to macOS and your other tools.

## Requirements and downloads

The current build targets Apple silicon MacBooks running macOS 13 or later. Hardware behavior has been tested on an M3 MacBook. The interface ships in English, Japanese, German, Spanish, French, Brazilian Portuguese, Korean, Simplified Chinese, and Traditional Chinese.

The GitHub Releases ZIP is an **ad hoc-signed developer preview** without Apple notarization. You can also [build the app locally](#build-from-source). Melatonin’s current hardware brightness backend uses macOS’s private DisplayServices framework and is intended for development and distribution independently of the Mac App Store.

## Build from source

On a Mac with Xcode Command Line Tools installed:

```sh
./test.zsh
./build-local.zsh ./build
open ./build/Melatonin.app
```

For Xcode, open `Melatonin.xcodeproj`. The source, artwork and translations are available under the [MIT license](LICENSE). See the [localized setup and product copy](Docs/Release-copy.md) for additional languages.

See [distribution](Docs/Distribution.md) for the GitHub and Mac App Store release workflows (Japanese).
