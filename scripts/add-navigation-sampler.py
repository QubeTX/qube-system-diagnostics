"""Add a one-shot profiler to a temporary qualification build."""
import sys
from pathlib import Path
source=Path(sys.argv[1])
text=source.read_text()
marker="    private var lastSettleStarted = 0.0"
assert text.count(marker)==1
text=text.replace(marker,marker+"\n    private var startedDriverSample = false")
marker="      let previousSection = model.section"
assert text.count(marker)==1
source.write_text(text.replace(marker,marker+"""
      if previousSection == .thermals && section == .drivers && !startedDriverSample,
        let file = ProcessInfo.processInfo.environment["SD300_MAC_SAMPLE_OUTPUT"] {
        startedDriverSample = true
        let sampler = Process()
        sampler.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sampler.arguments = [String(ProcessInfo.processInfo.processIdentifier), "2", "1", "-file", file]
        try sampler.run()
        try await Task.sleep(nanoseconds: 150_000_000)
      }"""))
