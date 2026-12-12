import AppKit

final class HistoryChart: NSView {
  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: overview ? 132 : thermal ? 116 : 72)
  }
  var points: [ChartPoint] = []
  var secondary: [ChartPoint] = []
  var span = 60.0
  var interval = 1.0
  var thermal = false { didSet { if thermal != oldValue { invalidateIntrinsicContentSize() } } }
  var overview = false { didSet { if overview != oldValue { invalidateIntrinsicContentSize() } } }
  var fahrenheit = false
  private func value(_ raw: Double) -> Double { thermal && fahrenheit ? raw * 1.8 + 32 : raw }
  override func draw(_ dirtyRect: NSRect) {
    let end = max(points.last?.date ?? 0, secondary.last?.date ?? 0)
    guard end > 0 else { return }
    let scale: ClosedRange<Double>
    if thermal {
      let values = (points + secondary).filter { $0.date >= end - span }.compactMap {
        $0.value.map(value)
      }
      guard let lo = values.min(), let hi = values.max() else { return }
      let step = fahrenheit ? 10.0 : 5.0
      let lower = floor((lo - 1) / step) * step
      scale = lower...max(lower + 2 * step, ceil((hi + 1) / step) * step)
    } else {
      scale = 0...100
    }
    let plot = bounds.insetBy(dx: 5, dy: 6)
    let width = max(1, plot.width - 46)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
      .foregroundColor: NSColor.secondaryLabelColor,
    ]
    for i in 0...2 {
      let ratio = Double(i) / 2
      let y = plot.minY + ratio * plot.height
      let guide = NSBezierPath()
      guide.move(to: .init(x: plot.minX, y: y))
      guide.line(to: .init(x: plot.minX + width, y: y))
      NSColor.separatorColor.setStroke()
      guide.lineWidth = 0.5
      guide.stroke()
      let number = scale.lowerBound + (scale.upperBound - scale.lowerBound) * ratio
      let unit = thermal ? (fahrenheit ? " °F" : " °C") : "%"
      (String(format: "%.0f", number) + unit).draw(
        at: .init(x: plot.minX + width + 6, y: y - 6), withAttributes: attributes)
    }
    func drawSeries(_ samples: [ChartPoint], color: NSColor) {
      let path = NSBezierPath()
      var previous: Double?
      var lastPoint: NSPoint?
      for sample in samples where sample.date >= end - span {
        guard let raw = sample.value else {
          previous = nil
          continue
        }
        let ratio = (value(raw) - scale.lowerBound) / (scale.upperBound - scale.lowerBound)
        let p = NSPoint(
          x: plot.minX + (sample.date - end + span) / span * width,
          y: plot.minY + min(1, max(0, ratio)) * plot.height)
        if let previous = previous, sample.date - previous <= interval * 1.5 {
          path.line(to: p)
        } else {
          path.move(to: p)
        }
        previous = sample.date
        lastPoint = p
      }
      color.setStroke()
      path.lineWidth = 2
      path.lineJoinStyle = .round
      path.stroke()
      if let p = lastPoint {
        color.setFill()
        NSBezierPath(ovalIn: .init(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)).fill()
      }
    }
    drawSeries(points, color: thermal || overview ? .systemBlue : .controlAccentColor)
    if overview { drawSeries(secondary, color: .systemTeal) }
    if thermal { drawSeries(secondary, color: .systemPurple) }
  }
}
