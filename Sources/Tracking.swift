import AppKit
import ApplicationServices
import Carbon

@MainActor final class Tracking {
  var paused = false
  let target: Target, writer: MovieWriter, typing: Bool
  var ticks: Task<Void, Never>?
  var monitors = [Any]()
  var lastPoint: CGPoint?
  var lastCaret: CGPoint?
  var wasDown = false
  var lastClick = 0.0
  init(target: Target, writer: MovieWriter, typing: Bool) {
    self.target = target
    self.writer = writer
    self.typing = typing
  }
  func start() {
    let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    if let monitor = NSEvent.addGlobalMonitorForEvents(
      matching: mask,
      handler: { [weak self] e in
        guard let p = e.cgEvent?.location else { return }
        self?.click(p, e.timestamp)
      })
    {
      monitors.append(monitor)
    }
    ticks = Task { [weak self] in
      var n = 0
      while !Task.isCancelled {
        self?.sample(n)
        n += 1
        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
      }
    }
  }
  func stop() {
    ticks?.cancel()
    ticks = nil
    monitors.forEach { NSEvent.removeMonitor($0) }
    monitors = []
  }
  func click(_ p: CGPoint, _ time: Double) {
    guard !paused, abs(time - lastClick) > 0.055, let rect = target.current(),
      let point = Target.normalized(p, in: rect, output: writer.size)
    else { return }
    if let owner = target.owner, NSWorkspace.shared.frontmostApplication?.processIdentifier != owner
    {
      return
    }
    writer.event(point, "click", at: time)
    lastClick = time
  }
  func sample(_ n: Int) {
    guard !paused else { return }
    let stamp = nowSeconds()
    let rect = target.current()
    let point = CGEvent(source: nil)?.location
    let down = NSEvent.pressedMouseButtons != 0
    if let point, let rect, let p = Target.normalized(point, in: rect, output: writer.size),
      target.owner == nil
        || target.owner == NSWorkspace.shared.frontmostApplication?.processIdentifier
    {
      if p != lastPoint {
        writer.event(p, "move", at: stamp)
        lastPoint = p
      }
      if down && !wasDown { click(point, stamp) }
    } else if lastPoint != nil {
      writer.event(.zero, "hide", at: stamp)
      lastPoint = nil
    }
    wasDown = down
    guard n % 12 == 0, typing, let rect, AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
      let caret = Self.caret(owner: target.owner),
      let p = Target.normalized(caret, in: rect, output: writer.size)
    else { return }
    if let lastCaret, lastCaret != p { writer.event(p, "caret", at: stamp) }
    lastCaret = p
  }
  static func caret(owner: pid_t?) -> CGPoint? {
    func read(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(e, key as CFString, &value) == .success else {
        return nil
      }
      return value
    }
    guard let app = NSWorkspace.shared.frontmostApplication,
      owner == nil || owner == app.processIdentifier
    else { return nil }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.04)
    guard let ref = read(ax, kAXFocusedUIElementAttribute),
      CFGetTypeID(ref) == AXUIElementGetTypeID()
    else { return nil }
    let element = ref as! AXUIElement
    guard let role = read(element, kAXRoleAttribute) as? String,
      [kAXTextAreaRole, kAXTextFieldRole].contains(role),
      (read(element, kAXSubroleAttribute) as? String) != kAXSecureTextFieldSubrole,
      (read(element, "AXProtectedContent") as? Bool) != true,
      let range = read(element, kAXSelectedTextRangeAttribute),
      CFGetTypeID(range) == AXValueGetTypeID()
    else { return nil }
    var selection = CFRange()
    guard AXValueGetValue(range as! AXValue, .cfRange, &selection), selection.length == 0 else {
      return nil
    }
    var bounds: CFTypeRef?
    guard
      AXUIElementCopyParameterizedAttributeValue(
        element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
      let bounds, CFGetTypeID(bounds) == AXValueGetTypeID()
    else { return nil }
    var rect = CGRect.zero
    guard AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.height > 0 else { return nil }
    return CGPoint(x: rect.midX, y: rect.midY)
  }
}
