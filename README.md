# FrameTap

A screen recorder for macOS 15 and later with system audio and the microphone disabled. Universal builds for Apple silicon and Intel.

Download a disk image below, open it and drag FrameTap to Applications. Allow screen and system audio recording in System Settings when prompted. These locally signed builds are not notarized. Verify the download with `shasum -a 256 FrameTap-0.1.dmg` using your version's filename and compare with [SHA256SUMS](SHA256SUMS).

## Releases

* [FrameTap 0.1](https://github.com/ishuu-me/frametap/releases/download/v0.1/FrameTap-0.1.dmg) — Record a display and system audio to MP4.
* [FrameTap 0.2](https://github.com/ishuu-me/frametap/releases/download/v0.2/FrameTap-0.2.dmg) — Adds window and area capture, fragmented recording, pause and resume, HDR, automatic zooms and a timeline editor.
* [FrameTap 0.3](https://github.com/ishuu-me/frametap/releases/download/v0.3/FrameTap-0.3.dmg) — Opens the editor after recording and adds manual zooms with horizontal and vertical focus controls.

## Recording

Open Release/FrameTap.app on macOS 15 or later. This local build is ad hoc signed. Grant Screen & System Audio Recording access in Privacy & Security if prompted and restart. Record a display, select a window or drag an area on the selected display. A region includes anything that overlaps it. Use a window for visual privacy. System audio can include unrelated sounds. Silence notifications before recording. The microphone is disabled.

Use Start Recording or Shift-Command-2. Pause and resume with Shift-Command-P or use the menu bar. The optional countdown lasts three seconds. Recordings default to ~/Movies/FrameTap. Resolution choices are ceilings preserving aspect ratio up to 2160p (4K UHD). HEVC and 30 fps save space. HDR uses HEVC and requires compatible hardware and content. Size estimates vary with content. Recording requires over 500 MB free and requests a stop below 400 MB. Sudden disk exhaustion can still cause loss. Fragmented MP4 preserves completed fragments on interruption. The latest seconds may be lost.

## Editing

The raw recording hides the pointer. Enable Auto zoom & cursor before capture for a separate .cursor.jsonl file. Keep it beside the original with its name unchanged. Treat this file as private because positions and timing can reveal interactions. Disable tracking to omit it. Optional caret focus requires Accessibility access and uses text range geometry, never keystrokes or text. Secure fields are excluded. Some apps do not expose caret bounds.

The editor opens after a clean recording unless disabled. Choose Edit last recording or Open editor for existing files. Move the playhead into a free gap and click Add zoom. Adjust Focus X and Y to frame the subject. Preview the generated zooms, drag a segment or either edge, delete unwanted zooms, trim and export a separate MP4. Select HEVC for HDR. Keep the original and sidecar for future edits.

## Build and checks

Run ./build.sh with the macOS SDK and Swift 6. For each test separately, in Bash on Apple silicon run

    swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -whole-module-optimization Sources/{Capture,Selection,Writer,Tracking,Edits,Editor}.swift Tests/Alignment.swift -o /tmp/ft-align
    /tmp/ft-align

Substitute Check.swift or Integration.swift for the other harnesses. Inspect the fixtures before enabling --window-test, which records actual system sound. Test with non-sensitive content. Before important sessions, verify playback and cursor alignment on the actual display setup and run a full-length trial at the intended resolution.
