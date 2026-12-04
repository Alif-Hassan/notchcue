<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="NotchCue app icon">
</p>

<h1 align="center">NotchCue</h1>

<p align="center">
  A teleprompter that sits in your notch.<br>
  <a href="https://github.com/Alif-Hassan/notchcue/releases/latest"><b>Download for macOS</b></a>
</p>

NotchCue puts your script right under the camera, in the notch at the top of your Mac's screen. Your eyes stay up while you read, so on a call or in a recording you look at the person, not at your notes.

It stays hidden when you share your screen, so the people on the other side never see it.

<p align="center">
  <img src="docs/preview.jpg" width="820" alt="NotchCue reading a script in the notch, next to its menu bar panel with the script, display and reading settings">
</p>

## Features

- **Your script in the notch**: it scrolls under the camera and grows out of the notch when you start
- **Counts you in**: an optional three or five second countdown before the script starts moving
- **Glows while you read**: a soft gradient glow around the cue, and it can follow how loud you speak
- **Hover to hold**: move the pointer over the cue to pause it, move away and it carries on
- **Tucks itself away**: when the script ends, the cue closes back into the notch after a few seconds
- **Hidden from screen sharing**: Zoom, Meet, Teams and screen recordings don't capture it (you can turn this off)
- **Your pace and look**: speed in words per minute, text size, width, how many lines show, and the text colour
- **Any display**: pick which screen it shows on. Without a notch it sits at the top of the screen
- **Keyboard shortcuts**: ⌃⌥Space to play or pause, ⌃⌥↑ and ⌃⌥↓ to go back or forward a line, ⌃⌥R to restart
- **Quiet sounds**: a tick for the countdown, a cue for pause and resume, and one at the end of the script
- **Lives in the menu bar**: write or paste your script there, and tick Open at login to keep it around
- **Light**: nothing runs while it's idle, and the scroll is synced to your display's refresh rate

## Install

**Requirements:** macOS 14 Sonoma or later, on an Apple Silicon or Intel Mac. It works best on a MacBook with a notch.

### 1. Download

Go to the [latest release](https://github.com/Alif-Hassan/notchcue/releases/latest) and download **`NotchCue-x.y.z.dmg`** under **Assets**.

### 2. Move it to Applications

Open the DMG and drag **NotchCue** onto the **Applications** folder. Then eject the DMG.

### 3. Open it the first time

This build isn't notarized by Apple yet, so macOS blocks it the first time:

1. Open **NotchCue** from Applications. macOS says it can't verify the app. Click **Done** (or **OK**).
2. Open **System Settings → Privacy & Security** and scroll down to the **Security** section.
3. Next to *"NotchCue" was blocked to protect your Mac*, click **Open Anyway**, then confirm with your password or Touch ID.

You only do this once.

**If there's no Open Anyway button**, or macOS says NotchCue "is damaged", open **Terminal** and run:

```bash
xattr -dr com.apple.quarantine /Applications/NotchCue.app
```

This removes the "downloaded from the internet" flag macOS puts on the app. Then open NotchCue again.

### 4. Start reading

Click the NotchCue icon in your menu bar, paste your script and click **Start**.

If you turn on **Voice level**, macOS asks for the microphone. NotchCue only measures how loud you are so the glow can follow your voice. Nothing is recorded.

### Uninstall

Open the panel, untick **Open at login**, click **Quit**, then delete **NotchCue** from Applications.

## Privacy

NotchCue runs entirely on your Mac. It doesn't connect to the internet, has no account, and collects nothing. Your script and settings stay in the app's preferences on your Mac. The microphone is used only when Voice level is on, only to measure loudness, and the audio is never stored or sent anywhere.

## Build from source

Needs the Xcode command line tools (`xcode-select --install`).

```bash
./build.sh            # builds build/NotchCue.app (universal)
./build.sh --install  # builds, copies to /Applications and opens it
./make_dmg.sh         # packages build/NotchCue-<version>.dmg
```

NotchCue also answers to a URL scheme, handy for testing or for Shortcuts:

```bash
open "notchcue://start"     # also: pause, toggle, restart, stop, back, forward, settings
```

### Signing

`build.sh` signs ad hoc by default, which means macOS asks for the microphone again after each rebuild. To keep the permission, create a code signing certificate named **NotchCue Local Signing** in Keychain Access and `build.sh` uses it. With an Apple Developer ID, set `SIGN_ID` and it signs with hardened runtime:

```bash
SIGN_ID="Developer ID Application: Your Name (TEAMID)" ./build.sh
```

## How it was made

NotchCue started as a Claude Artifact: a web page that showed a MacBook screen with the script in the notch. After a lot of back and forth with Claude ("make the glow a bit stronger", "add a countdown before it starts scrolling", "make it a native mac app"), it became this native Swift app, built with Claude Code.

## Project layout

| Path | What it is |
| --- | --- |
| `Sources/App.swift` | App entry, menu bar item, keyboard shortcuts and the URL scheme |
| `Sources/Prompter.swift` | Script, settings and playback state: scrolling, countdown, hold, sounds |
| `Sources/NotchController.swift` | The floating panel over the notch, display picking and hover to hold |
| `Sources/CueView.swift` | The cue itself: notch shape, scrolling text, glow and countdown |
| `Sources/ControlPanel.swift` | The menu bar panel with the script and every setting |
| `Sources/VoiceMeter.swift` | Microphone loudness for the glow |
| `Sources/SoundFX.swift` | The synthesised countdown, pause and end sounds |
| `Tools/MakeIcon.swift` | Draws the app icon; `build.sh` turns it into an `.icns` |

## License

[MIT](LICENSE) © 2026 Alif Hassan
