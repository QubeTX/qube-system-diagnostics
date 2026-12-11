import AppKit

/// Sidebar rows are navigation targets. Their icon and label share one hit area.
private final class NavigationTable: NSTableView {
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
    window?.makeFirstResponder(self)
    selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
  }
}

final class SectionSidebar: NSObject, NSTableViewDelegate, NSTableViewDataSource {
  var selection: Section = .overview
  var navigate: (Section) -> Void = { _ in }
  func numberOfRows(in tableView: NSTableView) -> Int { Section.allCases.count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    guard let section = Section(rawValue: row) else { return nil }
    let label = NSTextField(labelWithString: section.title)
    let icon = NSImageView(
      image: NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil) ?? NSImage())
    icon.setAccessibilityElement(false)
    icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
    let stack = NSStackView(views: [icon, label])
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 2)
    stack.identifier = NSUserInterfaceItemIdentifier("section-\(row)")
    return stack
  }
  func tableViewSelectionDidChange(_ note: Notification) {
    guard let table = note.object as? NSTableView,
      let section = Section(rawValue: table.selectedRow),
      selection != section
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
