import AVKit
import SwiftUI

struct PlayerSurface: NSViewRepresentable {
  let player: AVPlayer
  func makeNSView(context: Context) -> AVPlayerView {
    let v = AVPlayerView()
    v.player = player
    v.controlsStyle = .none
    return v
  }
  func updateNSView(_ nsView: AVPlayerView, context: Context) {}
}
@MainActor final class EditSession: ObservableObject {
  let asset: AVURLAsset
  let player = AVPlayer()
  var events = [Sample]()
  var arrow = RenderPlan.arrow()
  @Published var duration = 0.0
  @Published var position = 0.0
  @Published var start = 0.0
  @Published var end = 0.0
  @Published var zooms = [Zoom]()
  @Published var selected: UUID?
  @Published var cursor = true
  @Published var hevc = false
  @Published var error = ""
  @Published var saved: URL?
  @Published var busy = false
  @Published var playing = false
  var pending: Task<Void, Never>?
  init(_ url: URL) { asset = AVURLAsset(url: url) }
  func load() async {
    do {
      let seconds = try await asset.load(.duration).seconds
      guard seconds.isFinite, seconds > 0 else { throw Failure("No playable duration.") }
      let url = asset.url
      events = try await Task.detached { try EditFiles.events(url) }.value
      duration = seconds
      end = seconds
      zooms = Zoom.generate(events, duration: seconds)
      selected = zooms.first?.id
      let item = AVPlayerItem(asset: asset)
      player.replaceCurrentItem(with: item)
      update()
      while !Task.isCancelled {
        if playing {
          let t = player.currentTime().seconds
          if t.isFinite { position = min(t, end) }
          if position >= end - 0.02 || player.currentItem?.status == .failed { pause() }
        }
        try await Task.sleep(for: .milliseconds(50))
      }
    } catch is CancellationError {} catch { self.error = error.localizedDescription }
  }
  func plan() -> RenderPlan { RenderPlan(zooms, events, cursor ? arrow : nil) }
  func update() {
    pending?.cancel()
    pending = Task {
      do {
        try await Task.sleep(for: .milliseconds(90))
        let comp = try await plan().composition(asset)
        try Task.checkCancellation()
        player.currentItem?.videoComposition = comp
        if !playing { seek(position) }
      } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
  func pause() {
    player.pause()
    playing = false
  }
  func seek(_ t: Double) {
    position = min(duration, max(0, t))
    player.seek(
      to: CMTime(seconds: position, preferredTimescale: 60000), toleranceBefore: .zero,
      toleranceAfter: .zero)
  }
  func toggle() {
    if playing {
      pause()
      return
    }
    if position < start || position >= end - 0.03 { seek(start) }
    player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 60000)
    player.play()
    playing = true
  }
  func change(_ original: Zoom, _ delta: Double, mode: Int) {
    guard let i = zooms.firstIndex(where: { $0.id == original.id }) else { return }
    let l = i > 0 ? zooms[i - 1].end : 0
    let r = i + 1 < zooms.count ? zooms[i + 1].start : duration
    var z = original
    switch mode {
    case -1: z.start = min(z.end - 0.2, max(l, z.start + delta))
    case 1: z.end = max(z.start + 0.2, min(r, z.end + delta))
    default:
      let d = max(l - z.start, min(delta, r - z.end))
      z.start += d
      z.end += d
    }
    zooms[i] = z
    selected = z.id
    pause()
    seek((z.start + z.end) / 2)
    update()
  }
  var availableEnd: Double {
    if zooms.contains(where: { $0.start <= position && position < $0.end }) { return position }
    return min(end, zooms.first(where: { $0.start > position })?.start ?? end)
  }
  func addZoom() {
    guard position >= start, availableEnd - position >= 0.2 else { return }
    let z = Zoom(start: position, end: min(position + 2, availableEnd), x: 0.5, y: 0.5)
    zooms.append(z)
    zooms.sort { $0.start < $1.start }
    selected = z.id
    pause()
    seek((z.start + z.end) / 2)
    update()
  }
  func export() {
    pause()
    busy = true
    error = ""
    saved = nil
    Task {
      defer { busy = false }
      do {
        saved = try await EditFiles.export(asset, plan: plan(), start: start, end: end, hevc: hevc)
      } catch { self.error = error.localizedDescription }
    }
  }
}
struct ZoomBar: View {
  @ObservedObject var model: EditSession
  let zoom: Zoom, unit: Double
  @State var base: Zoom?
  func drag(_ mode: Int) -> some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { g in
      if base == nil { base = zoom }
      model.change(base ?? zoom, g.translation.width / unit, mode: mode)
    }.onEnded { _ in base = nil }
  }
  var body: some View {
    HStack(spacing: 0) {
      Rectangle().fill(.white.opacity(0.55)).frame(width: 5).gesture(drag(-1))
      Rectangle().fill(.white.opacity(0.001)).gesture(drag(0))
      Rectangle().fill(.white.opacity(0.55)).frame(width: 5).gesture(drag(1))
    }.frame(width: max(14, (zoom.end - zoom.start) * unit), height: 30).background(
      model.selected == zoom.id ? Color.indigo : Color.teal
    ).clipShape(RoundedRectangle(cornerRadius: 5)).offset(x: zoom.start * unit)
  }
}
struct Editor: View {
  @StateObject var m: EditSession
  init(url: URL) { _m = StateObject(wrappedValue: EditSession(url)) }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Edit recording").font(.title2.bold())
        Spacer()
        Text(m.asset.url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
      }
      PlayerSurface(player: m.player).frame(minHeight: 200).background(.black).clipShape(
        RoundedRectangle(cornerRadius: 10))
      if m.duration > 0 {
        HStack {
          Button(m.playing ? "Pause" : "Play") { m.toggle() }.keyboardShortcut(
            .space, modifiers: [])
          Slider(
            value: Binding(
              get: { m.position },
              set: {
                m.pause()
                m.seek($0)
              }), in: 0...m.duration)
          Text(String(format: "%.2f / %.2f s", m.position, m.duration)).monospacedDigit()
        }
        HStack {
          Text("Zooms · \(m.zooms.count)").bold()
          Text("Drag a clip or its edges").foregroundStyle(.secondary)
          Spacer()
          Button("Add zoom") { m.addZoom() }
            .disabled(m.position < m.start || m.availableEnd - m.position < 0.2)
            .help("Move the playhead to a gap inside the trim range")
          Toggle("Cursor", isOn: $m.cursor).onChange(of: m.cursor) { m.update() }
          Button("Reset zooms") {
            m.zooms = Zoom.generate(m.events, duration: m.duration)
            m.selected = m.zooms.first?.id
            m.update()
          }
        }
        GeometryReader { geo in
          let unit = geo.size.width / m.duration
          ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5).fill(.secondary.opacity(0.13))
            ForEach(m.zooms) { z in ZoomBar(model: m, zoom: z, unit: unit) }
            Rectangle().fill(.red).frame(width: 2).offset(x: m.position * unit).allowsHitTesting(
              false)
          }
        }.frame(height: 34)
        if let i = m.zooms.firstIndex(where: { $0.id == m.selected }) {
          HStack {
            Picker("Zoom", selection: $m.selected) {
              ForEach(Array(m.zooms.enumerated()), id: \.element.id) { i, z in
                Text(String(format: "#%d   %.2f–%.2f s", i + 1, z.start, z.end)).tag(Optional(z.id))
              }
            }.frame(width: 220).onChange(of: m.selected) {
              if let z = m.zooms.first(where: { $0.id == m.selected }) {
                m.pause()
                m.seek((z.start + z.end) / 2)
              }
            }
            let z = m.zooms[i]
            Stepper(
              "Move", onIncrement: { m.change(z, 0.1, mode: 0) },
              onDecrement: { m.change(z, -0.1, mode: 0) })
            Stepper(
              "Length", onIncrement: { m.change(z, 0.1, mode: 1) },
              onDecrement: { m.change(z, -0.1, mode: 1) })
            Stepper(
              String(format: "%.1f×", z.scale),
              value: Binding(
                get: { z.scale },
                set: { s in
                  if let j = m.zooms.firstIndex(where: { $0.id == z.id }) {
                    m.zooms[j].scale = s
                    m.update()
                  }
                }), in: 1.1...3, step: 0.1)
            Button("Delete") {
              m.zooms.removeAll { $0.id == z.id }
              m.selected = m.zooms.first?.id
              m.update()
            }
          }
          HStack {
            Text("Focus X")
            Slider(value: $m.zooms[i].x, in: 0...1).onChange(of: m.zooms[i].x) { m.update() }
            Text("Y")
            Slider(value: $m.zooms[i].y, in: 0...1).onChange(of: m.zooms[i].y) { m.update() }
          }
        } else {
          Text("Move the playhead and choose Add zoom to create a close-up.").foregroundStyle(
            .secondary)
        }
        HStack {
          Text(String(format: "In %.2f", m.start)).monospacedDigit()
          Slider(
            value: Binding(
              get: { m.start },
              set: {
                m.pause()
                m.start = max(0, min($0, m.end - 0.1))
                m.seek(m.start)
              }), in: 0...m.duration)
          Text(String(format: "Out %.2f", m.end)).monospacedDigit()
          Slider(
            value: Binding(
              get: { m.end },
              set: {
                m.pause()
                m.end = min(m.duration, max($0, m.start + 0.1))
                m.seek(max(0, m.end - 0.04))
              }), in: 0...m.duration)
        }
        HStack {
          Toggle("HEVC", isOn: $m.hevc)
          Text("Original stays unchanged").foregroundStyle(.secondary)
          Spacer()
          if let url = m.saved {
            Button("Show export") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
          }
          if m.busy { ProgressView().controlSize(.small) }
          Button("Export new MP4") { m.export() }.buttonStyle(.borderedProminent)
        }
      }
      if !m.error.isEmpty { Text(m.error).foregroundStyle(.red) }
    }.disabled(m.busy).padding(20).frame(minWidth: 800, minHeight: 570).task { await m.load() }
      .onDisappear {
        m.pause()
        m.pending?.cancel()
      }
  }
}
