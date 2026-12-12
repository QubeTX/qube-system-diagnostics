import AppKit
import QuartzCore

struct Reading {
  let id: String
  let title: String
  let value: String
  let sortValue: Double?
}
final class Stock: NSObject, NSTableViewDataSource {
  var rows = [Reading]()
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
    column?.identifier.rawValue == "name" ? rows[row].title : rows[row].value
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let stock = Stock()
let readings = ReadingTable()
let real = readings.makeView()
let plain = NSScrollView()
let stockTable = NSTableView()
for key in ["name","value"] {
  let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
  col.title = key
  col.width = 375
  stockTable.addTableColumn(col)
}
stockTable.usesAlternatingRowBackgroundColors = true
stockTable.dataSource = stock
plain.documentView = stockTable
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 530), styleMask: [.titled], backing: .buffered, defer: false)
window.contentView = real
window.center()
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func refresh(series: String, tick: Int) -> [Double] {
  let data = (0..<16).map { n in
    Reading(id: String(n),title: "Sample process \(n)", value: "\(tick).\(n) % CPU • \(tick+n) MiB",sortValue: nil)
  }
  let start = now()
  if series == "stock" {
    stock.rows = data
    if stockTable.numberOfRows != data.count { stockTable.reloadData() }
    else { stockTable.reloadData(forRowIndexes: IndexSet(integersIn: 0..<16),columnIndexes: IndexSet(integer: 1)) }
  } else {
    readings.rows = data
    readings.reload(real.documentView as! NSTableView)
  }
  let applied = now()
  window.contentView!.layoutSubtreeIfNeeded()
  window.displayIfNeeded()
  let drew = now()
  let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
  CATransaction.flush()
  let submitted = now()
  let work = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1e6
  return [(submitted-start)*1000, (applied-start)*1000, (drew-applied)*1000, (submitted-drew)*1000, work]
}
let order = Array(CommandLine.arguments.dropFirst())
var seriesIndex = 0
var sample = 0
var out = [String: [[Double]]]()
let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
  let key = order[seriesIndex]
  if sample == 0 {
    window.contentView = key == "stock" ? plain : real
    _ = refresh(series:key,tick:0)
  } else {
    out[key,default:[]].append(refresh(series:key,tick:sample))
  }
  sample += 1
  if sample == 21 {
    seriesIndex += 1
    sample = 0
    if seriesIndex == order.count {
      t.invalidate()
      try! JSONSerialization.data(withJSONObject:out).write(to: URL(fileURLWithPath:"table.json"))
      NSApp.terminate(nil)
    }
  }
}
app.run()
