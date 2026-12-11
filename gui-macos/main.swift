import AppKit
import Foundation

func selfTest() -> Int32 {
  var result: Object = [
    "schema": 1, "success": false, "product": "SD-300", "product_version": buildVersion,
  ]
  defer {
    if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
      FileHandle.standardOutput.write(data)
      FileHandle.standardOutput.write(Data([10]))
    }
  }
  do {
    let engine = try Engine()
    try engine.start()
    let deadline = ProcessInfo.processInfo.systemUptime + 10
    var sample = SDFast()
    while sd300_engine_read_fast_summary(engine.handle, &sample) != 0 {
      guard ProcessInfo.processInfo.systemUptime < deadline else {
        throw MonitorError("Timed out waiting for a live CPU sample.")
      }
      Thread.sleep(forTimeInterval: 0.02)
    }
    guard sample.logical_processors > 0, sample.memory_total_bytes > 0 else {
      throw MonitorError("Missing live summary.")
    }
    result.merge(engine.metadata) { _, b in b }
    result["engine_schema_version"] = sd300_engine_schema_version()
    result["schema"] = 1
    result["live_sequence"] = sample.sequence
    result["logical_processors"] = sample.logical_processors
    result["memory_total_bytes"] = sample.memory_total_bytes
    result["success"] = true
    return 0
  } catch {
    result["error"] = error.localizedDescription
    return 1
  }
}

if CommandLine.arguments.contains("--self-test") { exit(selfTest()) }
let claim = sd300_claim_unix_instance()
if claim != 1 {
  if claim < 0 {
    FileHandle.standardError.write(Data("SD-300 could not claim its lifecycle endpoint.\n".utf8))
  }
  exit(claim == 0 ? 0 : 1)
}
let app = MonitorApplication.shared
let delegate = Application()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
