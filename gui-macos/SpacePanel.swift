import AppKit

struct SpaceView: Decodable {
  let location, status, totals, skipped, detail, filter: String
  let rows: [String]
  let running, can_scan, can_open: Bool
}

/// A separate window keeps the readings live while an explicit scan runs.
final class SpacePanel: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
  private let model: MonitorModel
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 750, height: 570),
                                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
  private let location = NSTextField(wrappingLabelWithString: "")
  private let status = NSTextField(labelWithString: "")
  private let totals = NSTextField(labelWithString: "")
  private let skipped = NSTextField(wrappingLabelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let search = NSSearchField()
  private var buttons: [Int: NSButton] = [:]
  private var rows: [NSButton] = []
  private var revision = 0
  private var polling = false
  private var timer: Timer?

  init(model: MonitorModel) {
    self.model = model
    super.init()
    window.title = "Analyze space"
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 730, height: 575)
    window.center()
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    let document = NSScrollView()
    document.hasVerticalScroller = true
    document.autohidesScrollers = true
    document.documentView = stack
    window.contentView = document
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.widthAnchor.constraint(equalTo: document.contentView.widthAnchor).isActive = true
    func append(_ v: NSView) {
      stack.addArrangedSubview(v)
      v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
    }
    func controls(_ items: [(String, Int)]) -> NSStackView {
      let bar = NSStackView()
      for (name, tag) in items {
        let b = NSButton(title: name, target: self, action: #selector(press(_:)))
        b.tag = tag
        bar.addArrangedSubview(b)
        buttons[tag] = b
      }
      return bar
    }
    let top = controls([("Local", 2), ("Network", 3), ("Back", 12)])
    search.placeholderString = "Filter names"
    search.delegate = self
    top.addArrangedSubview(search)
    append(top)
    location.isSelectable = true
    location.font = .boldSystemFont(ofSize: 14)
    append(location)
    append(controls([("Scan this folder", 9), ("Cancel", 11), ("Retry", 10), ("Open folder", 8),
                     ("Previous", 6), ("Next", 7)]))
    status.textColor = .secondaryLabelColor
    append(status)
    totals.font = .boldSystemFont(ofSize: 16)
    append(totals)
    for i in 0..<8 {
      let b = NSButton(title: "", target: self, action: #selector(press(_:)))
      b.tag = i + 15
      b.alignment = .left
      b.isBordered = false
      b.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
      b.cell?.lineBreakMode = .byTruncatingMiddle
      b.heightAnchor.constraint(equalToConstant: 23).isActive = true
      rows.append(b)
      append(b)
    }
    append(detail)
    append(skipped)
    let hint = NSTextField(wrappingLabelWithString: "Read only. Select a folder and choose Open folder to explore it. Shared blocks can count toward more than one file.")
    hint.textColor = .secondaryLabelColor
    append(hint)
  }

  func present() {
    if !window.isVisible { request(1) }
    window.makeKeyAndOrderFront(nil)
  }

  @objc private func press(_ sender: NSButton) { request(UInt32(sender.tag)) }
  func controlTextDidChange(_ obj: Notification) { request(13) }
  func windowWillClose(_ notification: Notification) {
    revision += 1
    timer?.invalidate()
    timer = nil
    polling = false
    model.analyze(0, filter: "") { _ in }
    search.stringValue = ""
    for row in rows { row.title = "" }
    for label in [location, status, totals, skipped, detail] { label.stringValue = "" }
  }
  private func request(_ code: UInt32) {
    revision += 1
    let token = revision
    polling = true
    model.analyze(code, filter: code == 13 ? search.stringValue : "") { [weak self] value in
      guard let self = self, token == self.revision else { return }
      self.polling = false
      guard let v = value else {
        self.status.stringValue = "Analyzer unavailable. Reopen the window and try again."
        return
      }
      self.location.stringValue = v.location
      self.status.stringValue = v.status
      self.totals.stringValue = v.totals
      self.skipped.stringValue = v.skipped
      self.detail.stringValue = v.detail
      if self.search.stringValue != v.filter { self.search.stringValue = v.filter }
      for (i, b) in self.rows.enumerated() {
        b.isEnabled = i < v.rows.count
        b.title = b.isEnabled ? v.rows[i] : ""
        b.contentTintColor = b.title.hasPrefix(">") ? .controlAccentColor : .labelColor
      }
      self.buttons[9]?.isEnabled = v.can_scan && !v.running
      self.buttons[8]?.isEnabled = v.can_open
      self.buttons[11]?.isEnabled = v.running
      self.buttons[10]?.isEnabled = !v.running
      if !v.running {
        self.timer?.invalidate()
        self.timer = nil
      } else {
        self.timer?.invalidate()
        let delay = code == 14 ? 0.2 : 0.016
        self.timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
          guard let self = self, !self.polling else { return }
          self.request(14)
        }
      }
    }
  }
}

#if QUALIFICATION
extension SpacePanel {
  /// Use the actual controls with an isolated, disposable fixture.
  @MainActor func qualify() async throws {
    let fm = FileManager.default
    let name = "sd300-space-" + UUID().uuidString
    let folder = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(name)
    try fm.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    try Data(repeating: 1, count: 1024).write(to: folder.appendingPathComponent("nested/one"))
    try Data(repeating: 2, count: 8192).write(to: folder.appendingPathComponent("two"))
    func settle(_ operation: String) async throws {
      for _ in 0..<300 {
        if !polling && timer == nil { return }
        try await Task.sleep(nanoseconds: 20_000_000)
      }
      throw MonitorError("Analyzer timed out at \(operation)")
    }
    func pressButton(_ tag: Int) async throws {
      guard let b = buttons[tag], b.isEnabled else { throw MonitorError("Disabled control \(tag)") }
      b.performClick(nil)
      try await settle(b.title)
    }
    present()
    defer { window.close() }
    try await settle("open")
    guard buttons[9]?.isEnabled == false, rows.allSatisfy({ !$0.isEnabled }) else {
      throw MonitorError("Opening the panel started a scan.")
    }
    try await pressButton(2)
    let dataRoot = "/System/Volumes/Data"
    var parent = URL(fileURLWithPath: dataRoot)
    var components = [dataRoot]
    for expected in ["private", "tmp", name] {
      let target = parent.appendingPathComponent(expected)
      let expectedID = try fm.attributesOfItem(atPath: target.path)[.systemFileNumber] as? NSNumber
      let matches = try fm.contentsOfDirectory(atPath: parent.path).filter { entry in
        guard entry.caseInsensitiveCompare(expected) == .orderedSame, let expectedID else { return false }
        let attrs = try fm.attributesOfItem(atPath: parent.appendingPathComponent(entry).path)
        return (attrs[.systemFileNumber] as? NSNumber) == expectedID
      }
      guard matches.count == 1 else { throw MonitorError("Ambiguous storage fixture component.") }
      parent = parent.appendingPathComponent(matches[0])
      components.append(matches[0])
    }
    for (depth, component) in components.enumerated() {
      search.stringValue = component
      controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
      try await settle("filter")
      guard let row = rows.first(where: { $0.title.hasSuffix("[+] " + component) }) else {
        throw MonitorError("Missing fixture component at depth \(depth). " + status.stringValue)
      }
      row.performClick(nil)
      try await settle("select")
      try await pressButton(8)
    }
    guard location.stringValue.hasSuffix(name), !totals.stringValue.contains("files") else {
      throw MonitorError("The scan target was not confirmed.")
    }
    try await pressButton(9)
    guard totals.stringValue.contains("2 files"), status.stringValue == "Complete",
          let nested = rows.first(where: { $0.title.hasSuffix("[+] nested") }) else {
      throw MonitorError("Expected two files in the controlled folder. " + status.stringValue)
    }
    nested.performClick(nil)
    try await settle("select result")
    try await pressButton(8)
    try await pressButton(12)
    window.contentView?.layoutSubtreeIfNeeded()
    guard totals.stringValue.contains("2 files"), rows[0].bounds.width > 100,
      rows[0].visibleRect.height > 0 else { throw MonitorError("The previous results are not visible.") }
  }
}
#endif
