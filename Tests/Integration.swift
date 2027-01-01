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
    guard let selected = content.windows.first(where: { $0.windowID == win.windowNumber }) else {
      throw RecordingError.missing
    }
    let windowMode = CommandLine.arguments.contains("--window")
    let hdr = CommandLine.arguments.contains("--hdr")
    let filter =
      windowMode
      ? SCContentFilter(desktopIndependentWindow: selected)
      : SCContentFilter(display: screen, including: [own], exceptingWindows: [])
    let r = Recorder()
    r.folder = URL(fileURLWithPath: CommandLine.arguments.last!, isDirectory: true)
    let cfg = Recorder.config(
      width: Int(selected.frame.width) * 2, height: Int(selected.frame.height) * 2, fps: 60,
      native: false, cursor: false, hdr: hdr)
    if !windowMode { cfg.sourceRect = selected.frame }
    r.hdr = hdr
    r.compact = hdr
    r.target = Target(bounds: selected.frame, windowID: selected.windowID, owner: getpid())
    print("Window", selected.frame, "Capture", cfg.width, cfg.height)
    cfg.excludesCurrentProcessAudio = false
    r.phase = .preparing
    try await r.begin(filter: filter, config: cfg)
    for _ in 0..<60 where r.phase == .preparing { try await Task.sleep(for: .milliseconds(100)) }
    guard r.phase == .recording else { throw RecordingError.missing }
    NSApp.unhide(nil)
    let audio = try AVAudioPlayer(contentsOf: r.folder.appendingPathComponent("tone.wav"))
    audio.play()
    let start = ContinuousClock.now
    r.tracking?.stop()
    for i in 0..<300 {
      if i == 90 || i == 150 { r.pause() }
      if i == 45 || i == 214 {
        r.output?.event(CGPoint(x: 0.75, y: 0.3), "click", at: nowSeconds())
      }
      if i % 5 == 0 { r.output?.event(CGPoint(x: 0.75, y: 0.3), "move", at: nowSeconds()) }
      if i % 300 == 0 { print(i, ProcessInfo.processInfo.thermalState.rawValue) }
      win.backgroundColor = NSColor(
        hue: CGFloat(i % 300) / 300, saturation: 0.75, brightness: 0.8, alpha: 1)
      try await Task.sleep(
        until: start + .nanoseconds(Int64(i + 1) * 33_333_333), clock: .continuous)
    }
    r.stop()
    for _ in 0..<100 where r.phase != .ready { try await Task.sleep(for: .milliseconds(100)) }
    print(r.message)
    guard let file = r.last else { throw RecordingError.missing }
    print(file.path)
    let asset = AVURLAsset(url: file)
    let duration = try await asset.load(.duration).seconds
    let events = try EditFiles.events(file)
    print("Duration", duration, "Samples", events.count)
    let zoom = Zoom.generate(events, duration: duration)
    print("Zooms", zoom.count)
    let plan = RenderPlan(zoom, events, RenderPlan.arrow())
    let out = try await EditFiles.export(
      asset, plan: plan, start: 0.3, end: duration - 0.35, hevc: hdr)
    print("Export", out.path)
    precondition(zoom.count == 2 && abs(duration - 8) < 0.5)

  }
}
