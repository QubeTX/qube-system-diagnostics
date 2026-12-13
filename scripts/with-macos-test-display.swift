// Run only on the disposable GitHub-hosted Mac. The test needs room for
// 1180 × 760 points of content, the window title bar, the menu bar and Dock.
import AppKit

func fail(_ reason: String) -> Never {
  FileHandle.standardError.write(Data(("Mac interaction display: \(reason)\n").utf8))
  exit(1)
}

let environment = ProcessInfo.processInfo.environment
guard environment["GITHUB_ACTIONS"] == "true", environment["RUNNER_OS"] == "macOS",
      environment["SD300_RUNNER_ENVIRONMENT"] == "github-hosted",
      CommandLine.arguments.count > 1 else {
  fail("This helper is only for a GitHub-hosted Mac test job.")
}
guard let screen = NSScreen.main else { fail("No desktop is available.") }
let space = screen.visibleFrame
if space.width < 1180 || space.height < 800 {
  let display = CGMainDisplayID()
  let modes = CGDisplayCopyAllDisplayModes(display, nil) as? [CGDisplayMode] ?? []
  let candidates = modes.filter { $0.width >= 1280 && $0.height >= 960 }
  guard let mode = candidates.min(by: { $0.width * $0.height < $1.width * $1.height }) else {
    fail("No suitable mode for the 1180 × 760 content area. Found \(space).")
  }
  var change: CGDisplayConfigRef?
  guard CGBeginDisplayConfiguration(&change) == .success else { fail("Could not begin configuration.") }
  let status = CGConfigureDisplayWithDisplayMode(change, display, mode, nil)
  guard status == .success else {
    CGCancelDisplayConfiguration(change)
    fail("Mode selection failed with \(status.rawValue).")
  }
  // kCGConfigureForAppOnly (0). Quartz restores the original desktop when
  // this wrapper exits, including when a child measurement fails.
  let applied = CGCompleteDisplayConfiguration(change, CGConfigureOption(rawValue: 0))
  guard applied == .success else { fail("Could not apply temporary mode (\(applied.rawValue)).") }
  print("Hosted Mac test desktop \(mode.width) × \(mode.height), previously \(screen.frame.size).")
} else {
  print("Using existing hosted Mac desktop with \(space.size) available.")
}

let test = Process()
test.executableURL = URL(fileURLWithPath: "/usr/bin/env")
test.arguments = Array(CommandLine.arguments.dropFirst())
try test.run()
test.waitUntilExit()
exit(test.terminationStatus)
