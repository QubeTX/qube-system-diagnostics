import AppKit

/// Sidebar rows are navigation targets. Their icon and label share one hit area.
private final class NavigationTable: NSTableView {
  #if QUALIFICATION
    private(set) var presses = 0
    private(set) var releases = 0
    override func mouseUp(with event: NSEvent) {
      releases += 1
      super.mouseUp(with: event)
    }
  #endif

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard super.hitTest(point) != nil else { return nil }
    return self
  }
  override func mouseDown(with event: NSEvent) {
    let index = row(at: convert(event.locationInWindow, from: nil))
    guard index >= 0, event.clickCount == 1,
      event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty
    else {
      super.mouseDown(with: event)
      return
    }
    #if QUALIFICATION
      presses += 1
    #endif
    window?.makeFirstResponder(self)
    selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
  }
}

private final class SectionCell: NSTableCellView {
  private let icon = NSImageView()
  private let label = NSTextField(labelWithString: "")

  override init(frame: NSRect) {
    super.init(frame: frame)
    icon.setAccessibilityElement(false)
    addSubview(icon)
    addSubview(label)
    imageView = icon
    textField = label
  }
  required init?(coder: NSCoder) { return nil }
  override func layout() {
    super.layout()
    icon.frame = NSRect(x: 6, y: floor((bounds.height - 18) / 2), width: 18, height: 18)
    let height = ceil(label.intrinsicContentSize.height)
    label.frame = NSRect(
      x: 32, y: floor((bounds.height - height) / 2), width: max(0, bounds.width - 34), height: height)
  }
  func display(_ section: Section) {
    label.stringValue = section.title
    icon.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil)
  }
}

final class SectionSidebar: NSObject, NSTableViewDelegate, NSTableViewDataSource {
  #if QUALIFICATION
    @MainActor static func clickState(in table: NSTableView) -> String {
      guard let sidebar = table as? NavigationTable else { return "unexpected table type" }
      return "presses=\(sidebar.presses), releases=\(sidebar.releases), row=\(sidebar.selectedRow)"
    }
    @MainActor static func completedClicks(in table: NSTableView) -> Int? {
      guard let sidebar = table as? NavigationTable, sidebar.presses == sidebar.releases else {
        return nil
      }
      return sidebar.releases
    }
  #endif

  var navigate: (Section) -> Void = { _ in }
  func numberOfRows(in tableView: NSTableView) -> Int { Section.allCases.count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    guard let section = Section(rawValue: row) else { return nil }
    let identifier = NSUserInterfaceItemIdentifier("section-cell")
    let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? SectionCell
      ?? SectionCell(frame: .zero)
    cell.identifier = identifier
    cell.display(section)
    return cell
  }
  func tableViewSelectionDidChange(_ note: Notification) {
    guard let table = note.object as? NSTableView,
      let section = Section(rawValue: table.selectedRow)
    else { return }
    navigate(section)
  }
  func makeView() -> NSScrollView {
    let table = NavigationTable()
    table.identifier = NSUserInterfaceItemIdentifier("sections")
    table.setAccessibilityLabel("Diagnostic sections")
    table.headerView = nil
    table.style = .sourceList
    table.rowHeight = 30
    table.allowsEmptySelection = false
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section")))
    table.dataSource = self
    table.delegate = self
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.documentView = table
    table.reloadData()
    return scroll
  }
}
