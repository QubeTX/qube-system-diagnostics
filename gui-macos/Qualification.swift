#if QUALIFICATION
  import AppKit
  import QuartzCore

  // Observe the main loop itself, including AppKit layout and transaction submission.
  // Exclude only intervals in which the UI loop was actually waiting for events.
  final class MainLoopWork {
    static let shared = MainLoopWork()
    private var activeSince: Double? = ProcessInfo.processInfo.systemUptime
    private var completed = 0.0
    private var observers: [CFRunLoopObserver] = []
    private init() {
      precondition(Thread.isMainThread)
      for (activity, order) in [
        (CFRunLoopActivity.afterWaiting, CFIndex.min),
        (CFRunLoopActivity.beforeWaiting, CFIndex.max),
      ] {
        let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) {
          [weak self] _, event in
          guard let self = self else { return }
          let now = ProcessInfo.processInfo.systemUptime
          if event == .beforeWaiting {
            if let start = self.activeSince {
              self.completed += now - start
              self.activeSince = nil
            }
          } else if self.activeSince == nil {
            self.activeSince = now
          }
        }!
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        observers.append(observer)
      }
    }
    var seconds: Double {
      completed + (activeSince.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0)
    }
  }
  private struct Timing {
    let elapsed: Double
    let work: Double
    var phases: [String: Double] = [:]
    var section: Section?
    init(since start: Double, workStart: Double) {
      work = (MainLoopWork.shared.seconds - workStart) * 1_000_000
      elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000_000
    }
  }

  /// This entry exists only in the dedicated interaction binary. It exercises the
  /// foreground window and its actual AppKit event targets on an isolated HOME.
  @MainActor
  final class InteractionQualification {
    let model: MonitorModel
    let window: NSWindow
    private var cohorts: [Object] = []
    private var phases: [String: Double] = [:]
    private let output: URL
    init(model: MonitorModel, window: NSWindow, output: URL) {
      self.model = model
      self.window = window
      self.output = output
    }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func settle() {
      let begin = now
      window.contentView?.layoutSubtreeIfNeeded()
      let laidOut = now
      window.displayIfNeeded()
      let drawn = now
      CATransaction.flush()
      phases["layout"] = (laidOut - begin) * 1_000_000
      phases["display"] = (drawn - laidOut) * 1_000_000
      phases["commit"] = (now - drawn) * 1_000_000
    }
    private func until(
      _ message: @autoclosure () -> String, timeout: Double = 5, condition: () -> Bool
    ) async throws {
      let deadline = now + timeout
      while !condition() {
        if now > deadline {
          throw MonitorError(
            message() + " Active section=" + model.section.title + ", page=" + model.page.title
              + ", rows=" + String(model.page.rows.count) + ", window="
              + NSStringFromRect(window.frame))
        }
        try await Task.sleep(nanoseconds: 1_000_000)
      }
      // The condition observes native AppKit views; commit their pending display immediately.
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

    private func select(_ section: Section, keyboard: Bool) async throws -> Timing {
      guard let table: NSTableView = view("sections", in: window.contentView) else {
        throw MonitorError("Section sidebar missing.")
      }
      let start = now
      let workStart = MainLoopWork.shared.seconds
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
      let dispatched = now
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
        if section.hasSummary {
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
      var sample = Timing(since: start, workStart: workStart)
      sample.phases = phases.merging(model.lastNavigationPhases) { current, _ in current }
      sample.phases["dispatch"] = (dispatched - start) * 1_000_000
      sample.section = section
      return sample
    }

    private func record(_ values: [Timing], _ kind: String, _ width: Int, _ mode: String) throws {
      guard values.count >= 18, values.allSatisfy({ $0.work > 0 && $0.work <= $0.elapsed + 25 })
      else { throw MonitorError("Invalid " + kind + " timing cohort.") }
      let work = values.map(\.work).sorted()
      let elapsed = values.map(\.elapsed).sorted()
      let rank = Int(ceil(Double(values.count) * 0.95)) - 1
      var row: Object = [
        "kind": kind, "width": width, "height": 760, "mode": mode, "frame_work_n": values.count,
        "frame_work_p95_us": Int(ceil(work[rank])),
        "frame_work_total_max_us": Int(ceil(work.last!)),
        "present_elapsed_max_us": Int(ceil(elapsed.last!)),
      ]
      if let slowest = values.max(by: { $0.work < $1.work }), let section = slowest.section {
        row["slowest_section"] = section.title
        row["slowest_phases_us"] = slowest.phases.mapValues { Int(ceil($0)) }
      }
      if kind == "navigation" {
        row["navigation_samples"] = values.map { sample -> Object in
          ["section": sample.section?.title ?? "", "elapsed_us": Int(ceil(sample.elapsed)),
           "frame_work_us": Int(ceil(sample.work)),
           "phase_us": sample.phases.mapValues { Int(ceil($0)) }]
        }
      }
      if kind != "refresh" {
        row["input_latency_n"] = values.count
        row["input_latency_p95_us"] = Int(ceil(elapsed[rank]))
      }
      var breakdown: [String: Int] = [:]
      for key in ["dispatch", "queue", "sample", "delivery", "apply", "layout", "display", "commit"] {
        let durations = values.compactMap { $0.phases[key] }.sorted()
        if durations.count == values.count { breakdown[key] = Int(ceil(durations[rank])) }
      }
      row["phase_p95_us"] = breakdown
      cohorts.append(row)
    }

    private func menuAction(_ title: String) throws {
      for root in NSApp.mainMenu?.items ?? [] {
        if let item = root.submenu?.item(withTitle: title), let action = item.action,
          item.isEnabled, NSApp.sendAction(action, to: item.target, from: item)
        {
          return
        }
      }
      throw MonitorError("Menu action unavailable: " + title)
    }

    private func checkPreferencesAndExports() async throws {
      let hadTemperature = model.page.rows.contains { $0.value.hasSuffix("°C") }
      try menuAction("Settings…")
      guard
        let settings = NSApp.windows.first(where: { $0.isVisible && $0.title == "SD-300 Settings" }
        ),
        let unit: NSPopUpButton = view("Temperature", in: settings.contentView)
      else { throw MonitorError("Temperature setting missing.") }
      for (title, key, suffix) in [
        ("Fahrenheit", "fahrenheit", "°F"), ("Celsius", "celsius", "°C"),
      ] {
        unit.selectItem(withTitle: title)
        guard unit.sendAction(unit.action, to: unit.target) else {
          throw MonitorError("Unit action failed.")
        }
        try await until("Temperature setting was not applied.") {
          self.model.settings.temperature_unit == key
            && (!hadTemperature || self.model.page.rows.contains { $0.value.hasSuffix(suffix) })
        }
      }
      settings.close()
      window.makeKeyAndOrderFront(nil)
      _ = try await select(.memory, keyboard: true)
      guard let memoryDetails: NSButton = view("reading-disclosure", in: window.contentView),
        !memoryDetails.isHiddenOrHasHiddenAncestor,
        model.page.metrics.contains(where: { $0.label == "Memory in use" })
      else { throw MonitorError("The memory summary and its disclosure must be accessible.") }
      memoryDetails.performClick(nil)
      try await until("Memory details did not expose the captured readings.") {
        guard let table: NSTableView = self.view("readings", in: self.window.contentView) else { return false }
        return !table.isHiddenOrHasHiddenAncestor && table.numberOfRows == self.model.page.rows.count
          && self.model.page.rows.contains(where: { $0.id == "swap_total_bytes" })
      }
      _ = try await select(.cpu, keyboard: true)
      guard model.page.metrics.filter({ $0.fraction != nil }).count == 1 else {
        throw MonitorError("Expected one live total CPU utilization reading.")
      }
      guard let disclosure: NSButton = view("reading-disclosure", in: window.contentView),
        !disclosure.isHiddenOrHasHiddenAncestor else { throw MonitorError("Processor readings disclosure missing.") }
      disclosure.performClick(nil)
      try await until("Expanded processor readings differ from the collected inventory.") {
        guard let table: NSTableView = self.view("readings", in: self.window.contentView) else { return false }
        return !table.isHiddenOrHasHiddenAncestor && table.numberOfRows == self.model.page.rows.count
      }
      guard let search: NSSearchField = view("reading-search", in: window.contentView),
        let table: NSTableView = view("readings", in: window.contentView),
        let inspector: NSButton = view("reading-inspector", in: window.contentView)
      else { throw MonitorError("Reading controls missing.") }
      window.makeFirstResponder(search)
      guard let editor = search.currentEditor() else {
        throw MonitorError("Search has no active field editor.")
      }
      editor.insertText("sd300-no-matching-reading")
      try await until("Filter did not clear unmatched readings.") { table.numberOfRows == 0 }
      editor.selectAll(nil)
      editor.deleteBackward(nil)
      try await until("Clearing the filter did not restore readings.") { table.numberOfRows > 0 }
      guard let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true),
        cell.accessibilityRole() == .staticText,
        let title = cell.accessibilityValue() as? String,
        self.model.page.rows.contains(where: { $0.title == title })
      else { throw MonitorError("The reading cell did not expose the displayed label to accessibility.") }
      table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
      inspector.performClick(nil)
      try await until("Reading inspector did not open for the selected row.") {
        self.model.inspectedID != nil
          && NSApp.windows.contains { $0.title == "Reading inspector" && $0.isVisible }
      }
      NSApp.windows.first { $0.title == "Reading inspector" }?.close()
      for (title, stem) in [
        ("Export redacted snapshot…", "sd300-redacted-snapshot-"),
        ("Export capabilities…", "sd300-capabilities-"),
      ] {
        try menuAction(title)
        try await until("No completed report from " + title, timeout: 20) {
          self.model.notice.hasPrefix("Exported to ") && self.model.notice.contains(stem)
        }
      }
    }

    private func checkThermalInventory() throws {
      let fans: [Object] = [
        ["label": "Unavailable fan"], ["label": "Intake", "rpm": 1600],
        ["label": "Exhaust", "speed_percent": 0, "rpm": 0],
      ]
      var topics: [Int: Object] = [
        3: ["availability": "available", "freshness": "current", "data": ["thermals": ["fans": fans]]],
        5: ["availability": "available", "freshness": "current", "data": ["drives": [["device_id": "diskA", "model": "SSD", "temperature_celsius": 42]]]],
      ]
      var builder = PageBuilder(.thermals, topics, [:], Preferences())
      let page = builder.build()
      let available = page.metrics.filter { $0.sensorGroup == "Fans" }
      guard available.map(\.label) == ["Intake", "Exhaust"],
        available.map(\.value) == ["1600 RPM", "0%"],
        page.metrics.contains(where: { $0.sensorGroup == "Storage" && $0.value == "42.0 °C" }),
        page.rows.contains(where: { $0.group == "Storage" && $0.id == "sensor:drive:diskA" })
      else { throw MonitorError("The grouped view lost an available fan or drive temperature.") }
      topics[3]?["freshness"] = "stale"
      var staleSlow = PageBuilder(.thermals, topics, [:], Preferences())
      let independentDrive = staleSlow.build()
      guard independentDrive.metrics.map(\.sensorGroup) == ["Storage"],
        independentDrive.rows.allSatisfy({ $0.group == "Storage" })
      else { throw MonitorError("Stale thermal readings hid or replaced fresh drive data.") }
      topics[3]?["freshness"] = "current"
      topics[5]?["availability"] = "error"
      var missingHealth = PageBuilder(.thermals, topics, [:], Preferences())
      guard missingHealth.build().metrics.map(\.label) == ["Intake", "Exhaust"] else {
        throw MonitorError("Unavailable drive data appeared in the live thermal summary.")
      }

    }

    func run() async {
      var evidence: Object = [:]
      do {
        try checkThermalInventory()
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
            var nav: [Timing] = []
            var keyboard: [Timing] = []
            var refresh: [Timing] = []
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
              var sample = Timing(
                since: model.qualificationRefreshStart, workStart: model.qualificationWorkStart)
              sample.phases = phases
              refresh.append(sample)
            }
            try record(refresh, "refresh", width, mode)
          }
        }
        _ = try await select(.thermals, keyboard: true)
        guard let disclosure: NSButton = view("reading-disclosure", in: window.contentView) else {
          throw MonitorError("Sensor disclosure missing.")
        }
        if !model.page.metrics.isEmpty {
          guard let grid: MetricGrid = view("summary-metrics", in: window.contentView),
            grid.subviews.count == model.page.metrics.count,
            grid.subviews.allSatisfy({ grid.bounds.contains($0.frame) && $0.frame.height > 0 }),
            disclosure.frame.minY >= grid.frame.maxY
          else { throw MonitorError("Temperature summaries were clipped or overlapped the reading list.") }
        }
        if let path = ProcessInfo.processInfo.environment["SD300_THERMAL_PREVIEW"] {
          let capture = Process()
          capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
          capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
          try capture.run()
          capture.waitUntilExit()
          if capture.terminationStatus != 0 {
            FileHandle.standardError.write(Data("Window preview capture unavailable.\n".utf8))
          }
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
          disclosure.performClick(nil)
          button.performClick(nil)
          try await until("The CPU tile did not reveal its individual channels.") {
            let table: NSTableView? = self.view("readings", in: self.window.contentView)
            return table?.isHiddenOrHasHiddenAncestor == false
              && table?.numberOfRows == self.model.page.rows.filter { $0.group == "CPU" }.count
          }
        }
        window.setContentSize(NSSize(width: 650, height: 420))
        settle()
        for section in Section.allCases {
          _ = try await select(section, keyboard: false)
        }
        _ = try await select(.thermals, keyboard: true)
        try await checkPreferencesAndExports()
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
