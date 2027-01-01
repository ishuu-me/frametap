import AppKit
import SwiftUI

@MainActor final class Lifecycle: NSObject, NSApplicationDelegate {
  let recorder = Recorder()
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard recorder.active else { return .terminateNow }
    recorder.show()
    recorder.message = "Finish saving before quitting."
    recorder.stop()
    return .terminateCancel
  }
}
@main struct FrameTap: App {
  @NSApplicationDelegateAdaptor(Lifecycle.self) var app
  var body: some Scene {
    Window("FrameTap", id: "main") {
      Dashboard(r: app.recorder).frame(width: 530).fixedSize(horizontal: false, vertical: true)
        .onAppear {
          NSApp.activate(ignoringOtherApps: true)
          Shortcuts.install(app.recorder)
          let recorder = app.recorder
          recorder.onSaved = { [weak recorder] url in
            if UserDefaults.standard.object(forKey: "openEditor") as? Bool ?? true {
              recorder?.edit(url)
            }
          }
        }
    }.windowResizability(.contentSize).windowStyle(.hiddenTitleBar)
    MenuBarExtra {
      MenuPanel(r: app.recorder)
    } label: {
      TrayIcon(r: app.recorder)
    }.menuBarExtraStyle(.window)
  }
}
struct TrayIcon: View {
  @ObservedObject var r: Recorder
  var body: some View {
    if r.active {
      HStack {
        Image(systemName: "stop.circle.fill")
        Text(r.countdownValue > 0 ? "\(r.countdownValue)" : r.phase == .paused ? "Paused" : r.time)
          .monospacedDigit()
      }
    } else {
      Image(systemName: "record.circle").accessibilityLabel("FrameTap")
    }
  }
}
struct MenuPanel: View {
  @ObservedObject var r: Recorder
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("FrameTap").bold()
        Spacer()
        Text(r.countdownValue > 0 ? "\(r.countdownValue)" : r.phase == .paused ? "Paused" : r.time)
          .monospacedDigit()
      }
      SoundRow(r: r)
      Control(r: r)
      HStack {
        Button("Show window") { r.show() }
        Spacer()
        Button("Quit") { NSApp.terminate(nil) }.disabled(r.active)
      }
    }.padding(18).frame(width: 300)
  }
}
struct SoundRow: View {
  @ObservedObject var r: Recorder
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "speaker.wave.2.fill").foregroundStyle(.mint)
      Text("System audio").fontWeight(.medium)
      Spacer()
      HStack(spacing: 3) {
        ForEach(0..<16, id: \.self) { i in
          Capsule().fill(Float(i) < r.level * 16 ? Color.mint : Color.secondary.opacity(0.23))
            .frame(width: 3, height: 14)
        }
      }.accessibilityLabel("System audio level").accessibilityValue("\(Int(r.level*100)) percent")
    }
  }
}
struct Control: View {
  @ObservedObject var r: Recorder
  var body: some View {
    HStack {
      if r.phase == .recording || r.phase == .paused {
        Button(r.phase == .paused ? "Resume" : "Pause") { r.pause() }.controlSize(.large)
      }
      Button {
        if r.active { r.stop() } else { r.start() }
      } label: {
        HStack(spacing: 8) {
          Image(systemName: r.active ? "stop.fill" : "circle.fill")
          Text(
            r.phase == .saving
              ? "Saving…"
              : r.phase == .preparing
                ? (r.countdownValue > 0 ? "Cancel · \(r.countdownValue)" : "Starting…")
                : r.active ? "Stop & Save" : "Start Recording"
          ).font(.headline)
        }.frame(maxWidth: .infinity).frame(height: 42).background(
          Color(red: 0.84, green: 0.14, blue: 0.23), in: RoundedRectangle(cornerRadius: 12)
        ).foregroundStyle(.white)
      }.buttonStyle(.plain).disabled(
        r.phase == .saving || (r.phase == .preparing && r.countdownValue == 0))
    }
  }
}
extension Recorder {
  func edit(_ url: URL) {
    let host = NSHostingController(rootView: Editor(url: url))
    let window = NSWindow(contentViewController: host)
    window.title = "FrameTap • Editor"
    window.setContentSize(NSSize(width: 900, height: 680))
    window.center()
    let controller = NSWindowController(window: window)
    editors.append(controller)
    controller.showWindow(nil)
    window.makeKeyAndOrderFront(nil)
  }
  func browse() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.mpeg4Movie]
    panel.directoryURL = folder
    if panel.runModal() == .OK, let url = panel.url { edit(url) }
  }
}
struct Dashboard: View {
  @AppStorage("openEditor") var openEditor = true
  @ObservedObject var r: Recorder
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Image(systemName: "record.circle.fill").font(.title2).foregroundStyle(.red)
        Text("FrameTap").font(.system(size: 19, weight: .bold, design: .rounded))
        Spacer()
        Button("Open editor…") { r.browse() }.disabled(r.active)
        Button("Recordings", systemImage: "folder") { r.openFolder() }.buttonStyle(.borderless)
      }
      VStack(spacing: 11) {
        HStack {
          Circle().fill(r.active ? .red : .mint).frame(width: 7, height: 7)
          Text(r.phase.rawValue.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1.6)
          Spacer()
          Text(r.time).font(.system(size: 34, weight: .medium, design: .rounded)).monospacedDigit()
        }
        HStack(spacing: 16) {
          SoundRow(r: r)
          Divider().frame(height: 15)
          Label("Mic off", systemImage: "mic.slash").opacity(0.75)
        }
      }.foregroundStyle(.white).padding(18).background(
        LinearGradient(
          colors: [
            Color(red: 0.12, green: 0.14, blue: 0.2), Color(red: 0.06, green: 0.07, blue: 0.11),
          ], startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: 16))
      VStack(alignment: .leading, spacing: 11) {
        Picker("Source", selection: $r.source) {
          ForEach(Source.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
        }.labelsHidden().pickerStyle(.segmented).onChange(of: r.source) {
          if r.source == .window { r.windows() }
        }
        if r.source == .window {
          HStack {
            Picker("Window", selection: $r.windowID) {
              Text("Select a window").tag(CGWindowID(0))
              ForEach(r.choices, id: \.windowID) { w in
                Text((w.owningApplication?.applicationName ?? "") + " · " + (w.title ?? ""))
                  .lineLimit(1).tag(w.windowID)
              }
            }
            Button("Refresh") { r.windows() }
          }
        } else {
          HStack {
            Picker("Display", selection: $r.selected) {
              ForEach(r.screens) { s in Text(s.name).tag(s.id) }
            }.onChange(of: r.selected) { r.area = nil }
            if r.source == .area {
              Button(r.area.map { "\(Int($0.width)) × \(Int($0.height)) pt…" } ?? "Select area…") {
                r.pickArea()
              }
            }
          }
        }
        Text(
          r.source == .window
            ? "Other windows are excluded. Audio can include the entire selected app."
            : "All system sound is recorded. Anything visible inside the capture can appear."
        ).foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
        Divider()
        HStack {
          Picker("Up to", selection: $r.quality) {
            Text("720p").tag(720)
            Text("1080p").tag(1080)
            Text("1440p").tag(1440)
            Text("2160p · 4K UHD").tag(2160)
          }
          Picker("FPS", selection: $r.fps) {
            Text("30 fps").tag(30)
            Text("60 fps").tag(60)
          }.labelsHidden().frame(width: 98)
          Toggle("HDR", isOn: $r.hdr).disabled(!Recorder.supportsHDR).onChange(of: r.hdr) {
            if r.hdr { r.compact = true }
          }
        }
        HStack {
          Toggle("HEVC", isOn: $r.compact).disabled(r.hdr)
          Toggle("3s countdown", isOn: $r.countdown)
          Spacer()
          Text(r.estimate).monospacedDigit().foregroundStyle(.secondary)
        }
        Divider()
        HStack {
          Toggle("Auto zoom & cursor", isOn: $r.cursor)
          Spacer()
          Toggle("Caret focus", isOn: $r.typing).disabled(!r.cursor)
        }
        Text(
          r.cursor
            ? "Pointer positions and clicks stay in a local sidecar. Open Edit to preview and export."
            : "The recording hides the cursor. No pointer data is saved."
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Toggle("Open editor after recording", isOn: $openEditor)
        if r.typing && r.cursor && !AXIsProcessTrusted() {
          Button("Allow Accessibility for caret focus…") {
            NSWorkspace.shared.open(
              URL(
                string:
                  "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
          }
        }
        Divider()
        HStack {
          Label("Save to", systemImage: "folder")
          Spacer()
          Text((r.folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(
            .middle
          ).foregroundStyle(.secondary).help(r.folder.path)
          Button("Change…") { r.choose() }
        }
      }.padding(14).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        .disabled(r.active)
      if !r.message.isEmpty {
        Text(r.message).font(.callout).lineLimit(3).help(r.message)
        if r.needsAccess { Button("Open Screen Recording Settings") { r.settings() } }
      }
      if let file = r.last, !r.active {
        HStack {
          Button("Edit last recording") { r.edit(file) }
          Button("Play original") { NSWorkspace.shared.open(file) }
          Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
      }
      Control(r: r)
      Text("⌘⇧2  Start / stop     ·     ⌘⇧P  Pause / resume     ·     Mic stays off").font(.caption)
        .foregroundStyle(.secondary).frame(maxWidth: .infinity)
    }.padding(20).padding(.top, 10).onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
    ) { _ in r.refresh() }
  }
}
