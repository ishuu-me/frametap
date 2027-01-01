# FrameTap

Record your Mac with system sound, then turn clicks into smooth close-ups in the built-in editor. The microphone stays off. Each edit exports to a new MP4, so you can always go back to the original.

[FrameTap website](https://ishuu.me/frametap/) · **[Download FrameTap 0.3 for Mac](https://github.com/ishuu-me/frametap/releases/download/v0.3/FrameTap-0.3.dmg)** · [All releases](https://github.com/ishuu-me/frametap/releases) · [Build from source](#build-from-source)

macOS 15 or later · Apple silicon and Intel · Swift 6

## Record your first clip

<p align="center">
  <img src="docs/images/recorder.png" width="530" alt="FrameTap recorder with display, window and area controls, system audio enabled and microphone off">
</p>

1. Open the DMG and drag **FrameTap** to **Applications**. The app is ad hoc signed and has no Apple notarization, so macOS may block it on first launch. You can also [build it locally](#build-from-source).
2. Open FrameTap. When prompted, allow it under **System Settings → Privacy & Security → Screen & System Audio Recording**. Relaunch the app if requested.
3. Choose **Display**, **Window** or **Area**. For a first tutorial, try **Window**, **1080p** and **30 fps**. Leave **Auto zoom & cursor** enabled.
4. Press **Start Recording**. Use the optional three-second countdown to switch to the window you want to show. Click through your demo, then press **⌘⇧2** to stop.
5. Preview the result in the editor. Choose **Export new MP4** to save the edited version. Originals go to `~/Movies/FrameTap` by default.

| Action | Shortcut |
| --- | --- |
| Start or stop recording | ⌘ ⇧ 2 |
| Pause or resume recording | ⌘ ⇧ P |
| Play or pause in the editor | Space |

Recording controls are also available from the menu bar.

## Choose what people see and hear

| Mode | Video | Audio |
| --- | --- | --- |
| Window | One selected window, excluding other windows | Can include sound from the entire selected app |
| Area | A rectangle you draw, including anything that overlaps it | System sound |
| Display | Everything visible on the selected screen | System sound |

For private demos, select a window and silence unrelated audio. A browser tab playing sound in another window of the same app may still be audible.

### Quality and storage

- **Resolution** — 720p, 1080p, 1440p or 2160p (4K UHD). Each setting caps the output size while preserving the source aspect ratio.
- **Frame rate** — Use 30 fps for slides and tutorials or 60 fps for faster motion.
- **Encoding** — H.264 is the default. Choose HEVC for smaller files. HDR uses HEVC and requires compatible hardware and content.
- **Disk space** — Check the estimated MB per minute before starting. FrameTap requires more than 500 MB free and attempts to stop and save below 400 MB. Leave extra room for your export.
- **Interrupted recordings** — Fragmented MP4 can preserve completed fragments after a crash. The final seconds may be lost, and a full disk can still prevent saving.

## Edit a recording

<p align="center">
  <img src="docs/images/editor.png" width="900" alt="FrameTap editor showing a sample tutorial with three zoom segments, focus controls, trimming and MP4 export">
</p>

The editor opens automatically after a successful recording unless you turn off **Open editor after recording**. Use **Open editor…** to load an existing MP4.

| To do this | In the editor |
| --- | --- |
| Adjust an automatic zoom | Drag the segment to move it or drag either edge to change its duration. |
| Add a close-up without a click | Move the playhead to an empty gap inside the trim range and choose **Add zoom**. |
| Frame the subject | Select the zoom, adjust its magnification and move **Focus X** and **Y**. |
| Remove a zoom | Select it and choose **Delete**. **Reset zooms** replaces manual changes with the generated zooms. |
| Trim or hide the pointer | Adjust **In** and **Out** or turn off **Cursor**. |
| Save a copy | Choose **Export new MP4**. Select HEVC for HDR footage. |

### Why is the cursor missing from my original MP4?

FrameTap hides the system pointer during capture. With **Auto zoom & cursor** enabled, it saves pointer positions, clicks and timestamps in a companion file. The editor uses it to redraw a smoother cursor and generate zooms.

```text
Demo.mp4
Demo.mp4.cursor.jsonl
```

Keep both files together with matching names for future edits. Share only the exported MP4 if you want to keep interaction data private. Turning tracking off before recording leaves the original cursor-free and skips the companion file.

**Caret focus** optionally uses Accessibility permission to follow the text insertion point. It reads position information without saving typed characters, skips secure fields and keeps the current view when an app provides no caret location.

## Downloads

| Version | Highlights |
| --- | --- |
| [0.3 DMG](https://github.com/ishuu-me/frametap/releases/download/v0.3/FrameTap-0.3.dmg) | Automatic editor opening, manual zooms and focus controls |
| [0.2 DMG](https://github.com/ishuu-me/frametap/releases/download/v0.2/FrameTap-0.2.dmg) | Window and area capture, HDR, pause and resume, fragmented MP4 and automatic zoom editing |
| [0.1 DMG](https://github.com/ishuu-me/frametap/releases/download/v0.1/FrameTap-0.1.dmg) | Display recording with system audio |

To verify a download, run the following in the folder containing the DMG and compare the output with [SHA256SUMS](SHA256SUMS).

```sh
shasum -a 256 FrameTap-0.3.dmg
```

## Build from source

On a Mac with Git, Swift 6 and the macOS 15 SDK or later, use the `main` branch for the source. The original release tags predate the source upload.

```sh
git clone https://github.com/ishuu-me/frametap.git
cd frametap
./build.sh
open Release/FrameTap.app
```

The [build script](build.sh) compiles both architectures, signs the universal app locally and creates `Release/FrameTap.dmg`.

### Run the alignment checks

From the repository root, run the following in Bash or Zsh. These checks use simulated display layouts and do not start a screen recording.

```sh
swiftc -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
  -whole-module-optimization Sources/{Capture,Selection,Writer,Tracking,Edits,Editor}.swift \
  Tests/Alignment.swift -o /tmp/frametap-alignment
/tmp/frametap-alignment
```

The [capture checks](Tests/Check.swift) and [integration harness](Tests/Integration.swift) are separate executables. Review them before using `--window-test`. Live tests record system audio and expect a test folder containing `tone.wav` as the final argument.
