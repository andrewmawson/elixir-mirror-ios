# Elixir Mirror (iOS)

SwiftUI app that mirrors the M-VAVE FM-1 screen (running the Elixir firmware with the screen-mirror patch, https://github.com/dmajka/elixir/pull/5) over USB-C using CoreMIDI SysEx.

## Build
1. Open `ElixirMirror.xcodeproj` in Xcode.
2. Set your signing team and bundle ID.
3. Run on an iPhone or iPad with USB-C and plug in the FM-1.

The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`xcodegen generate`).

Tap the screen to hide or show the controls.
