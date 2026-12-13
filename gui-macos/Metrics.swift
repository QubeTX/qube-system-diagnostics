import AppKit

struct Metric: Equatable {
  let label: String
  let value: String
  let caption: String
  let symbol: String
  let section: Section
  var fraction: Double?
  var sensorGroup: String?
}

/// A native button provides keyboard focus, accessibility activation and a
/// single hit target for its label, live value and level indicator.
private final class MetricButton: NSButton {
  // The first lookup of each directional symbol can stall a page switch.
  // Keep both arrows as small, scale-independent AppKit template images.
  private static func transferArrow(up: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
      let direction: CGFloat = up ? 1 : -1
      let path = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 1.5, width: 13, height: 13))
      path.lineWidth = 1.2
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      path.move(to: NSPoint(x: 8, y: 8 - 3.5 * direction))
      path.line(to: NSPoint(x: 8, y: 8 + 3.5 * direction))
      path.move(to: NSPoint(x: 5.25, y: 8 + 0.75 * direction))
      path.line(to: NSPoint(x: 8, y: 8 + 3.5 * direction))
      path.line(to: NSPoint(x: 10.75, y: 8 + 0.75 * direction))
      NSColor.black.setStroke()
      path.stroke()
      return true
    }
    image.isTemplate = true
    return image
  }
  private static let receive = transferArrow(up: false)
  private static let send = transferArrow(up: true)
  private static func image(for symbol: String) -> NSImage? {
    switch symbol {
    case "arrow.down.circle": return receive
    case "arrow.up.circle": return send
    default: return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
  }

  private let icon = NSImageView()
  private let name = NSTextFieldCell(textCell: "")
  private let reading = NSTextFieldCell(textCell: "")
  private let caption = NSTextFieldCell(textCell: "")
  private var level: NSLevelIndicator?
  var metric: Metric?
  var onSelect: ((Metric) -> Void)?

  init() {
    super.init(frame: .zero)
    isBordered = false
    title = ""
    focusRingType = .exterior
    wantsLayer = true
    target = self
    action = #selector(openMetric)
    name.font = .systemFont(ofSize: 12, weight: .semibold)
    reading.font = .monospacedDigitSystemFont(ofSize: 24, weight: .medium)
    caption.font = .systemFont(ofSize: 11)
    caption.textColor = .secondaryLabelColor
    for label in [name, reading, caption] {
      label.lineBreakMode = .byTruncatingTail
      label.isBordered = false
      label.drawsBackground = false
      label.usesSingleLineMode = true
    }
    icon.setAccessibilityElement(false)
    addSubview(icon)
  }

  override var isFlipped: Bool { true }
  override func layout() {
    super.layout()
    let width = max(0, bounds.width - 24)
    icon.frame = NSRect(x: 12, y: 11, width: 16, height: 16)
    level?.frame = NSRect(x: 12, y: bounds.height - 11, width: width, height: 4)
  }
  override var wantsUpdateLayer: Bool { false }
  override func draw(_ dirtyRect: NSRect) {
    let panel = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25),
                             xRadius: 10, yRadius: 10)
    NSColor.controlBackgroundColor.setFill()
    panel.fill()
    NSColor.separatorColor.setStroke()
    panel.lineWidth = 0.5
    panel.stroke()
    super.draw(dirtyRect)
    let width = max(0, bounds.width - 24)
    let nameHeight = ceil(name.cellSize.height)
    name.drawInterior(withFrame: NSRect(x: 34, y: 19 - nameHeight / 2,
                                        width: max(0, width - 22), height: nameHeight), in: self)
    let readingHeight = ceil(reading.cellSize.height)
    reading.drawInterior(withFrame: NSRect(x: 12, y: 29, width: width, height: readingHeight), in: self)
    caption.drawInterior(withFrame: NSRect(x: 12, y: 30 + readingHeight, width: width,
                                            height: ceil(caption.cellSize.height)), in: self)
  }
  required init?(coder: NSCoder) { return nil }
  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  #if QUALIFICATION
    var symbolLookup = 0.0
    var symbolAssignment = 0.0
  #endif
  func display(_ value: Metric) {
    #if QUALIFICATION
      symbolLookup = 0
      symbolAssignment = 0
    #endif
    guard metric != value else { return }
    needsDisplay = true
    let previous = metric
    if previous?.symbol != value.symbol {
      #if QUALIFICATION
        let started = ProcessInfo.processInfo.systemUptime
      #endif
      let image = Self.image(for: value.symbol)
      #if QUALIFICATION
        let fetched = ProcessInfo.processInfo.systemUptime
      #endif
      icon.image = image
      #if QUALIFICATION
        symbolLookup = (fetched - started) * 1_000_000
        symbolAssignment = (ProcessInfo.processInfo.systemUptime - fetched) * 1_000_000
      #endif
    }
    metric = value
    if previous?.label != value.label {
      name.stringValue = value.label
      setAccessibilityLabel(value.label)
    }
    if previous?.value != value.value { reading.stringValue = value.value }
    if previous?.caption != value.caption { caption.stringValue = value.caption }
    let color: NSColor
    switch value.section {
    case .cpu: color = .systemBlue
    case .memory: color = .systemTeal
    case .gpu: color = .systemPurple
    case .network: color = .systemGreen
    case .disk: color = .systemIndigo
    case .thermals:
      switch value.sensorGroup {
      case "CPU": color = .systemBlue
      case "GPU": color = .systemPurple
      case "Battery": color = .systemGreen
      case "Storage": color = .systemTeal
      default: color = .systemOrange
      }
    default: color = .controlAccentColor
    }
    if icon.contentTintColor != color { icon.contentTintColor = color }
    if let fraction = value.fraction {
      if level == nil {
        let bar = NSLevelIndicator()
        bar.levelIndicatorStyle = .continuousCapacity
        bar.minValue = 0
        bar.maxValue = 1
        bar.warningValue = 2
        bar.criticalValue = 2
        bar.isEditable = false
        bar.setAccessibilityElement(false)
        addSubview(bar)
        level = bar
        needsLayout = true
      }
      if level?.fillColor != color { level?.fillColor = color }
      let amount = min(1, max(0, fraction))
      if level?.doubleValue != amount { level?.doubleValue = amount }
    }
    if let level = level, level.isHidden != (value.fraction == nil) {
      level.isHidden = value.fraction == nil
    }
    if previous?.value != value.value || previous?.caption != value.caption {
      setAccessibilityValue([value.value, value.caption].filter { !$0.isEmpty }.joined(separator: ", "))
    }
    if previous?.label != value.label || previous?.value != value.value || previous?.caption != value.caption {
      toolTip = [value.label, value.value, value.caption].filter { !$0.isEmpty }.joined(separator: " · ")
    }
  }
  @objc private func openMetric() { if let metric = metric { onSelect?(metric) } }
}

final class MetricGrid: NSView {
  private var buttons: [MetricButton] = []
  private var visibleCount = 0
  var onSelect: ((Metric) -> Void)?
  private func columns(at width: CGFloat) -> Int {
    if width < 720 { return 2 }
    return (5...6).contains(visibleCount) ? 3 : 4
  }
  private let heightPerRow: CGFloat = 92
  private let gap: CGFloat = 8
  func height(for width: CGFloat) -> CGFloat {
    let columns = columns(at: width)
    let rows = (visibleCount + columns - 1) / columns
    return CGFloat(rows) * heightPerRow + CGFloat(max(0, rows - 1)) * gap
  }
  #if QUALIFICATION
    func profile() -> [String: Double] {
      let live = buttons.prefix(visibleCount)
      return ["symbolLookup": live.reduce(0) { $0 + $1.symbolLookup },
              "symbolAssignment": live.reduce(0) { $0 + $1.symbolAssignment }]
    }
  #endif
  func show(_ values: [Metric]) {
    if visibleCount != values.count {
      // Keep a small set of existing controls in the window across section changes.
      // Hidden slots cannot receive an action, keyboard focus or VoiceOver focus.
      while buttons.count > values.count + 8 {
        buttons.removeLast().removeFromSuperview()
      }
      while buttons.count < values.count {
        let button = MetricButton()
        button.onSelect = { [weak self] in self?.onSelect?($0) }
        addSubview(button)
        buttons.append(button)
      }
      for (index, button) in buttons.enumerated() {
        let shouldHide = index >= values.count
        guard button.isHidden != shouldHide else { continue }
        button.isHidden = shouldHide
        button.isEnabled = !shouldHide
      }
      visibleCount = values.count
      needsLayout = true
    }
    for (button, value) in zip(buttons, values) { button.display(value) }
    isHidden = values.isEmpty
  }
  override func layout() {
    super.layout()
    let n = min(columns(at: bounds.width), max(1, visibleCount))
    let available = max(0, bounds.width - CGFloat(n - 1) * gap)
    for (index, button) in buttons.prefix(visibleCount).enumerated() {
      let column = index % n
      let gutter = CGFloat(column) * gap
      let left = floor(available * CGFloat(column) / CGFloat(n)) + gutter
      let right = column + 1 == n
        ? bounds.width : floor(available * CGFloat(column + 1) / CGFloat(n)) + gutter
      button.frame = NSRect(
        x: left,
        y: bounds.height - CGFloat(index / n + 1) * heightPerRow - CGFloat(index / n) * gap,
        width: max(0, right - left), height: heightPerRow)
    }
  }
}
