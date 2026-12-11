import AppKit

final class ReadingTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  var selectionChanged: (String?) -> Void = { _ in }
  var inspect: (String) -> Void = { _ in }
  var rows: [Reading] = []
  private var displayed: [Reading] = []
  private var reloading = false
  func numberOfRows(in tableView: NSTableView) -> Int { displayed.count }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard displayed.indices.contains(row), let column = column else { return nil }
    let cell =
      tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTextField
      ?? NSTextField(labelWithString: "")
    cell.identifier = column.identifier
    cell.lineBreakMode = .byTruncatingTail
    let item = displayed[row]
    cell.stringValue = column.identifier.rawValue == "name" ? item.title : item.value
    cell.toolTip = cell.stringValue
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
    let old = displayed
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
    if old.map(\.id) == displayed.map(\.id) {
      let visible = NSIntersectionRange(
        table.rows(in: table.visibleRect), NSRange(location: 0, length: displayed.count))
      let changes = IndexSet(
        (visible.location..<NSMaxRange(visible)).filter {
          old[$0].value != displayed[$0].value || old[$0].title != displayed[$0].title
        })
      if !changes.isEmpty {
        table.reloadData(
          forRowIndexes: changes, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
      }
    } else {
      table.reloadData()
    }
    if let selection = selection, let i = displayed.firstIndex(where: { $0.id == selection }) {
      table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
    } else {
      table.deselectAll(nil)
    }
    reloading = false
  }
  func makeView() -> NSScrollView {
    let table = NSTableView()
    table.usesAlternatingRowBackgroundColors = true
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
