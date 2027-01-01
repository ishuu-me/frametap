import AVFoundation
import AppKit
import CoreImage

struct Zoom: Identifiable, Sendable, Codable {
  var id = UUID()
  var start: Double, end: Double, x: Double, y: Double
  var scale = 1.8
  static func generate(_ events: [Sample], duration: Double) -> [Zoom] {
    var result = [Zoom]()
    for e in events where (e.kind == "click" || e.kind == "caret") && e.time < duration {
      let a = max(0, e.time - 0.35)
      let b = min(duration, e.time + 1.65)
      if let last = result.last, a < last.end {
        if hypot(e.x - last.x, e.y - last.y) < 0.18 || a - last.start < 0.45 {
          result[result.count - 1].end = b
          continue
        }
        result[result.count - 1].end = a
      }
      if b - a > 0.2 { result.append(Zoom(start: a, end: b, x: e.x, y: e.y)) }
    }
    return result
  }
  func strength(_ t: Double) -> Double {
    let f = max(0, min(1, min(t - start, end - t) / min(0.34, max(0.01, (end - start) / 2))))
    return f * f * (3 - 2 * f)
  }
}
struct RenderPlan: @unchecked Sendable {
  var zooms: [Zoom]
  var points: [Sample]
  var cursor: CIImage?
  init(_ zooms: [Zoom], _ events: [Sample], _ arrow: CIImage?) {
    self.zooms = zooms
    cursor = arrow
    var samples = [Sample]()
    for e in events where e.kind != "caret" {
      var x = e.x
      var y = e.y
      if let p = samples.last, p.kind != "hide", e.kind == "move" {
        let k = 1 - exp(-max(0.001, e.time - p.time) / 0.032)
        x = p.x + (x - p.x) * k
        y = p.y + (y - p.y) * k
      }
      samples.append(Sample(time: e.time, x: x, y: y, kind: e.kind))
    }
    points = samples
  }
  func pointer(_ t: Double) -> CGPoint? {
    var a = 0
    var b = points.count
    while a < b {
      let mid = (a + b) / 2
      if points[mid].time <= t { a = mid + 1 } else { b = mid }
    }
    guard a > 0, points[a - 1].kind != "hide" else { return nil }
    let p = points[a - 1]
    if a < points.count, points[a].kind != "hide" {
      let q = points[a]
      let dt = q.time - p.time
      if dt > 0 && dt < 0.15 {
        let u = (t - p.time) / dt
        return CGPoint(x: p.x + (q.x - p.x) * u, y: p.y + (q.y - p.y) * u)
      }
    }
    return CGPoint(x: p.x, y: p.y)
  }
  func frame(_ image: CIImage, at t: Double) -> CIImage {
    let r = image.extent
    var output = image
    var transform = CGAffineTransform.identity
    if let z = zooms.first(where: { $0.start <= t && t <= $0.end }) {
      let s = 1 + (z.scale - 1) * z.strength(t)
      let left = max(0, min(r.width - r.width / s, z.x * r.width - r.width / (2 * s)))
      let low = max(0, min(r.height - r.height / s, (1 - z.y) * r.height - r.height / (2 * s)))
      transform = CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: -left * s, ty: -low * s)
      output = image.transformed(by: transform).cropped(to: r)
    }
    if let cursor, let p = pointer(t) {
      let q = CGPoint(x: p.x * r.width, y: (1 - p.y) * r.height).applying(transform)
      let k = max(18, min(60, r.height * 0.034)) / cursor.extent.height
      let pointer = cursor.transformed(
        by: CGAffineTransform(
          a: k, b: 0, c: 0, d: k, tx: q.x - k * 3, ty: q.y - (cursor.extent.height - 3) * k))
      output = pointer.composited(over: output).cropped(to: r)
    }
    return output
  }
  func composition(_ asset: AVAsset) async throws -> AVVideoComposition {
    try await AVVideoComposition.videoComposition(
      with: asset,
      applyingCIFiltersWithHandler: { request in
        request.finish(
          with: frame(request.sourceImage, at: request.compositionTime.seconds), context: nil)
      })
  }
  static func arrow() -> CIImage? {
    guard
      let ctx = CGContext(
        data: nil, width: 64, height: 88, bitsPerComponent: 8, bytesPerRow: 256,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.setLineJoin(.round)
    ctx.setLineWidth(4)
    ctx.setStrokeColor(gray: 1, alpha: 1)
    ctx.setFillColor(gray: 0.04, alpha: 1)
    ctx.addLines(between: [
      CGPoint(x: 3, y: 85), CGPoint(x: 5, y: 18), CGPoint(x: 21, y: 34), CGPoint(x: 35, y: 4),
      CGPoint(x: 47, y: 10), CGPoint(x: 34, y: 40), CGPoint(x: 57, y: 40),
    ])
    ctx.closePath()
    ctx.drawPath(using: .fillStroke)
    guard let image = ctx.makeImage() else { return nil }
    return CIImage(cgImage: image)
  }
}
enum EditFiles {
  static func events(_ url: URL) throws -> [Sample] {
    let path = url.appendingPathExtension("cursor.jsonl")
    guard FileManager.default.fileExists(atPath: path.path) else { return [] }
    let data = try Data(contentsOf: path, options: .mappedIfSafe)
    return try data.split(separator: 10).map { try JSONDecoder().decode(Sample.self, from: $0) }
      .filter {
        $0.time.isFinite && $0.time >= 0 && (0...1).contains($0.x) && (0...1).contains($0.y)
      }.sorted { $0.time < $1.time }
  }
  @MainActor static func export(
    _ asset: AVURLAsset, plan: RenderPlan, start: Double, end: Double, hevc: Bool
  ) async throws -> URL {
    let folder = asset.url.deletingLastPathComponent()
    let target = folder.appendingPathComponent(
      asset.url.deletingPathExtension().lastPathComponent + " Edited " + UUID().uuidString.prefix(8)
        + ".mp4")
    guard
      let session = AVAssetExportSession(
        asset: asset,
        presetName: hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
      )
    else { throw Failure("Cannot export this video.") }
    session.videoComposition = try await plan.composition(asset)
    session.timeRange = CMTimeRange(
      start: CMTime(seconds: start, preferredTimescale: 60000),
      end: CMTime(seconds: end, preferredTimescale: 60000))
    try await session.export(to: target, as: .mp4)
    return target
  }
}
