import AVFoundation
import AppKit
import ScreenCaptureKit

@main struct Check {
  @MainActor static func main() async throws {
    _ = NSApplication.shared
    for frameRate in [30, 60] {
      for native in [true, false] {
        let config = Recorder.config(
          width: 5120, height: 2880, fps: frameRate, native: native, cursor: false)
        precondition(
          config.capturesAudio && !config.captureMicrophone && config.excludesCurrentProcessAudio)
        precondition(
          config.width == (native ? 3840 : 1920) && config.height == (native ? 2160 : 1080))
        precondition(
          config.minimumFrameInterval.timescale == frameRate && config.sampleRate == 48000
            && config.channelCount == 2)
      }
    }
    print("Capture, audio, microphone and scaling checks passed")
    guard CommandLine.arguments.contains("--window-test") else { return }
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 360), styleMask: [.titled],
      backing: .buffered, defer: false)
    win.title = "FrameTap Capture Test"
    win.center()
    win.backgroundColor = .systemBlue
    win.makeKeyAndOrderFront(nil)
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    guard let screen = content.displays.first(where: { $0.displayID == CGMainDisplayID() }),
      let own = content.applications.first(where: { $0.processID == getpid() })
    else { throw RecordingError.missing }
    let filter = SCContentFilter(display: screen, including: [own], exceptingWindows: [])
    let r = Recorder()
    r.folder = URL(fileURLWithPath: CommandLine.arguments.last!, isDirectory: true)
    let cfg = Recorder.config(width: 1280, height: 720, fps: 30, native: false, cursor: false)
    cfg.excludesCurrentProcessAudio = false
    r.phase = .preparing
    try await r.begin(filter: filter, config: cfg)
    for _ in 0..<60 where r.phase == .preparing { try await Task.sleep(for: .milliseconds(100)) }
    guard r.phase == .recording else { throw RecordingError.missing }
    NSApp.unhide(nil)
    let audio = try AVAudioPlayer(contentsOf: r.folder.appendingPathComponent("tone.wav"))
    audio.play()
    for i in 0..<24 {
      win.backgroundColor = NSColor(
        hue: CGFloat(i) / 24, saturation: 0.75, brightness: 0.8, alpha: 1)
      try await Task.sleep(for: .milliseconds(100))
    }
    r.stop()
    for _ in 0..<100 where r.phase != .ready { try await Task.sleep(for: .milliseconds(100)) }
    print(r.message)
    guard let file = r.last else { throw RecordingError.missing }
    print(file.path)
  }
}
