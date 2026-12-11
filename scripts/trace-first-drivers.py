"""Mark the exact first Drivers commit in a separate stack-sampling build."""
from pathlib import Path
import sys

p = Path(sys.argv[1])
s = p.read_text()
def replace(old, new):
    global s
    assert s.count(old) == 1, old
    s = s.replace(old, new)

replace("    private var lastSettleStarted = 0.0", """    private var lastSettleStarted = 0.0
    private var waitingForDrivers = true
    private var sampler: Process?
    @inline(never) private func traceFirstDriversCommit() -> Double {
      CATransaction.flush()
      return now
    }""")
replace("      CATransaction.flush()\n      let committed = now", """      let committed: Double
      if waitingForDrivers && model.section == .drivers {
        waitingForDrivers = false
        committed = traceFirstDriversCommit()
      } else {
        CATransaction.flush()
        committed = now
      }""")
replace("        for width in [950, 1180] {", """        if let path = ProcessInfo.processInfo.environment["SD300_DRIVERS_TRACE"] {
          let task = Process()
          task.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
          task.arguments = [String(ProcessInfo.processInfo.processIdentifier), "8", "1", "-file", path]
          try task.run()
          sampler = task
          try await Task.sleep(nanoseconds: 650_000_000)
        }
        for width in [950, 1180] {""")
p.write_text(s)
