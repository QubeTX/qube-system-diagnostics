#if QUALIFICATION
  import AppKit
  import QuartzCore

  /// This entry exists only in the dedicated interaction binary. It exercises the
  /// foreground window and its actual AppKit event targets on an isolated HOME.
  @MainActor
  final class InteractionQualification {
    let model: MonitorModel
    let window: NSWindow
    private var cohorts: [Object] = []
    private let output: URL
    init(model: MonitorModel, window: NSWindow, output: URL) {
      self.model = model
      self.window = window
      self.output = output
    }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func settle() {
      window.contentView?.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      CATransaction.flush()
    }
    private func until(_ message: String, timeout: Double = 5, condition: () -> Bool) async throws {
      let deadline = now + timeout
      while !condition() {
        if now > deadline {
          throw MonitorError(
            message + " Active section=" + model.section.title + ", page=" + model.page.title
              + ", rows=" + String(model.page.rows.count) + ", window="
              + NSStringFromRect(window.frame))
        }
        try await Task.sleep(nanoseconds: 1_000_000)
      }
      // Allow deferred host updates to run before measuring the responding commit.
      await Task.yield()
      settle()
    }
    private func view<T: NSView>(_ identifier: String, in parent: NSView?) -> T? {
      guard let parent = parent else { return nil }
      if parent.identifier?.rawValue == identifier, let view = parent as? T { return view }
      for child in parent.subviews {
        if let found: T = view(identifier, in: child) { return found }
      }
      return nil
    }

    private func select(_ section: Section, keyboard: Bool) async throws -> Double {
      guard let table: NSTableView = view("sections", in: window.contentView) else {
        throw MonitorError("Section sidebar missing.")
      }
      let start = now
      if keyboard {
        let digit = String(section.rawValue + 1)
        guard
          let e = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: start,
            windowNumber: window.windowNumber, context: nil, characters: digit,
            charactersIgnoringModifiers: digit, isARepeat: false, keyCode: 0)
        else { throw MonitorError("Section keyboard shortcut failed.") }
        NSApp.sendEvent(e)
      } else {
        let rect = table.rect(ofRow: section.rawValue)
        let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
          guard
            let e = NSEvent.mouseEvent(
              with: type, location: point, modifierFlags: [], timestamp: start,
              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
              pressure: 1)
          else { throw MonitorError("Cannot create input event.") }
          return e
        }
        NSApp.postEvent(try event(.leftMouseUp), atStart: true)
        window.sendEvent(try event(.leftMouseDown))
      }
      let center = table.convert(
        NSPoint(
          x: table.rect(ofRow: section.rawValue).midX, y: table.rect(ofRow: section.rawValue).midY),
        to: nil)
      let hit = window.contentView.flatMap { $0.hitTest($0.convert(center, from: nil)) }
      try await until(
        "target=\(String(describing: hit.map { type(of:$0) })), sidebar=\(NSStringFromRect(table.frame)). Navigation did not present \(section.title) via \(keyboard ? "keyboard" : "pointer"), sidebar row=\(table.selectedRow), section rect=\(NSStringFromRect(table.rect(ofRow:section.rawValue))), visible=\(NSStringFromRect(table.visibleRect))."
      ) {
        guard self.model.section == section, self.model.page.title == section.title,
          table.selectedRow == section.rawValue
        else { return false }
        if section == .thermals || section == .overview {
          guard
            let disclosure: NSButton = self.view("reading-disclosure", in: self.window.contentView),
            !disclosure.isHiddenOrHasHiddenAncestor
          else { return false }
          if !self.model.page.metrics.isEmpty {
            guard let grid: MetricGrid = self.view("summary-metrics", in: self.window.contentView),
              !grid.isHiddenOrHasHiddenAncestor,
              grid.subviews.count == self.model.page.metrics.count
            else { return false }
          }
          return true
        }
        let readings: NSTableView? = self.view("readings", in: self.window.contentView)
        return readings?.numberOfRows == self.model.page.rows.count
      }
      return (now - start) * 1_000_000
    }

    private func record(_ values: [Double], _ kind: String, _ width: Int, _ mode: String) throws {
      guard values.count >= 18 else { throw MonitorError("Incomplete \(kind) cohort.") }
      let sorted = values.sorted()
      let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
      var row: Object = [
        "kind": kind, "width": width, "height": 760, "mode": mode, "frame_work_n": values.count,
        "frame_work_p95_us": Int(p95.rounded(.up)),
        "frame_work_total_max_us": Int(sorted.last!.rounded(.up)),
      ]
      if kind != "refresh" {
        row["input_latency_n"] = values.count
        row["input_latency_p95_us"] = Int(p95.rounded(.up))
      }
      cohorts.append(row)
    }

    func run() async {
      var evidence: Object = [:]
      do {
        try await until("Initial live processor and memory sample missing.", timeout: 25) {
          self.model.tooltip.contains("CPU ")
        }
        guard let sidebar: NSTableView = view("sections", in: window.contentView),
          sidebar.accessibilityLabel() == "Diagnostic sections",
          sidebar.numberOfRows == Section.allCases.count,
          window.makeFirstResponder(sidebar), window.firstResponder === sidebar
        else { throw MonitorError("The diagnostic tables could not be named or focused.") }
        for width in [950, 1180] {
          window.setContentSize(NSSize(width: width, height: 760))
          settle()
          await Task.yield()
          settle()
          for mode in ["User mode", "Technician mode"] {
            model.change { $0.audience_mode = mode == "User mode" ? "user" : "technician" }
            var nav: [Double] = []
            var keyboard: [Double] = []
            var refresh: [Double] = []
            let order = Array(Section.allCases.dropFirst()) + [.overview]
            for _ in 0..<2 {
              for section in order { nav.append(try await select(section, keyboard: false)) }
            }
            try record(nav, "navigation", width, mode)
            for i in 0..<20 {
              keyboard.append(
                try await select(i.isMultiple(of: 2) ? .cpu : .overview, keyboard: true))
            }
            try record(keyboard, "keyboard", width, mode)
            _ = try await select(.processes, keyboard: true)
            for _ in 0..<20 {
              let previous = model.qualificationRefreshCount
              try await until("A distinct process refresh was not presented.", timeout: 6) {
                self.model.qualificationRefreshCount > previous
              }
              refresh.append((now - model.qualificationRefreshStart) * 1_000_000)
            }
            try record(refresh, "refresh", width, mode)
          }
        }
        _ = try await select(.thermals, keyboard: true)
        guard let disclosure: NSButton = view("reading-disclosure", in: window.contentView) else {
          throw MonitorError("Sensor disclosure missing.")
        }
        if let path = ProcessInfo.processInfo.environment["SD300_THERMAL_PREVIEW"],
          let content = window.contentView,
          let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
        {
          settle()
          content.cacheDisplay(in: content.bounds, to: bitmap)
          try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: path))
        }
        disclosure.performClick(nil)
        try await until("Expanded sensors differ from the captured inventory.") {
          guard let table: NSTableView = self.view("readings", in: self.window.contentView) else {
            return false
          }
          return !table.isHiddenOrHasHiddenAncestor
            && table.accessibilityLabel() == "Diagnostic readings"
            && table.numberOfRows == self.model.page.rows.count
        }
        if let groupMetric = model.page.metrics.first(where: { $0.sensorGroup == "CPU" }),
          let grid: MetricGrid = view("summary-metrics", in: window.contentView),
          let button = grid.subviews.compactMap({ $0 as? NSButton }).first(where: {
            $0.accessibilityLabel() == groupMetric.label
          })
        {
          button.performClick(nil)
          try await until("The CPU tile did not reveal its individual channels.") {
            let table: NSTableView? = self.view("readings", in: self.window.contentView)
            return table?.numberOfRows == self.model.page.rows.filter { $0.group == "CPU" }.count
          }
        }
        evidence["complete"] = true
      } catch {
        evidence["error"] = error.localizedDescription
        evidence["complete"] = false
      }
      evidence["cohorts"] = cohorts
      do {
        try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]).write(
          to: output, options: .atomic)
      } catch {
        FileHandle.standardError.write(Data("Could not save qualification evidence.\n".utf8))
      }
      NSApp.terminate(nil)
    }
  }
#endif
