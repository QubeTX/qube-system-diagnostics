import AppKit

/// The dashboard lays this out alongside the inventory, or below it on narrow windows.
final class ReadingInspector: NSView {
  private let scroll = NSTextView.scrollableTextView()
  private let close = NSButton()
  private var last: Reading?
  private var text: NSTextView { scroll.documentView as! NSTextView }
  var dismiss: () -> Void = {}

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = NSUserInterfaceItemIdentifier("reading-details")
    isHidden = true
    wantsLayer = true
    layer?.cornerRadius = 10
    layer?.masksToBounds = true
    text.isEditable = false
    text.isSelectable = true
    text.textContainerInset = NSSize(width: 12, height: 14)
    text.setAccessibilityLabel("Reading details")
    text.identifier = NSUserInterfaceItemIdentifier("reading-detail-text")
    scroll.borderType = .noBorder
    scroll.autohidesScrollers = true
    close.title = ""
    close.isBordered = false
    close.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close details")
    close.contentTintColor = .secondaryLabelColor
    close.toolTip = "Close details"
    close.target = self
    close.action = #selector(closeDetails)
    addSubview(scroll)
    addSubview(close)
  }
  required init?(coder: NSCoder) { return nil }
  @objc private func closeDetails() { dismiss() }

  override func layout() {
    super.layout()
    scroll.frame = bounds
    close.frame = NSRect(x: bounds.width - 39, y: bounds.height - 31, width: 22, height: 22)
  }

  func show(_ row: Reading?) {
    guard last != row || text.string.isEmpty else { return }
    let changed = last?.id != row?.id
    last = row
    let content = NSMutableAttributedString()
    func line(_ value: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor,
              _ spacing: CGFloat, inset: CGFloat = 0) {
      let style = NSMutableParagraphStyle()
      style.paragraphSpacing = spacing
      style.tailIndent = -inset
      style.lineBreakMode = .byCharWrapping
      content.append(NSAttributedString(string: value + "\n", attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
        .paragraphStyle: style,
      ]))
    }
    line(row?.title ?? "Reading details", 15, .semibold, .labelColor, 5, inset: 26)
    if let row = row {
      line(row.value, 14, .medium, .labelColor, 16)
      for part in row.detail.components(separatedBy: "\n") where !part.isEmpty {
        if let split = part.range(of: ": ") {
          let key = String(part[..<split.lowerBound])
          var value = String(part[split.upperBound...])
          if key.hasSuffix(" Bytes"), let bytes = UInt64(value) {
            value = SpaceView.size(bytes) + "  ·  " + value + " bytes"
          } else if key == "Disk Type" || key == "Filesystem" {
            value = value.uppercased()
          }
          line(key, 11, .medium, .secondaryLabelColor, 2)
          line(value, 13, .regular, .labelColor, 10)
        } else {
          line(part, 13, .regular, .labelColor, 10)
        }
      }
    } else {
      line("Select a reading to see its details.", 13, .regular, .secondaryLabelColor, 0)
    }
    let selection = text.selectedRange()
    text.textStorage?.setAttributedString(content)
    if changed {
      text.scrollRangeToVisible(NSRange(location: 0, length: 0))
    } else if NSMaxRange(selection) <= content.length {
      text.setSelectedRange(selection)
    }
  }
}

/// A tray and outward arrow for exports, three dots in a ring for mixed menus.
/// Template paths inherit AppKit's toolbar, disabled and high-contrast colors.
enum DashboardIcon {
  static let export = make(export: true)
  static let more = make(export: false)
  private static func make(export: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
      NSColor.black.set()
      let path = NSBezierPath()
      path.lineWidth = 1.45
      path.lineJoinStyle = .round
      path.lineCapStyle = .round
      if export {
        path.move(to: NSPoint(x: 2, y: 6.5))
        path.line(to: NSPoint(x: 2, y: 2))
        path.line(to: NSPoint(x: 14, y: 2))
        path.line(to: NSPoint(x: 14, y: 6.5))
        path.move(to: NSPoint(x: 8, y: 5.5))
        path.line(to: NSPoint(x: 8, y: 14.5))
        path.move(to: NSPoint(x: 4.5, y: 11))
        path.line(to: NSPoint(x: 8, y: 14.5))
        path.line(to: NSPoint(x: 11.5, y: 11))
      } else {
        path.appendOval(in: NSRect(x: 1.25, y: 1.25, width: 13.5, height: 13.5))
        for x in [3.5, 7, 10.5] {
          NSBezierPath(ovalIn: NSRect(x: x, y: 7, width: 2, height: 2)).fill()
        }
      }
      path.stroke()
      return true
    }
    image.isTemplate = true
    return image
  }
}
