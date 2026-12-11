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
  private let icon = NSImageView()
  private let name = NSTextField(labelWithString: "")
  private let reading = NSTextField(labelWithString: "")
  private let caption = NSTextField(labelWithString: "")
  private let level = NSLevelIndicator()
  var metric: Metric?
  var onSelect: ((Metric) -> Void)?

  init() {
    super.init(frame: .zero)
    isBordered = false
    title = ""
    focusRingType = .exterior
    wantsLayer = true
    layer?.cornerRadius = 10
    target = self
    action = #selector(openMetric)
    name.font = .systemFont(ofSize: 12, weight: .semibold)
    reading.font = .monospacedDigitSystemFont(ofSize: 24, weight: .medium)
    caption.font = .systemFont(ofSize: 11)
    caption.textColor = .secondaryLabelColor
    for label in [name, reading, caption] {
      label.lineBreakMode = .byTruncatingTail
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    level.levelIndicatorStyle = .continuousCapacity
    level.minValue = 0
    level.maxValue = 1
    level.warningValue = 2
    level.criticalValue = 2
    level.isEditable = false
    for child in [icon, name, reading, caption, level] {
      child.setAccessibilityElement(false)
      child.translatesAutoresizingMaskIntoConstraints = false
      addSubview(child)
    }
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      icon.topAnchor.constraint(equalTo: topAnchor, constant: 11),
      icon.widthAnchor.constraint(equalToConstant: 16),
      icon.heightAnchor.constraint(equalToConstant: 16),
      name.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
      name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
      name.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
      reading.leadingAnchor.constraint(equalTo: icon.leadingAnchor),
      reading.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 2),
      reading.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
      caption.leadingAnchor.constraint(equalTo: icon.leadingAnchor),
      caption.topAnchor.constraint(equalTo: reading.bottomAnchor, constant: 1),
      caption.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
      level.leadingAnchor.constraint(equalTo: icon.leadingAnchor),
      level.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      level.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
      level.heightAnchor.constraint(equalToConstant: 4),
    ])
  }
  required init?(coder: NSCoder) { return nil }
  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
  override func updateLayer() {
    layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    layer?.borderColor = NSColor.separatorColor.cgColor
    layer?.borderWidth = 0.5
  }
  override var wantsUpdateLayer: Bool { true }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  func display(_ value: Metric) {
    guard metric != value else { return }
    if metric?.symbol != value.symbol {
      icon.image = NSImage(systemSymbolName: value.symbol, accessibilityDescription: nil)
    }
    metric = value
    name.stringValue = value.label
    reading.stringValue = value.value
    caption.stringValue = value.caption
    let color: NSColor
    switch value.section {
    case .cpu: color = .systemBlue
    case .memory: color = .systemTeal
    case .gpu: color = .systemPurple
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
    icon.contentTintColor = color
    level.fillColor = color
    level.isHidden = value.fraction == nil
    if let fraction = value.fraction { level.doubleValue = min(1, max(0, fraction)) }
    setAccessibilityLabel(value.label)
    setAccessibilityValue(
      [value.value, value.caption].filter { !$0.isEmpty }.joined(separator: ", "))
    toolTip = [value.label, value.value, value.caption].filter { !$0.isEmpty }.joined(
      separator: " · ")
  }
  @objc private func openMetric() { if let metric = metric { onSelect?(metric) } }
}

final class MetricGrid: NSView {
  private var buttons: [MetricButton] = []
  private var reusableButtons: [MetricButton] = []
  var onSelect: ((Metric) -> Void)?
  private var columns: Int { bounds.width >= 720 ? (buttons.count > 4 ? 3 : 4) : 2 }
  private var measuredColumns = 2
  private let heightPerRow: CGFloat = 92
  private let gap: CGFloat = 8
  override var intrinsicContentSize: NSSize {
    let rows = (buttons.count + columns - 1) / columns
    return NSSize(
      width: NSView.noIntrinsicMetric,
      height: CGFloat(rows) * heightPerRow + CGFloat(max(0, rows - 1)) * gap)
  }
  func show(_ values: [Metric]) {
    if buttons.count != values.count {
      while buttons.count > values.count {
        let button = buttons.removeLast()
        button.removeFromSuperview()
        if reusableButtons.count < 8 { reusableButtons.append(button) }
      }
      while buttons.count < values.count {
        let button = reusableButtons.popLast() ?? MetricButton()
        button.onSelect = { [weak self] in self?.onSelect?($0) }
        addSubview(button)
        buttons.append(button)
      }
      invalidateIntrinsicContentSize()
      needsLayout = true
    }
    for (button, value) in zip(buttons, values) { button.display(value) }
    isHidden = values.isEmpty
  }
  override func layout() {
    super.layout()
    if columns != measuredColumns {
      measuredColumns = columns
      invalidateIntrinsicContentSize()
    }
    let n = min(columns, max(1, buttons.count))
    let width = (bounds.width - CGFloat(n - 1) * gap) / CGFloat(n)
    for (index, button) in buttons.enumerated() {
      button.frame = NSRect(
        x: CGFloat(index % n) * (width + gap),
        y: bounds.height - CGFloat(index / n + 1) * heightPerRow - CGFloat(index / n) * gap,
        width: width, height: heightPerRow)
    }
  }
}
