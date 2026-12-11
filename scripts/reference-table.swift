import AppKit
import QuartzCore

struct Reading {
  let id: String
  let title: String
  let value: String
  let sortValue: Double?
}

final class NativeInventory: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  var count = 0
  func numberOfRows(in tableView: NSTableView) -> Int { count }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column = column else { return nil }
    let field = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTextField
      ?? NSTextField(labelWithString: "")
    field.identifier = column.identifier
    field.stringValue = column.identifier.rawValue == "name" ? "Reading \(row)" : "\(row)"
    return field
  }
}

final class CellInventory: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  var count = 0
  func numberOfRows(in table: NSTableView) -> Int { count }
  func tableView(_ table: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
    column?.identifier.rawValue == "name" ? "Reading \(row)" : "\(row)"
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
let product = ReadingTable()
let reference = NativeInventory()
let cells = CellInventory()
let scroll = product.makeView()
let table = scroll.documentView as! NSTableView
let argument = CommandLine.arguments[1]
let isProduct = argument == "inventory"
if argument == "cells" {
  table.delegate = cells
  table.dataSource = cells
} else if !isProduct {
  table.delegate = reference
  table.dataSource = reference
}
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 950, height: 760),
                      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
let root = NSView(frame: NSRect(x: 0, y: 0, width: 950, height: 760))
let title = NSTextField(labelWithString: "Overview")
title.frame = NSRect(x: 20, y: 695, width: 650, height: 36)
root.addSubview(title)
scroll.frame = NSRect(x: 160, y: 20, width: 770, height: 655)
root.addSubview(scroll)
scroll.isHidden = true
window.contentView = root
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
func pump(_ seconds: TimeInterval) {
  let end = Date(timeIntervalSinceNow: seconds)
  while Date() < end {
    if let event = app.nextEvent(matching: .any, until: min(end, Date(timeIntervalSinceNow: 0.01)), inMode: .default, dequeue: true) {
      app.sendEvent(event)
    }
    app.updateWindows()
    RunLoop.current.run(until: min(end, Date(timeIntervalSinceNow: 0.001)))
  }
}
pump(1.0)
precondition(window.isVisible && window.isKeyWindow && app.isActive)
print("app table rows previous total_ms commit_ms commit_cpu_ms")
for rows in [16, 0, 32, 0, 16, 0, 32, 0, 16, 0, 32] {
  let previous = table.numberOfRows
  let start = ProcessInfo.processInfo.systemUptime
  title.stringValue = rows == 0 ? "Summary" : "Inventory"
  if isProduct {
    product.rows = (0..<rows).map { Reading(id: String($0), title: "Reading \($0)", value: "\($0)", sortValue: Double($0)) }
    product.reload(table)
  } else {
    cells.count = rows
    reference.count = rows
    table.reloadData()
  }
  scroll.isHidden = rows == 0
  root.layoutSubtreeIfNeeded()
  window.displayIfNeeded()
  let commit = ProcessInfo.processInfo.systemUptime
  let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
  CATransaction.flush()
  let end = ProcessInfo.processInfo.systemUptime
  let cpuMs = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1e6
  precondition(table.numberOfRows == rows)
  if rows > 0 && argument == "cells" { precondition(table.preparedCell(atColumn: 0, row: 0)?.stringValue == "Reading 0") }
  if rows > 0 && argument != "cells" { precondition(table.view(atColumn: 0, row: 0, makeIfNecessary: false) != nil) }
  print("trial", argument, rows, previous, (end - start) * 1000, (end - commit) * 1000, cpuMs)
  pump(0.2)
}
window.orderOut(nil)
