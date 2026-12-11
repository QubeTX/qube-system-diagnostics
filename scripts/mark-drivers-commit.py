from pathlib import Path
p=Path("target/trace/src/Qualification.swift")
s=p.read_text()
def inject(a,b):
    global s
    assert s.count(a)==1
    s=s.replace(a,b)
inject("    private var lastSettleStarted = 0.0","    private var lastSettleStarted = 0.0\n    private var firstDrivers = true")
inject("      let previousSection = model.section","""      let trace = section == .drivers && firstDrivers
      if trace { firstDrivers = false; sd300_trace_drivers_begin() }
      defer { if trace { sd300_trace_drivers_end() } }
      let previousSection = model.section""")
inject("      CATransaction.flush()","      sd300_trace_drivers_commit()\n      CATransaction.flush()")
p.write_text(s)
