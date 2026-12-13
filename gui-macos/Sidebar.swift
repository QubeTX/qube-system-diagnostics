import AppKit

#if QUALIFICATION
enum NavigationProbe {
  static var marks: [String:Double] = [:]
  static func mark(_ label: String, _ start: Double) {
    marks[label] = (ProcessInfo.processInfo.systemUptime - start) * 1_000_000
  }
}
#endif

/// Sidebar rows are navigation targets. Their icon and label share one hit area.
private final class NavigationTable: NSTableView {
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard super.hitTest(point) != nil else { return nil }
    return self
  }
  override func mouseDown(with event: NSEvent) {
    #if QUALIFICATION
      NavigationProbe.mark("mouseDown", event.timestamp)
    #endif
    let index = row(at: convert(event.locationInWindow, from: nil))
    guard index >= 0, event.clickCount == 1,
      event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty
    else {
      super.mouseDown(with: event)
      return
    }
    #if QUALIFICATION
      NavigationProbe.mark("hit", event.timestamp)
    #endif
    window?.makeFirstResponder(self)
    #if QUALIFICATION
      NavigationProbe.mark("focused", event.timestamp)
    #endif
    selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    #if QUALIFICATION
      NavigationProbe.mark("selected", event.timestamp)
    #endif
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
  var selection: Section = .overview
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
