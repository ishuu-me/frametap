import Carbon
import ScreenCaptureKit
import SwiftUI

enum Source: String, CaseIterable {
  case display = "Display"
  case window = "Window"
  case area = "Area"
}
struct Target: Sendable {
  var bounds: CGRect
  var windowID: CGWindowID?
  var owner: pid_t?
  func current() -> CGRect? {
    guard let id = windowID else { return bounds }
    guard
      let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow, .excludeDesktopElements], id)
        as? [[String: Any]], let row = rows.first,
      row[kCGWindowOwnerPID as String] as? pid_t == owner,
      let dict = row[kCGWindowBounds as String] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: dict)
    else { return nil }
    return rect
  }
  static func normalized(_ point: CGPoint, in rect: CGRect, output: CGSize) -> CGPoint? {
    guard rect.contains(point), rect.width > 0, rect.height > 0, output.width > 0, output.height > 0
    else { return nil }
    let scale = min(output.width / rect.width, output.height / rect.height)
    return CGPoint(
      x: 0.5 + (point.x - rect.midX) * scale / output.width,
      y: 0.5 + (point.y - rect.midY) * scale / output.height)
  }
  static func localRect(_ a: CGPoint, _ b: CGPoint, size: CGSize) -> CGRect {
    CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
      .intersection(CGRect(origin: .zero, size: size)).integral
  }
}
@MainActor final class SelectionWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  init(screen: NSScreen, finish: @escaping (CGRect?) -> Void) {
    super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    level = .screenSaver
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    contentView = NSHostingView(rootView: AreaOverlay(finish: finish))
    setFrame(screen.frame, display: true)
    makeKeyAndOrderFront(nil)
  }
}
struct AreaOverlay: View {
  let finish: (CGRect?) -> Void
  @State var rect = CGRect.zero
  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .topLeading) {
        Path { p in
          p.addRect(CGRect(origin: .zero, size: g.size))
          p.addRect(rect)
        }.fill(.black.opacity(0.46), style: FillStyle(eoFill: true))
        Rectangle().stroke(.mint, lineWidth: 2).frame(width: rect.width, height: rect.height)
          .offset(x: rect.minX, y: rect.minY)
        Text(
          rect.width > 0
            ? "\(Int(rect.width)) × \(Int(rect.height)) pt"
            : "Drag to select a region · Esc to cancel"
        ).padding(10).background(.regularMaterial, in: Capsule()).position(
          x: g.size.width / 2, y: 60)
      }.frame(width: g.size.width, height: g.size.height).contentShape(Rectangle()).gesture(
        DragGesture(minimumDistance: 0).onChanged { v in
          rect = Target.localRect(v.startLocation, v.location, size: g.size)
        }.onEnded { _ in finish(rect.width >= 64 && rect.height >= 64 ? rect : nil) })
    }.ignoresSafeArea().onExitCommand { finish(nil) }
  }
}
extension Recorder {
  func pickArea() {
    guard
      let screen = NSScreen.screens.first(where: {
        $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == selected
      })
    else { return }
    selection = SelectionWindow(screen: screen) { [weak self] rect in
      guard let self else { return }
      selection?.orderOut(nil)
      selection = nil
      if let rect {
        area = rect
        areaDisplay = selected
      }
    }
  }
  func windows() {
    Task {
      do {
        let items = try await SCShareableContent.excludingDesktopWindows(
          true, onScreenWindowsOnly: true)
        choices = items.windows.filter {
          $0.windowLayer == 0 && $0.owningApplication != nil
            && $0.owningApplication?.processID != getpid() && $0.frame.width >= 64
            && $0.frame.height >= 64
        }
        if !choices.contains(where: { $0.windowID == windowID }) { windowID = 0 }
        if choices.isEmpty { message = "No other windows available." }
      } catch {
        needsAccess = true
        message = error.localizedDescription
      }
    }
  }
  func targetFilter() async throws -> (SCContentFilter, Target, CGRect?) {
    let items = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    if source == .window {
      guard let w = items.windows.first(where: { $0.windowID == windowID }),
        let owner = w.owningApplication?.processID,
        choices.contains(where: {
          $0.windowID == windowID && $0.owningApplication?.processID == owner
        })
      else { throw Failure("Choose an available window.") }
      return (
        SCContentFilter(desktopIndependentWindow: w),
        Target(bounds: w.frame, windowID: w.windowID, owner: owner), nil
      )
    }
    guard let display = items.displays.first(where: { $0.displayID == selected }) else {
      throw RecordingError.missing
    }
    let excluded = items.applications.filter { $0.processID == getpid() }
    let filter = SCContentFilter(
      display: display, excludingApplications: excluded, exceptingWindows: [])
    let rect = CGDisplayBounds(selected)
    if source == .area {
      guard let area, areaDisplay == selected, CGRect(origin: .zero, size: rect.size).contains(area)
      else { throw Failure("Select a region on this display.") }
      return (filter, Target(bounds: area.offsetBy(dx: rect.minX, dy: rect.minY)), area)
    }
    return (filter, Target(bounds: rect), nil)
  }
}
@MainActor enum Shortcuts {
  static var refs = [EventHotKeyRef]()
  static weak var owner: Recorder?
  static func install(_ r: Recorder) {
    guard owner == nil else { return }
    owner = r
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var key = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x4654_4150
        else { return OSStatus(eventNotHandledErr) }
        let action = key.id
        Task { @MainActor in
          guard let r = Shortcuts.owner else { return }
          if action == 2 { r.pause() } else if r.active { r.stop() } else { r.start() }
        }
        return noErr
      }, 1, &type, nil, nil)
    guard status == noErr else {
      r.message = "Use the menu bar controls. Shortcuts unavailable."
      return
    }
    for (id, key) in [(1, kVK_ANSI_2), (2, kVK_ANSI_P)] {
      var ref: EventHotKeyRef?
      if RegisterEventHotKey(
        UInt32(key), UInt32(cmdKey | shiftKey),
        EventHotKeyID(signature: 0x4654_4150, id: UInt32(id)), GetApplicationEventTarget(), 0, &ref)
        == noErr, let ref
      {
        refs.append(ref)
      } else {
        r.message = "A shortcut is in use. Menu bar controls are available."
      }
    }
  }
}
