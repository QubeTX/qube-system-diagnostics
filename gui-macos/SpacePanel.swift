import AppKit

private final class SpaceContent: NSView {
  override var isFlipped: Bool { true }
  var arrange: () -> Void = {}
  override func layout() { super.layout(); arrange() }
}

private final class SpaceTable: NSTableView {
  var navigate: (UInt32) -> Void = { _ in }
  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 36, 76, 124: navigate(26)
    case 51, 123: navigate(12)
    case 126 where event.modifierFlags.contains(.command): navigate(24)
    case 125 where event.modifierFlags.contains(.command): navigate(26)
    default: super.keyDown(with: event)
    }
  }
}

/// The engine owns paths and navigation. This table sends only the identity of
/// a visible item, even when a scan changes its rank between mouse events.
final class SpacePanel: NSObject, NSWindowDelegate, NSSearchFieldDelegate,
                        NSTableViewDelegate, NSTableViewDataSource {
  private let model: MonitorModel
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 930, height: 640),
    styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  private let content = SpaceContent()
  private let path = NSPathControl()
  private let status = NSTextField(labelWithString: "")
  private let volume = NSTextField(labelWithString: "")
  private let skipped = NSTextField(labelWithString: "")
  private let detail = NSTextField(labelWithString: "")
  private let empty = NSTextField(labelWithString: "")
  private let search = NSSearchField()
  private let types = NSPopUpButton()
  private let scope = NSSegmentedControl(labels: ["Volume", "Folder"], trackingMode: .selectOne, target: nil, action: nil)
  private let chart = SpaceChart()
  private let scroll = NSScrollView()
  private let table = SpaceTable()
  private var buttons: [Int: NSButton] = [:]
  private var current: SpaceView?
  private var revision = 0
  private var polling = false
  private var timer: Timer?
  private var folderChart: Bool?
  private var rows: [SpaceView.Entry] { current?.entries ?? [] }
  private var selected: SpaceView.Entry? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil }

  init(model: MonitorModel) {
    self.model = model
    super.init()
    window.title = "Analyze space"
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.contentMinSize = NSSize(width: 780, height: 566)
    window.contentView = content
    window.center()
    func button(_ code: Int, _ title: String, _ symbol: String, _ help: String) {
      let b = NSButton(title: title, target: self, action: #selector(press(_:)))
      b.tag = code
      b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
      b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
      b.toolTip = help
      b.setAccessibilityLabel(help)
      b.identifier = NSUserInterfaceItemIdentifier("space-\(code)")
      buttons[code] = b
      content.addSubview(b)
    }
    button(12, "", "chevron.left", "Back to previous view")
    button(24, "", "arrow.up", "Go to parent folder (⌘↑)")
    button(23, "Home", "house", "Open your home folder")
    button(2, "Local", "internaldrive", "Browse local drives")
    button(3, "Network", "network", "Browse connected shares")
    button(9, "Scan folder", "chart.pie", "Scan this folder and its subfolders")
    button(10, "Retry", "arrow.clockwise", "Retry the last operation")
    button(11, "Cancel", "xmark", "Stop the current operation")
    button(27, "Show in Finder", "magnifyingglass", "Reveal the selected item in Finder")
    button(26, "Open folder", "folder", "Open the selected folder (Return)")
    buttons[9]?.bezelColor = .controlAccentColor
    buttons[23]?.keyEquivalent = "H"
    buttons[12]?.keyEquivalent = "["
    buttons[27]?.keyEquivalent = "r"
    path.target = self
    path.action = #selector(chooseAncestor)
    path.cell?.lineBreakMode = .byTruncatingMiddle
    path.isEditable = false
    path.setAccessibilityLabel("Current location")
    scope.target = self
    scope.action = #selector(changeScope)
    scope.setAccessibilityLabel("Storage chart area")
    chart.select = { [weak self] id in self?.select(id, reveal: true) }
    search.delegate = self
    search.placeholderString = "Filter names"
    search.setAccessibilityLabel("Filter names")
    types.target = self
    types.action = #selector(changeType)
    types.setAccessibilityLabel("File type in scanned folder")
    for label in [status, volume, skipped, detail, empty] {
      label.lineBreakMode = .byTruncatingMiddle
      label.textColor = .secondaryLabelColor
      label.font = .systemFont(ofSize: 12)
    }
    status.font = .systemFont(ofSize: 13, weight: .medium)
    status.textColor = .labelColor
    empty.alignment = .center
    volume.alignment = .center
    detail.isSelectable = true
    skipped.isSelectable = true
    table.setAccessibilityLabel("Folders and files")
    table.style = .inset
    table.rowHeight = 28
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    for (id, title, width) in [("name", "Name", 260.0), ("size", "Size", 100.0), ("share", "Of volume", 98.0)] {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
      column.title = title
      column.width = width
      column.minWidth = id == "name" ? 125 : width
      column.resizingMask = id == "name" ? .autoresizingMask : []
      if id != "name" { column.headerCell.alignment = .right }
      table.addTableColumn(column)
    }
    table.allowsColumnReordering = false
    table.delegate = self
    table.dataSource = self
    table.target = self
    table.doubleAction = #selector(openRow)
    table.navigate = { [weak self] code in self?.navigate(code) }
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 9
    scroll.layer?.masksToBounds = true
    for item: NSView in [path, volume, scope, chart, status, skipped, search, types, scroll, detail, empty] {
      content.addSubview(item)
    }
    content.arrange = { [weak self] in self?.arrange() }
    window.initialFirstResponder = table
    buttons.values.forEach { $0.isEnabled = false }
  }

  private func arrange() {
    let width = content.bounds.width, height = content.bounds.height
    let split: CGFloat = chart.isHidden ? 16 : 270
    let listWidth = width - split - 16
    func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
      let frame = NSRect(x: x, y: y, width: w, height: max(0, h))
      if view.frame != frame { view.frame = frame }
    }
    var x: CGFloat = 13
    for code in [12, 24, 23, 2, 3] {
      guard let button = buttons[code] else { continue }
      let w = max(38, button.fittingSize.width + 10)
      place(button, x, 10, w, 32)
      x += w + 2
    }
    for code in [9, 10, 11] { place(buttons[code]!, width-163, 10, 150, 32) }
    place(path, 16, 47, width-32, 25)
    place(scope, 18, 81, 232, 26)
    place(volume, 14, 113, 240, 18)
    place(chart, 18, 135, 232, height-164)
    let typeWidth: CGFloat = types.isHidden ? 0 : 140
    place(types, width-151, 78, 140, 31)
    place(search, split, 82, listWidth-typeWidth, 24)
    place(scroll, split, 116, listWidth, height-239)
    place(empty, split+12, scroll.frame.midY, listWidth-24, 22)
    place(detail, split, height-113, listWidth, 18)
    place(buttons[27]!, split-3, height-88, 164, 32)
    place(buttons[26]!, width-152, height-88, 139, 32)
    place(status, split, height-49, listWidth, 19)
    place(skipped, split, height-26, listWidth, 17)
  }

  func present() {
    if !window.isVisible {
      request(23)
      window.makeFirstResponder(table)
    }
    window.makeKeyAndOrderFront(nil)
  }

  func windowWillClose(_ notification: Notification) {
    revision += 1
    timer?.invalidate()
    timer = nil
    polling = false
    model.analyze(0, filter: "") { _ in }
    current = nil
    folderChart = nil
    search.stringValue = ""
    path.pathItems = []
    path.toolTip = nil
    for field in [status, skipped, detail, volume, empty] {
      field.stringValue = ""
      field.toolTip = nil
    }
    table.reloadData()
    chart.clear()
    buttons.values.forEach { $0.isEnabled = false }
  }

  @objc private func chooseAncestor() {
    guard let item = path.clickedPathItem, let i = path.pathItems.firstIndex(of: item),
      let current = current, current.can_scan, i < current.parent_depth else { return }
    request(UInt32(99 + current.parent_depth - i))
  }
  @objc private func changeType() { request(UInt32(30 + types.indexOfSelectedItem)) }
  @objc private func changeScope() {
    folderChart = scope.selectedSegment == 1
    if let v = current {
      updateShareHeader(v)
      table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<rows.count), columnIndexes: IndexSet(integer: 2))
    }
    updateSelection()
  }
  @objc private func openRow() {
    if table.clickedRow >= 0 { navigate(26) }
  }
  @objc private func press(_ sender: NSButton) { navigate(UInt32(sender.tag)) }
  private func navigate(_ code: UInt32) {
    guard buttons[Int(code)]?.isEnabled == true else { return }
    if code == 26 || code == 27 {
      guard let item = selected else { return }
      request(code, input: String(item.id))
    } else { request(code) }
  }
  func controlTextDidChange(_ obj: Notification) { request(13, input: search.stringValue) }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    if command == #selector(NSResponder.moveDown(_:)) || command == #selector(NSResponder.insertNewline(_:)) {
      window.makeFirstResponder(table)
      if command == #selector(NSResponder.insertNewline(_:)) { navigate(26) }
      return true
    }
    return false
  }

  private func request(_ code: UInt32, input: String = "") {
    revision += 1
    let token = revision
    timer?.invalidate()
    timer = nil
    polling = true
    model.analyze(code, filter: input) { [weak self] value in
      guard let self = self, token == self.revision else { return }
      self.polling = false
      guard let v = value else {
        self.status.stringValue = "Analyzer unavailable. Reopen the window and try again."
        return
      }
      self.apply(v, action: code)
      if v.running {
        self.timer = Timer.scheduledTimer(withTimeInterval: code == 14 ? 0.2 : 0.016, repeats: false) {
          [weak self] _ in self?.request(14)
        }
      }
    }
  }

  private func apply(_ v: SpaceView, action: UInt32) {
    let changed = current?.location != v.location
    let oldSelection = changed ? nil : selected?.id
    current = v
    if changed {
      let pieces = v.location.split(separator: "/").map(String.init)
      let depth = min(pieces.count, v.parent_depth)
      let root = "/" + pieces.dropLast(depth).joined(separator: "/")
      let labels = v.can_scan ? [root == "/System/Volumes/Data" ? "Startup data" : root] + pieces.suffix(depth) : [v.location]
      path.pathItems = labels.enumerated().map { index, name in
        let item = NSPathControlItem()
        item.title = name
        item.image = NSImage(systemSymbolName: index == 0 ? "internaldrive" : "folder", accessibilityDescription: nil)
        return item
      }
      path.toolTip = v.location
    }
    if search.stringValue != v.filter { search.stringValue = v.filter }
    if types.itemTitles != v.kinds {
      types.removeAllItems()
      types.addItems(withTitles: v.kinds)
    }
    types.selectItem(at: v.kind)
    types.isHidden = !v.scanned
    let noChart = !v.can_scan || (v.capacity == nil && !v.scanned)
    for item: NSView in [scope, chart, volume] { item.isHidden = noChart }
    volume.stringValue = v.volume.isEmpty ? "Volume capacity unavailable" : v.volume
    scope.setEnabled(v.fitsVolume, forSegment: 0)
    scope.setEnabled(v.scanned, forSegment: 1)
    let small = v.capacity.map { v.matched_bytes < $0.total / 10 } ?? true
    scope.selectedSegment = v.scanned && ((folderChart ?? small) || !v.fitsVolume) ? 1 : 0
    buttons.values.forEach { $0.isEnabled = true }
    buttons[12]?.isEnabled = v.can_back
    buttons[24]?.isEnabled = v.can_scan
    let retry = !v.running && (v.status.hasPrefix("Unavailable") || v.status.hasPrefix("Canceled"))
    buttons[9]?.isHidden = v.running || retry
    buttons[9]?.isEnabled = v.can_scan && !v.running
    buttons[10]?.isHidden = !retry
    buttons[11]?.isHidden = !v.running
    let count = v.can_scan ? "folders" : "locations"
    let message = v.status == "Choose a location" ? "\(rows.count) \(count)" : v.status
    var summary = [message, v.totals]
    if v.scanned, v.on_disk, let capacity = v.capacity, !v.totals.isEmpty {
      summary.append(SpaceView.share(v.scan_bytes, capacity.total) + " of volume")
    }
    status.stringValue = summary.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    skipped.stringValue = v.notice.isEmpty ? v.skipped : v.notice
    for field in [status, skipped] { field.toolTip = field.stringValue }
    empty.isHidden = !rows.isEmpty
    empty.stringValue = v.running ? "Reading folder…" : !v.filter.isEmpty || v.kind != 0 ? "No matching items"
      : v.totals.isEmpty ? v.status : v.totals
    table.tableColumns[1].isHidden = !v.scanned
    table.tableColumns[2].isHidden = !v.scanned
    table.tableColumns[1].title = v.on_disk ? "On disk" : "File size"
    updateShareHeader(v)
    table.reloadData()
    if let id = oldSelection, rows.contains(where: { $0.id == id }) {
      select(id, reveal: action != 14)
    } else if let id = v.selected {
      select(id, reveal: true)
    } else { table.deselectAll(nil) }
    if changed && action != 13 { window.makeFirstResponder(table) }
    updateSelection()
    content.needsLayout = true
  }

  private func updateShareHeader(_ v: SpaceView) {
    table.tableColumns[2].title = scope.selectedSegment == 0 ? "Of volume"
      : v.kind == 0 && v.filter.isEmpty ? "Of folder" : "Of matches"
  }

  private func select(_ id: UInt64, reveal: Bool) {
    guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
    table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
    if reveal { table.scrollRowToVisible(i) }
  }

  func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }
  private func updateSelection() {
    guard let v = current else { return }
    buttons[26]?.isEnabled = selected?.directory == true
    buttons[27]?.isEnabled = selected != nil && v.can_scan
    if let item = selected, v.scanned {
      detail.stringValue = "\(item.name)  ·  File size \(SpaceView.size(item.logical))  ·  On disk \(item.allocated.map(SpaceView.size) ?? "unavailable")"
    } else {
      detail.stringValue = "Double-click a folder or press Return to open it."
    }
    detail.toolTip = detail.stringValue
    chart.show(v, folder: scope.selectedSegment == 1, selection: selected?.id)
  }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column = column, rows.indices.contains(row), let v = current else { return nil }
    let item = rows[row]
    let id = column.identifier
    let name = id.rawValue == "name"
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? NSTableCellView()
    if cell.textField == nil {
      cell.identifier = id
      let label = NSTextField(labelWithString: "")
      label.lineBreakMode = .byTruncatingMiddle
      label.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(label)
      cell.textField = label
      if name {
        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(icon)
        cell.imageView = icon
        NSLayoutConstraint.activate([
          icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
          icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
          icon.widthAnchor.constraint(equalToConstant: 17), icon.heightAnchor.constraint(equalToConstant: 17),
        ])
      } else {
        label.alignment = .right
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
      }
      NSLayoutConstraint.activate([
        label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: name ? 27 : 0),
        label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -5),
        label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      ])
    }
    if name {
      cell.imageView?.image = NSImage(systemSymbolName: !v.can_scan ? "internaldrive" : item.directory ? "folder.fill" : "doc",
                                      accessibilityDescription: item.directory ? "Folder" : "File")
      cell.imageView?.contentTintColor = item.directory ? .systemBlue : .secondaryLabelColor
      cell.textField?.stringValue = item.name
    } else {
      let base = scope.selectedSegment == 1 ? v.matched_bytes : (v.capacity?.total ?? v.scan_bytes)
      cell.textField?.stringValue = id.rawValue == "size" ? SpaceView.size(item.bytes) : SpaceView.share(item.bytes, base)
    }
    cell.toolTip = cell.textField?.stringValue
    return cell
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
    try Data(repeating: 1, count: 1024).write(to: folder.appendingPathComponent("nested/one.jpg"))
    try Data(repeating: 2, count: 8192).write(to: folder.appendingPathComponent("two.txt"))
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
    guard current?.can_scan == true, current?.scanned == false, current?.capacity != nil,
          search.currentEditor() == nil, table.numberOfRows == rows.count else {
      throw MonitorError("Home did not open in browse mode with drive capacity. " + status.stringValue)
    }
    let home = current?.location
    try await pressButton(24)
    guard current?.location != home else { throw MonitorError("Parent did not move up.") }
    try await pressButton(12)
    guard current?.location == home else { throw MonitorError("Back did not restore Home.") }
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
      guard let row = rows.first(where: { $0.name == component }) else {
        throw MonitorError("Missing fixture component at depth \(depth). " + status.stringValue)
      }
      select(row.id, reveal: true)
      try await pressButton(26)
    }
    guard current?.location.hasSuffix(name) == true, current?.scanned == false else {
      throw MonitorError("The scan target was not confirmed.")
    }
    try await pressButton(9)
    guard current?.totals.contains("2 files") == true, current?.status == "Complete",
          rows.count == 2, buttons[27]?.isEnabled == true, !chart.isHidden,
          let nested = rows.first(where: { $0.name == "nested" }) else {
      throw MonitorError("Expected two files in the controlled folder. " + status.stringValue)
    }
    scope.selectedSegment = 1
    changeScope()
    guard chart.accessibilityLabel() == "Folder storage" else { throw MonitorError("Chart scope failed.") }
    types.selectItem(at: 1)
    changeType()
    try await settle("file type")
    guard rows.count == 1, rows.first == nested, current?.matched_bytes == nested.bytes else {
      throw MonitorError("Filtering did not preserve the nested image.")
    }
    table.navigate(26)
    try await settle("drill")
    guard current?.location.hasSuffix("/nested") == true else { throw MonitorError("Drill failed.") }
    try await pressButton(12)
    window.setContentSize(window.contentMinSize)
    content.layoutSubtreeIfNeeded()
    guard current?.totals.contains("2 files") == true, rows.first == nested,
      table.visibleRect.width > 100, table.visibleRect.height > 0, types.indexOfSelectedItem == 1,
      !chart.frame.intersects(scroll.frame), chart.visibleRect.height > 300,
      !buttons[9]!.frame.intersects(buttons[3]!.frame)
    else { throw MonitorError("Previous results or layout failed at minimum size.") }
  }
}
#endif
