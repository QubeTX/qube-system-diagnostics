import AppKit

/// The table owns selection and accessibility rows. Each reusable cell draws
/// one read-only string using the native font, truncation and selection color.
private final class ReadingCell: NSTableCellView {
  private static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    return style
  }()
  private static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
  private var text = ""
  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
  }
  required init?(coder: NSCoder) { return nil }
  override var backgroundStyle: NSView.BackgroundStyle {
    didSet { if backgroundStyle != oldValue { needsDisplay = true } }
  }
  func display(_ value: String) {
    guard value != text else { return }
    text = value
    toolTip = value
    setAccessibilityValue(value)
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    let font = Self.font
    let height = ceil(font.ascender - font.descender + font.leading)
    let rect = NSRect(
      x: 2, y: floor(bounds.midY - height / 2), width: max(0, bounds.width - 4), height: height)
    let color = backgroundStyle == .emphasized ? NSColor.alternateSelectedControlTextColor : .labelColor
    (text as NSString).draw(in: rect, withAttributes: [
      .font: font, .foregroundColor: color, .paragraphStyle: Self.paragraph,
    ])
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

final class ReadingTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  var selectionChanged: (String?) -> Void = { _ in }
  var inspect: (String) -> Void = { _ in }
  var rows: [Reading] = []
  private var displayed: [Reading] = []
  private var reloading = false

  // Process rankings often change both cells at once. Composite the row
  // once while retaining each native cell for focus, tooltips and VoiceOver.
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let identifier = NSUserInterfaceItemIdentifier("reading-row")
    if let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableRowView {
      return view
    }
    let view = NSTableRowView()
    view.identifier = identifier
    view.wantsLayer = true
    view.canDrawSubviewsIntoLayer = true
    return view
  }

  func numberOfRows(in tableView: NSTableView) -> Int { displayed.count }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard displayed.indices.contains(row), let column = column else { return nil }
    let cell =
      tableView.makeView(withIdentifier: column.identifier, owner: nil) as? ReadingCell
      ?? ReadingCell(frame: .zero)
    cell.identifier = column.identifier
    let item = displayed[row]
    cell.display(column.identifier.rawValue == "name" ? item.title : item.value)
    return cell
  }
  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !reloading, let table = notification.object as? NSTableView else { return }
    selectionChanged(
      displayed.indices.contains(table.selectedRow) ? displayed[table.selectedRow].id : nil)
  }
  @objc func open(_ table: NSTableView) {
    if displayed.indices.contains(table.clickedRow) { inspect(displayed[table.clickedRow].id) }
  }
  func tableView(_ table: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
    reload(table)
  }
  func reload(_ table: NSTableView) {
    let selection =
      displayed.indices.contains(table.selectedRow) ? displayed[table.selectedRow].id : nil
    let sort = table.sortDescriptors.first
    let oldCount = displayed.count
    displayed = rows
    if let sort = sort {
      displayed.sort {
        let order: ComparisonResult
        if sort.key == "value", let a = $0.sortValue, let b = $1.sortValue, a != b {
          return sort.ascending ? a < b : a > b
        }
        let a = sort.key == "name" ? $0.title : $0.value
        let b = sort.key == "name" ? $1.title : $1.value
        order = a.localizedStandardCompare(b)
        if order == .orderedSame { return $0.id < $1.id }
        return order == (sort.ascending ? .orderedAscending : .orderedDescending)
      }
    }
    reloading = true
    // Keep existing AppKit row views when a page grows or shrinks. Updating
    // their text in place preserves accessibility elements and avoids rebuilding
    // the common rows when switching between the process and driver inventories.
    if displayed.count > oldCount {
      table.insertRows(at: IndexSet(integersIn: oldCount..<displayed.count), withAnimation: [])
    } else if displayed.count < oldCount {
      table.removeRows(at: IndexSet(integersIn: displayed.count..<oldCount), withAnimation: [])
    }
    table.enumerateAvailableRowViews { _, row in
      guard self.displayed.indices.contains(row) else { return }
      let item = self.displayed[row]
      for (index, column) in table.tableColumns.enumerated() {
        if let cell = table.view(atColumn: index, row: row, makeIfNecessary: false) as? ReadingCell {
          cell.display(column.identifier.rawValue == "name" ? item.title : item.value)
        }
      }
    }
    let index = selection.flatMap { id in displayed.firstIndex(where: { $0.id == id }) }
    if let index = index, table.selectedRow != index {
      table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    } else if index == nil && table.selectedRow != -1 {
      table.deselectAll(nil)
    }
    reloading = false
  }
  func makeView() -> NSScrollView {
    let table = NSTableView()
    table.usesAutomaticRowHeights = false
    // A striped table can stall the first long inventory while Metal compiles
    // the background fill. Keep the native uniform backing and selection.
    table.allowsMultipleSelection = false
    table.identifier = NSUserInterfaceItemIdentifier("readings")
    table.setAccessibilityLabel("Diagnostic readings")
    for (id, name, width) in [("name", "Reading", 220.0), ("value", "Value", 280.0)] {
      let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
      col.title = name
      col.width = width
      col.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
      table.addTableColumn(col)
    }
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.delegate = self
    table.dataSource = self
    table.target = self
    table.doubleAction = #selector(open(_:))
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.documentView = table
    self.reload(table)
    return scroll
  }
}
