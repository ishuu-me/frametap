import AVFoundation
import SwiftUI

@main struct Alignment {
  @MainActor static func main() async throws {
    var checks = 0
    let displays = [
      CGRect(x: 0, y: 0, width: 1470, height: 956),
      CGRect(x: -1920, y: 20, width: 1920, height: 1080),
      CGRect(x: 140, y: -1440, width: 2560, height: 1440),
      CGRect(x: 1470, y: -220, width: 1440, height: 2560),
    ]
    for d in displays {
      for factor in [1.0, 2.0] {
        for box in [d, CGRect(x: d.origin.x + 105, y: d.origin.y + 64, width: 640, height: 360)] {
          for height in [720, 1080, 1440, 2160] {
            let c = Recorder.config(
              width: Int(box.width * factor), height: Int(box.height * factor), fps: 60,
              native: false, cursor: false, quality: height)
            let size = CGSize(width: c.width, height: c.height)
            precondition(!c.captureMicrophone && !c.showsCursor && c.capturesAudio)
            for f in [0.01, 0.25, 0.5, 0.77, 0.99] {
              let p = CGPoint(x: box.minX + box.width * f, y: box.minY + box.height * (1 - f))
              let q = Target.normalized(p, in: box, output: size)!
              precondition(
                abs(q.x - f) * size.width < 1.1 && abs(q.y - (1 - f)) * size.height < 1.1)
              let plan = RenderPlan(
                [], [Sample(time: 1, x: q.x, y: q.y, kind: "click")], RenderPlan.arrow())
              precondition(plan.pointer(1) == q && plan.pointer(0.9) == nil)
              checks += 1
            }
            precondition(
              Target.normalized(CGPoint(x: box.minX - 1, y: box.midY), in: box, output: size) == nil
            )
          }
        }
      }
    }
    var clock = MovieClock(first: 25)
    clock.toggle(at: 30)
    precondition(clock.elapsed(34) == 5)
    clock.toggle(at: 38)
    precondition(clock.elapsed(40) == 7)
    let z = Zoom.generate(
      [
        Sample(time: 1, x: 0.5, y: 0.5, kind: "click"),
        Sample(time: 1.2, x: 0.54, y: 0.51, kind: "caret"),
      ], duration: 4)
    precondition(z.count == 1 && z[0].strength(1.3) == 1 && z[0].strength(0) == 0)
    let s = EditSession(URL(fileURLWithPath: "/tmp/unused.mp4"))
    s.duration = 6
    s.zooms = z
    s.change(z[0], 1, mode: 0)
    precondition(s.zooms[0].start == z[0].start + 1)
    s.change(s.zooms[0], 0.3, mode: 1)
    precondition(s.zooms[0].end > z[0].end + 1)
    s.end = 6
    s.position = 0
    s.addZoom()
    precondition(s.zooms.count == 2 && s.zooms[0].end == s.zooms[1].start)
    s.addZoom()
    precondition(s.zooms.count == 2)
    s.position = 5.2
    s.addZoom()
    precondition(s.zooms.last?.end == 6)
    s.pending?.cancel()
    print("Passed", checks, "coordinate cases, timing and zoom checks")
  }
}
