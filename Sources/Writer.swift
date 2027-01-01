import AVFoundation
import Foundation
import ScreenCaptureKit
import UniformTypeIdentifiers
import VideoToolbox

final class SegmentFile: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
  let handle: FileHandle
  private let lock = NSLock()
  private var problem: String?
  var failure: String? {
    lock.lock()
    defer { lock.unlock() }
    return problem
  }
  init(_ url: URL) throws {
    let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
    guard fd >= 0 else { throw Failure("Cannot create a new recording here.") }
    handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  }
  func assetWriter(
    _ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType
  ) {
    lock.lock()
    defer { lock.unlock() }
    guard problem == nil else { return }
    do {
      try handle.write(contentsOf: data)
      try handle.synchronize()
    } catch { problem = error.localizedDescription }
  }
  func close() {
    lock.lock()
    defer { lock.unlock() }
    do { try handle.close() } catch { problem = error.localizedDescription }
  }
}

struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ s: String) { errorDescription = s }
}
func nowSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
struct Sample: Codable, Sendable {
  let time: Double
  let x: Double
  let y: Double
  let kind: String
}
struct MovieClock {
  var first: Double?
  var held: Double?
  var removed = 0.0
  mutating func toggle(at t: Double) {
    if let held {
      removed += max(0, t - held)
      self.held = nil
    } else {
      held = t
    }
  }
  func elapsed(_ t: Double) -> Double {
    guard let first else { return 0 }
    return max(0, (held ?? t) - first - removed)
  }
}
final class MovieWriter: NSObject, SCStreamOutput, @unchecked Sendable {
  let segments: SegmentFile
  let queue = DispatchQueue(label: "FrameTap.media", qos: .userInitiated)
  let writer: AVAssetWriter, video: AVAssetWriterInput, audio: AVAssetWriterInput
  let size: CGSize
  private var clock = MovieClock(), closed = false, problem: String?, dropped = 0
  private var lastVideo = -1.0, lastAudio = -1.0
  private var file: FileHandle?
  private var lastSync = 0.0
  private var resumeTime = 0.0
  private var lastFrame: CMSampleBuffer?
  static func rate(_ w: Int, _ h: Int, _ fps: Int, _ compact: Bool) -> Int {
    max(1_000_000, Int(Double(w * h) * 0.105 * Double(fps) * (compact ? 0.68 : 1.0)))
  }
  init(_ url: URL, config c: SCStreamConfiguration, compact: Bool, hdr: Bool, track: Bool) throws {
    size = CGSize(width: c.width, height: c.height)
    segments = try SegmentFile(url)
    writer = AVAssetWriter(contentType: .mpeg4Movie)
    writer.delegate = segments
    writer.outputFileTypeProfile = .mpeg4AppleHLS
    writer.preferredOutputSegmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
    writer.initialSegmentStartTime = .zero
    let fps = Int(c.minimumFrameInterval.timescale)
    var comp: [String: Any] = [
      AVVideoAverageBitRateKey: Self.rate(c.width, c.height, fps, compact),
      AVVideoExpectedSourceFrameRateKey: fps, AVVideoMaxKeyFrameIntervalKey: fps,
      AVVideoMaxKeyFrameIntervalDurationKey: 1.0, AVVideoAllowFrameReorderingKey: false,
    ]
    var settings: [String: Any] = [
      AVVideoWidthKey: c.width, AVVideoHeightKey: c.height,
      AVVideoCodecKey: (compact || hdr) ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
    ]
    if hdr {
      comp[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
      settings[AVVideoColorPropertiesKey] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
      ]
    }
    settings[AVVideoCompressionPropertiesKey] = comp
    video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    audio = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: 160000,
      ])
    video.expectsMediaDataInRealTime = true
    audio.expectsMediaDataInRealTime = true
    guard writer.canAdd(video), writer.canAdd(audio) else {
      throw Failure("Unsupported encoding settings.")
    }
    writer.add(video)
    writer.add(audio)
    if track {
      let path = url.appendingPathExtension("cursor.jsonl")
      guard
        FileManager.default.createFile(
          atPath: path.path, contents: nil, attributes: [.posixPermissions: 384])
      else { throw Failure("Cannot create cursor data.") }
      file = try FileHandle(forWritingTo: path)
    }
    guard writer.startWriting() else { throw writer.error ?? Failure("Cannot create movie.") }
  }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard !closed, problem == nil, clock.held == nil, b.isValid, b.dataReadiness == .ready else {
      return
    }
    let pts = b.presentationTimeStamp.seconds
    guard pts.isFinite, pts >= resumeTime else { return }
    if type == .screen {
      let info =
        (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]])?.first
      guard b.imageBuffer != nil, (info?[.status] as? Int) == SCFrameStatus.complete.rawValue else {
        if let lastFrame, pts - lastVideo - clock.removed - (clock.first ?? pts) > 0.8 {
          append(lastFrame, video, at: clock.elapsed(pts))
        }
        return
      }
      if clock.first == nil {
        clock.first = pts
        writer.startSession(atSourceTime: .zero)
      }
      lastFrame = b
      append(b, video, at: clock.elapsed(pts))
    } else if type == .audio, let first = clock.first, pts >= first {
      let t = clock.elapsed(pts)
      if t - lastVideo > 1, let lastFrame { append(lastFrame, video, at: t) }
      append(b, audio, at: t)
    }
  }
  private func append(_ b: CMSampleBuffer, _ input: AVAssetWriterInput, at t: Double) {
    guard t > (input === video ? lastVideo : lastAudio) else { return }
    guard input.isReadyForMoreMediaData else {
      dropped += 1
      if writer.status == .failed {
        problem = writer.error?.localizedDescription ?? "Encoder failed"
      }
      return
    }
    var timing = CMSampleTimingInfo()
    guard CMSampleBufferGetSampleTimingInfo(b, at: 0, timingInfoOut: &timing) == noErr else {
      problem = "Invalid media timing."
      return
    }
    timing.presentationTimeStamp = CMTime(seconds: t, preferredTimescale: 1_000_000_000)
    timing.decodeTimeStamp = .invalid
    var copy: CMSampleBuffer?
    guard
      CMSampleBufferCreateCopyWithNewTiming(
        allocator: kCFAllocatorDefault, sampleBuffer: b, sampleTimingEntryCount: 1,
        sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr, let copy, input.append(copy)
    else {
      problem = writer.error?.localizedDescription ?? "Failed to encode sample."
      return
    }
    if input === video { lastVideo = t } else { lastAudio = t }
  }
  func toggle() {
    queue.sync {
      if clock.held != nil { resumeTime = nowSeconds() }
      clock.toggle(at: nowSeconds())
    }
  }
  func status() -> (Double, String?, Bool) {
    queue.sync { (clock.elapsed(nowSeconds()), segments.failure ?? problem, clock.first != nil) }
  }
  func event(_ point: CGPoint, _ kind: String, at stamp: Double) {
    queue.async { [self] in
      guard !closed, let file, let start = clock.first, stamp >= start, clock.held == nil,
        stamp >= resumeTime
      else { return }
      let t = clock.elapsed(stamp)
      do {
        var bytes = try JSONEncoder().encode(Sample(time: t, x: point.x, y: point.y, kind: kind))
        bytes.append(10)
        try file.write(contentsOf: bytes)
        if t - lastSync > 2 {
          try file.synchronize()
          lastSync = t
        }
      } catch { problem = error.localizedDescription }
    }
  }
  func finish() async -> String {
    await withCheckedContinuation { continuation in
      queue.async { [self] in
        closed = true
        do { try file?.close() } catch { problem = error.localizedDescription }
        guard clock.first != nil else {
          writer.cancelWriting()
          continuation.resume(returning: "No video frames arrived.")
          return
        }
        let t = clock.elapsed(nowSeconds())
        if let lastFrame, t - lastVideo > 0.08 { append(lastFrame, video, at: t) }
        lastFrame = nil
        video.markAsFinished()
        audio.markAsFinished()
        writer.finishWriting { [self] in
          segments.close()
          continuation.resume(
            returning: segments.failure ?? writer.error?.localizedDescription ?? problem
              ?? (dropped > 0 ? "\(dropped) samples dropped due to encoder load." : ""))
        }
      }
    }
  }
}
