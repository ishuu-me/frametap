import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

enum Phase: String {
  case ready = "Ready"
  case preparing = "Starting"
  case recording = "Recording"
  case paused = "Paused"
  case saving = "Saving"
}
struct ScreenChoice: Identifiable, Hashable {
  let id: CGDirectDisplayID
  let name: String
}
enum RecordingError: LocalizedError {
  case missing, space
  var errorDescription: String? {
    switch self {
    case .missing: "The selected display is unavailable. Choose another display."
    case .space: "Less than 500 MB is available. Choose another folder or free up disk space."
    }
  }
}
final class AudioMeter: NSObject, SCStreamOutput, @unchecked Sendable {
  private let lock = NSLock()
  private var level: Float = 0
  weak var sink: MovieWriter?
  func read() -> Float {
    lock.lock()
    defer { lock.unlock() }
    let value = level
    level = 0
    return value
  }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    sink?.stream(stream, didOutputSampleBuffer: buffer, of: type)
    guard type == .audio, let format = buffer.formatDescription?.audioStreamBasicDescription,
      format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
      let data = buffer.dataBuffer
    else { return }
    var length = 0
    var base: UnsafeMutablePointer<Int8>?
    guard
      CMBlockBufferGetDataPointer(
        data, atOffset: 0, lengthAtOffsetOut: &length, totalLengthOut: nil, dataPointerOut: &base)
        == noErr, let base
    else { return }
    let samples = UnsafeRawPointer(base).assumingMemoryBound(to: Float.self)
    var peak: Float = 0
    for i in 0..<(length / 4) { peak = max(peak, abs(samples[i])) }
    lock.lock()
    level = max(level, peak)
    lock.unlock()
  }
}
@MainActor
final class Recorder: NSObject, ObservableObject, SCStreamDelegate {
  @Published var phase: Phase = .ready
  @Published var screens: [ScreenChoice] = []
  @Published var selected = CGMainDisplayID()
  @Published var fps = 30
  @Published var quality = 1080
  @Published var source: Source = .display
  @Published var area: CGRect?
  @Published var areaDisplay: CGDirectDisplayID?
  @Published var choices: [SCWindow] = []
  @Published var windowID: CGWindowID = 0
  @Published var compact = false
  @Published var hdr = false
  @Published var countdown = true
  @Published var countdownValue = 0
  @Published var typing = false
  var onSaved: ((URL) -> Void)?
  var editors = [NSWindowController]()
  static var supportsHDR: Bool {
    #if arch(arm64)
      true
    #else
      false
    #endif
  }
  var selection: SelectionWindow?
  var tracking: Tracking?
  var target: Target?
  var starting: Task<Void, Never>?
  var limitReason = ""
  var estimate: String {
    let rate = MovieWriter.rate(quality * 16 / 9, quality, fps, compact && !hdr)
    return "≈ " + String(Int(Double(rate + 160000) * 60 / 8e6)) + " MB/min"
  }
  @Published var cursor = true
  @Published var folder = URL.moviesDirectory.appendingPathComponent("FrameTap", isDirectory: true)
  @Published var last: URL?
  @Published var message = ""
  @Published var needsAccess = false
  @Published var level: Float = 0
  @Published var seconds = 0
  @Published var measuredAudio = false
  var stream: SCStream?
  var output: MovieWriter?
  var destination: URL?
  var meter = AudioMeter()
  var ticker: Task<Void, Never>?
  var began = Date()
  var active: Bool { phase != .ready }
  var time: String {
    String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
  }
  override init() {
    super.init()
    refresh()
    if let path = UserDefaults.standard.string(forKey: "folder") {
      folder = URL(fileURLWithPath: path, isDirectory: true)
    }
  }
  func refresh() {
    guard !active else { return }
    screens = NSScreen.screens.compactMap { s in
      guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
        return nil
      }
      return ScreenChoice(id: id, name: s.localizedName)
    }
    if !screens.contains(where: { $0.id == selected }) { selected = CGMainDisplayID() }
  }
  func choose() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
      folder = url
      UserDefaults.standard.set(url.path, forKey: "folder")
    }
  }
  func openFolder() {
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      NSWorkspace.shared.open(folder)
    } catch { message = error.localizedDescription }
  }
  func settings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    {
      NSWorkspace.shared.open(url)
    }
  }
  static func config(
    width: Int, height: Int, fps: Int, native: Bool, cursor: Bool, quality: Int? = nil,
    hdr: Bool = false
  ) -> SCStreamConfiguration {
    let c =
      hdr
      ? SCStreamConfiguration(preset: .captureHDRStreamCanonicalDisplay) : SCStreamConfiguration()
    let short = Double(quality ?? (native ? 2160 : 1080))
    let long = short * 16 / 9
    let scale = min(1, long / Double(max(width, height)), short / Double(min(width, height)))
    c.width = max(2, Int(Double(width) * scale) / 2 * 2)
    c.height = max(2, Int(Double(height) * scale) / 2 * 2)
    c.minimumFrameInterval = CMTime(value: 1, timescale: Int32(fps))
    c.showsCursor = false
    c.queueDepth = 5
    c.captureMicrophone = false
    c.capturesAudio = true
    c.excludesCurrentProcessAudio = true
    c.sampleRate = 48000
    c.channelCount = 2
    c.ignoreShadowsSingleWindow = true
    c.preservesAspectRatio = true
    c.scalesToFit = true
    return c
  }
  func space() throws -> Int {
    guard
      let n = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        .volumeAvailableCapacity
    else { throw Failure("Cannot measure available space.") }
    return n
  }
  func start() {
    guard !active, selection == nil else { return }
    phase = .preparing
    needsAccess = false
    message = ""
    limitReason = ""
    seconds = 0
    level = 0
    measuredAudio = false
    starting = Task {
      defer {
        starting = nil
        countdownValue = 0
      }
      do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try space() > 500_000_000 else { throw RecordingError.space }
        if countdown {
          for n in (1...3).reversed() {
            countdownValue = n
            try await Task.sleep(for: .seconds(1))
          }
          countdownValue = 0
        }
        let (filter, region, crop) = try await targetFilter()
        try Task.checkCancellation()
        target = region
        let c = Self.config(
          width: Int(region.bounds.width * CGFloat(filter.pointPixelScale)),
          height: Int(region.bounds.height * CGFloat(filter.pointPixelScale)), fps: fps,
          native: false, cursor: false, quality: quality, hdr: hdr)
        if let crop { c.sourceRect = crop }
        try await begin(filter: filter, config: c)
      } catch is CancellationError { reset("Countdown cancelled.") } catch {
        needsAccess =
          (error as NSError).domain == SCStreamErrorDomain && !CGPreflightScreenCaptureAccess()
        reset(
          needsAccess
            ? "Allow FrameTap in Screen & System Audio Recording, then reopen."
            : error.localizedDescription)
      }
    }
  }
  func begin(filter: SCContentFilter, config c: SCStreamConfiguration) async throws {
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let url = folder.appendingPathComponent(
      "FrameTap " + df.string(from: Date()) + " " + UUID().uuidString.prefix(6) + ".mp4")
    let movie = try MovieWriter(
      url, config: c, compact: compact, hdr: hdr, track: cursor && target != nil)
    let s = SCStream(filter: filter, configuration: c, delegate: self)
    meter = AudioMeter()
    try s.addStreamOutput(movie, type: .screen, sampleHandlerQueue: movie.queue)
    meter.sink = movie
    try s.addStreamOutput(meter, type: .audio, sampleHandlerQueue: movie.queue)
    destination = url
    stream = s
    output = movie
    try await s.startCapture()
    guard stream === s, phase == .preparing else { return }
    phase = .recording
    if Task.isCancelled {
      stop()
      return
    }
    if let target, cursor {
      tracking = Tracking(target: target, writer: movie, typing: typing)
      tracking?.start()
    }
    NSApp.hide(nil)
    began = Date()
    ticker = Task { @MainActor in
      var ticks = 0
      while !Task.isCancelled {
        let (elapsed, failure, started) = movie.status()
        if let failure {
          limitReason = failure
          stop()
          return
        }
        if !started && Date().timeIntervalSince(began) > 10 {
          limitReason = "No frames received."
          stop()
          return
        }
        seconds = Int(elapsed)
        if ticks % 12 == 0 {
          do {
            if try space() < 400_000_000 {
              limitReason = "Stopped early for low disk space."
              stop()
              return
            }
          } catch {
            limitReason = "Storage unavailable."
            stop()
            return
          }
        }
        ticks += 1
        let peak = meter.read()
        if phase == .recording && peak > 0.0001 { measuredAudio = true }
        level =
          phase == .paused
          ? 0 : max(level * 0.76, min(1, (20 * log10(max(peak, 0.00001)) + 54) / 54))
        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
      }
    }
  }
  func pause() {
    guard phase == .recording || phase == .paused else { return }
    output?.toggle()
    phase = phase == .paused ? .recording : .paused
    tracking?.paused = phase == .paused
  }
  func stop() {
    if phase == .preparing {
      starting?.cancel()
      return
    }
    guard phase == .recording || phase == .paused, let s = stream else { return }
    phase = .saving
    ticker?.cancel()
    tracking?.stop()
    Task {
      do { try await s.stopCapture() } catch { limitReason = error.localizedDescription }
      await finish()
    }
  }
  func finish() async {
    guard let movie = output, let url = destination else { return }
    output = nil
    phase = .saving
    ticker?.cancel()
    tracking?.stop()
    let result = await movie.finish()
    let asset = AVURLAsset(url: url)
    var note = [limitReason, result]
    do {
      let video = try await asset.loadTracks(withMediaType: .video)
      let audio = try await asset.loadTracks(withMediaType: .audio)
      if video.isEmpty {
        note.append("No video track.")
      } else {
        last = url
        note.append(
          audio.isEmpty
            ? "No audio track."
            : measuredAudio
              ? "Saved screen and system audio." : "Both tracks saved. No audible signal detected.")
      }
    } catch { note.append(error.localizedDescription) }
    reset(note.filter { !$0.isEmpty }.joined(separator: " "))
    if last == url && limitReason.isEmpty && result.isEmpty { onSaved?(url) }
  }
  func show() {
    NSApp.unhide(nil)
    NSApp.activate(ignoringOtherApps: true)
    NSApp.windows.first { $0.title == "FrameTap" }?.makeKeyAndOrderFront(nil)
  }
  func reset(_ text: String) {
    tracking?.stop()
    tracking = nil
    target = nil
    ticker?.cancel()
    ticker = nil
    level = 0
    phase = .ready
    output = nil
    stream = nil
    destination = nil
    message = text
    show()
  }
  nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
    let key = ObjectIdentifier(stream)
    let text = error.localizedDescription
    Task { @MainActor in
      guard let current = self.stream, ObjectIdentifier(current) == key, phase != .saving else {
        return
      }
      limitReason = text
      await finish()
    }
  }
}
