import AppKit

struct SpaceView: Decodable {
  struct Capacity: Decodable { let total, free: UInt64 }
  struct Entry: Decodable, Equatable {
    let id, bytes, logical: UInt64
    let allocated: UInt64?
    let name: String
    let directory: Bool
  }
  let location, status, totals, skipped, filter, volume, notice: String
  let entries: [Entry]
  let capacity: Capacity?
  let kinds: [String]
  let kind, parent_depth: Int
  let matched_bytes, scan_bytes: UInt64
  let selected: UInt64?
  let running, can_scan, can_back, scanned, on_disk: Bool

  static func size(_ bytes: UInt64) -> String {
    var number = Double(bytes)
    for unit in ["B", "KiB", "MiB", "GiB", "TiB", "PiB"] {
      if number < 1024 { return (unit == "B" ? String(bytes) : String(format: "%.1f", number)) + " " + unit }
      number /= 1024
    }
    return String(bytes) + " B"
  }
  static func share(_ bytes: UInt64, _ total: UInt64) -> String {
    guard total > 0 else { return "—" }
    let value = Double(bytes) / Double(total) * 100
    return bytes > 0 && value < 0.1 ? "<0.1%" : String(format: "%.1f%%", value)
  }

  // Shared blocks and snapshots can make allocated sizes exceed reported use.
  // Only partition the volume when the numbers can actually be reconciled.
  var fitsVolume: Bool {
    guard let c = capacity else { return false }
    return on_disk && matched_bytes <= c.total - c.free
  }
}

final class SpaceChart: NSView {
  private struct Slice {
    let title: String
    let bytes: UInt64
    let color: NSColor
    let id: UInt64?
  }
  private static let colors: [NSColor] = [.systemBlue, .systemTeal, .systemOrange, .systemPurple, .systemPink]
  private var slices: [Slice] = []
  private var total: UInt64 = 0
  private var headline = ""
  private var caption = ""
  private var note = ""
  private var selected: UInt64?
  var select: ((UInt64) -> Void)?
  override var isFlipped: Bool { true }
  private var diameter: CGFloat { min(bounds.width - 48, max(120, min(202, bounds.height - 238))) }
  private var center: NSPoint { NSPoint(x: bounds.midX, y: 8 + diameter / 2) }
  private var legendY: CGFloat { diameter + 24 }

  func clear() {
    slices = []
    headline = ""
    caption = ""
    note = ""
    total = 0
    selected = nil
    setAccessibilityValue("")
    needsDisplay = true
  }

  func show(_ value: SpaceView, folder: Bool, selection: UInt64?) {
    slices = []
    selected = selection
    let volume = !folder && value.fitsVolume
    let capacity = value.capacity
    total = volume ? capacity!.total : value.matched_bytes
    if value.scanned {
      var remainder = value.matched_bytes
      for item in value.entries.prefix(Self.colors.count) where item.bytes > 0 {
        slices.append(Slice(title: item.name, bytes: item.bytes, color: Self.colors[slices.count], id: item.id))
        remainder -= min(item.bytes, remainder)
      }
      if remainder > 0 {
        slices.append(Slice(title: "Other matches", bytes: remainder, color: .systemIndigo, id: nil))
      }
    }
    if volume, let c = capacity {
      let used = c.total - c.free
      let other = used - value.matched_bytes
      slices.append(Slice(title: value.scanned ? "Other used" : "Used", bytes: other,
                          color: value.scanned ? .systemGray : .systemBlue, id: nil))
      slices.append(Slice(title: "Free", bytes: c.free, color: .systemGreen, id: nil))
      headline = SpaceView.share(value.scanned ? value.matched_bytes : used, total)
      caption = value.scanned ? "of volume" : "used"
    } else {
      headline = value.scanned ? SpaceView.size(total) : "—"
      caption = value.scanned ? (value.kind == 0 && value.filter.isEmpty ? "in folder" : "matching") : "No capacity"
    }
    if !value.scanned {
      note = "Open a folder, then click Scan folder to see which files take up space."
    } else if !value.on_disk {
      note = "Using file lengths. This volume does not report allocation for every file."
    } else if !value.fitsVolume && capacity != nil {
      note = "Shared blocks can exceed volume use. Showing the folder breakdown."
    } else {
      note = "Shared blocks can count toward more than one file."
    }
    let summary = slices.map { $0.title + " " + SpaceView.share($0.bytes, total) }.joined(separator: ", ")
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel(volume ? "Volume storage" : "Folder storage")
    setAccessibilityValue([headline, caption, summary, note].joined(separator: " "))
    needsDisplay = true
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let dx = point.x - center.x, dy = point.y - center.y
    if point.y >= legendY {
      let index = Int((point.y - legendY) / 22)
      if slices.indices.contains(index), let id = slices[index].id { select?(id) }
    } else if total > 0 && abs(hypot(dx, dy) - (diameter / 2 - 13)) <= 15 {
      let angle = (atan2(dx, -dy) + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
      var cursor: CGFloat = 0
      for slice in slices {
        cursor += 2 * .pi * CGFloat(slice.bytes) / CGFloat(total)
        if angle < cursor {
          if let id = slice.id { select?(id) }
          break
        }
      }
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let radius = diameter / 2 - 13
    var start: CGFloat = -90
    if total == 0 {
      let ring = NSBezierPath(ovalIn: NSRect(x: center.x-radius, y: center.y-radius, width: radius*2, height: radius*2))
      ring.lineWidth = 20
      NSColor.separatorColor.setStroke()
      ring.stroke()
    }
    func label(_ string: String, _ rect: NSRect, _ size: CGFloat, _ weight: NSFont.Weight,
               _ color: NSColor, _ alignment: NSTextAlignment, wrap: Bool = false) {
      let style = NSMutableParagraphStyle()
      style.alignment = alignment
      style.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingMiddle
      (string as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
        attributes: [.foregroundColor: color, .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
                     .paragraphStyle: style])
    }
    label(headline, NSRect(x: 0, y: center.y-21, width: bounds.width, height: 28),
          headline.count > 7 ? 15 : 20, .semibold, .labelColor, .center)
    label(caption, NSRect(x: 0, y: center.y+6, width: bounds.width, height: 17),
          11, .medium, .secondaryLabelColor, .center)
    for (index, slice) in slices.enumerated() {
      let active = slice.id != nil && slice.id == selected
      let span = total > 0 ? 360 * CGFloat(slice.bytes) / CGFloat(total) : 0
      let arc = NSBezierPath()
      arc.lineWidth = active ? 25 : 20
      if span > 0 {
        arc.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start + span)
        slice.color.setStroke()
        arc.stroke()
      }
      start += span
      let y = legendY + CGFloat(index * 22)
      slice.color.setFill()
      NSBezierPath(ovalIn: NSRect(x: 6, y: y + 6, width: 9, height: 9)).fill()
      label(slice.title, NSRect(x: 22, y: y+2, width: bounds.width-88, height: 18),
            12, active ? .semibold : .regular, .labelColor, .left)
      label(SpaceView.share(slice.bytes, total), NSRect(x: bounds.width-65, y: y+2, width: 60, height: 18),
            12, .medium, .labelColor, .right)
    }
    let y = legendY + CGFloat(slices.count * 22) + 9
    label(note, NSRect(x: 5, y: y, width: bounds.width-10, height: max(0, bounds.height-y)),
          11, .regular, .secondaryLabelColor, .left, wrap: true)
  }
}
