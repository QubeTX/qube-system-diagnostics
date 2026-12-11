import AppKit

final class HistoryChart: NSView {
  var points: [ChartPoint] = []
  var span = 60.0
  var interval = 1.0
  override func draw(_ dirtyRect: NSRect) {
    guard let end = points.last?.date else { return }
    let path = NSBezierPath()
    var previous: Double?
    for point in points where point.date >= end - span {
      guard let value = point.value else {
        previous = nil
        continue
      }
      let p = NSPoint(
        x: (point.date - end + span) / span * bounds.width,
        y: min(100, max(0, value)) / 100 * bounds.height)
      if let previous = previous, point.date - previous <= interval * 1.5 {
        path.line(to: p)
      } else {
        path.move(to: p)
      }
      previous = point.date
    }
    NSColor.systemOrange.setStroke()
    path.lineWidth = 2
    path.stroke()
  }
}
