#if QUALIFICATION
  import AppKit
  import Darwin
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
    var clickNumber: Int?
    var previousSection: Section?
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
    private var lastSettleStarted = 0.0
    private let output: URL
    init(model: MonitorModel, window: NSWindow, output: URL) {
      self.model = model
      self.window = window
      self.output = output
    }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func settle() {
      let begin = now
      lastSettleStarted = begin
      let layoutCPU = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
      window.contentView?.layoutSubtreeIfNeeded()
      let laidOut = now
      phases["layoutMainCPU"] = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - layoutCPU) / 1000
      window.displayIfNeeded()
      let drawn = now
      let commitCPU = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
      CATransaction.flush()
      let committed = now
      phases["commitMainCPU"] = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - commitCPU) / 1000
      phases["layout"] = (laidOut - begin) * 1_000_000
      phases["display"] = (drawn - laidOut) * 1_000_000
      phases["commit"] = (committed - drawn) * 1_000_000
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

    private func visibleMetrics(_ grid: MetricGrid, matching metrics: [Metric]) -> Bool {
      let controls = grid.subviews.compactMap { $0 as? NSButton }
      let visible = controls.filter { !$0.isHiddenOrHasHiddenAncestor }
      return visible.count == metrics.count
        && zip(visible, metrics).allSatisfy { button, metric in
          button.isEnabled && button.accessibilityLabel() == metric.label
            && grid.bounds.contains(button.frame) && button.frame.height > 0
        }
        && controls.filter(\.isHidden).allSatisfy { !$0.isEnabled }
    }

    // Observe the same AppKit update that populated the page. A polling timer can
    // run after unrelated events and attribute their work to this click.
    private func awaitPage(
      _ section: Section, table: NSTableView, keyboard: Bool, start: Double, workStart: Double, cpuStart: UInt64
    ) async throws -> Timing {
      func ready() -> Bool {
        guard model.section == section, model.page.title == section.title,
          table.selectedRow == section.rawValue else { return false }
        if section.hasSummary {
          guard let disclosure: NSButton = view("reading-disclosure", in: window.contentView),
            !disclosure.isHiddenOrHasHiddenAncestor else { return false }
          if model.page.metrics.isEmpty { return true }
          guard let grid: MetricGrid = view("summary-metrics", in: window.contentView) else { return false }
          return !grid.isHiddenOrHasHiddenAncestor
            && grid.subviews.filter { !$0.isHiddenOrHasHiddenAncestor }.count == model.page.metrics.count
        }
        guard let readings: NSTableView = view("readings", in: window.contentView) else { return false }
        return !readings.isHiddenOrHasHiddenAncestor && readings.numberOfRows == model.page.rows.count
          && (section != .processes || !model.page.rows.isEmpty)
      }
      func presented() -> Timing {
        settle()
        let sample = Timing(since: start, workStart: workStart)
        phases["mainThreadCPU"] = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1000
        return sample
      }
      if ready() { return presented() }
      return try await withCheckedThrowingContinuation { continuation in
        let timeout = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self = self, self.model.pagePresented != nil else { return }
            self.model.pagePresented = nil
            let route = keyboard ? "keyboard" : "pointer"
            continuation.resume(throwing: MonitorError(
              "\(route) did not present \(section.title). Sidebar row \(table.selectedRow), "
              + "page \(self.model.page.title), rows \(self.model.page.rows.count)."))
          }
        }
        model.pagePresented = { [self] in
          guard ready() else { return }
          model.pagePresented = nil
          timeout.invalidate()
          continuation.resume(returning: presented())
        }
      }
    }

    private func sendInput(_ section: Section, table: NSTableView, keyboard: Bool, start: Double) throws {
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
        // The sidebar selects on press without starting an AppKit tracking loop.
        // Deliver the release to the same window before starting another click.
        guard let completed = SectionSidebar.completedClicks(in: table) else {
          throw MonitorError(
            "Incomplete sidebar input before \(section.title). " + SectionSidebar.clickState(in: table)
              + ", active=\(NSApp.isActive), key=\(window.isKeyWindow)")
        }
        window.sendEvent(try event(.leftMouseDown))
        window.sendEvent(try event(.leftMouseUp))
        guard SectionSidebar.completedClicks(in: table) == completed + 1, table.selectedRow == section.rawValue
        else { throw MonitorError("Incomplete click on " + section.title) }
      }
    }

    // Deliver both requests in a single turn, before any worker can present
    // the intermediate section. The last choice must win, including a return
    // to the page that is still on screen.
    private func checkRapidReturn(_ table: NSTableView) async throws {
      _ = try await select(.processes, keyboard: true)
      guard let search: NSSearchField = view("reading-search", in: window.contentView),
        let inventory: NSTableView = view("readings", in: window.contentView),
        window.makeFirstResponder(search), let editor = search.currentEditor()
      else { throw MonitorError("Could not focus the compact Processes filter.") }
      let size = "\(Int(window.frame.width)) × \(Int(window.frame.height))"
      guard inventory.selectedRow == -1, model.selected == nil else {
        throw MonitorError("Processes reopened with a stale selection at \(size).")
      }
      let query = String(ProcessInfo.processInfo.processIdentifier)
      let prefix = "pid:" + query + ":"
      editor.insertText(query)
      try await until("The compact Processes filter did not find this app.") {
        self.model.filter == query && self.model.page.rows.contains { $0.id.hasPrefix(prefix) }
      }
      guard let index = model.page.rows.firstIndex(where: { $0.id.hasPrefix(prefix) }) else {
        throw MonitorError("The monitor disappeared from its own process inventory.")
      }
      let selected = model.page.rows[index].id
      inventory.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
      guard inventory.selectedRow == index, model.selected == selected else {
        throw MonitorError("Selecting the filtered process did not update the model at \(size).")
      }
      for keyboard in [false, true] {
        try sendInput(.memory, table: table, keyboard: false, start: now)
        guard model.settings.last_section == Section.memory.rawValue else {
          throw MonitorError("The sidebar did not request Memory.")
        }
        try sendInput(.processes, table: table, keyboard: keyboard, start: now)
        let source = keyboard ? "shortcut" : "click"
        guard model.settings.last_section == Section.processes.rawValue else {
          throw MonitorError("The return \(source) to Processes was ignored.")
        }
        try await until("The return \(source) left the wrong page or sidebar selection.") {
          self.model.presentationIdle && self.model.section == .processes
            && self.model.page.title == Section.processes.title
            && table.selectedRow == Section.processes.rawValue
        }
        let action = "Processes return by \(source) at \(size)"
        guard window.isKeyWindow, NSApp.isActive else {
          throw MonitorError(action + " lost keyboard focus.")
        }
        guard model.filter == query, search.stringValue == query else {
          throw MonitorError(action + " cleared the filter.")
        }
        guard model.selected == selected else {
          throw MonitorError(action + " lost the selected process in the model.")
        }
        guard model.page.rows.indices.contains(inventory.selectedRow),
          model.page.rows[inventory.selectedRow].id == selected else {
          throw MonitorError(action + " highlighted the wrong process in the table.")
        }
        try checkProcessCells()
      }
    }

    private func select(_ section: Section, keyboard: Bool) async throws -> Timing {
      guard let table: NSTableView = view("sections", in: window.contentView) else {
        throw MonitorError("Section sidebar missing.")
      }
      guard NSApp.isActive, window.isKeyWindow else {
        let reason = NSApp.isActive ? "another window in the app became key" : "the app is inactive"
        throw MonitorError("Lost keyboard focus before navigating to \(section.title) because \(reason).")
      }
      // A preceding Processes refresh has its own queue and control timings.
      // Never carry those phases into the next click or shortcut.
      phases = [:]
      let previousSection = model.section
      let start = now
      let workStart = MainLoopWork.shared.seconds
      let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
      try sendInput(section, table: table, keyboard: keyboard, start: start)
      let dispatched = now
      var sample = try await awaitPage(
        section, table: table, keyboard: keyboard, start: start, workStart: workStart, cpuStart: cpuStart)
      guard NSApp.isActive && window.isKeyWindow else {
        throw MonitorError("The app lost focus during navigation to " + section.title)
      }
      if section == .processes { try checkProcessCells() }
      if section.hasSummary && !model.page.metrics.isEmpty {
        guard let grid: MetricGrid = view("summary-metrics", in: window.contentView),
          visibleMetrics(grid, matching: model.page.metrics)
        else {
          let grid: MetricGrid? = view("summary-metrics", in: window.contentView)
          let controls = grid?.subviews.compactMap { $0 as? NSButton }.map { button in
            "hidden=\(button.isHidden) enabled=\(button.isEnabled) frame=\(NSStringFromRect(button.frame))"
          } ?? []
          throw MonitorError(
            "Invalid \(section.title) summary. Expected \(model.page.metrics.count) controls in "
              + "\(NSStringFromRect(grid?.bounds ?? .zero)), observed \(controls)")
        }
      }
      sample.phases = phases.merging(model.lastNavigationPhases) { current, _ in current }
      if let dashboard = window.contentViewController as? Dashboard {
        sample.phases.merge(dashboard.navigationPresentation) { current, _ in current }
      }
      sample.phases["dispatch"] = (dispatched - start) * 1_000_000
      if !keyboard { sample.clickNumber = SectionSidebar.completedClicks(in: table) }
      sample.previousSection = previousSection
      sample.section = section
      if model.navigationSampleRequestedAt >= start && model.navigationAppliedAt <= lastSettleStarted {
        sample.phases["inputToSampleRequest"] = (model.navigationSampleRequestedAt - start) * 1_000_000
        sample.phases["applyToSettle"] = (lastSettleStarted - model.navigationAppliedAt) * 1_000_000
      }
      return sample
    }

    // Use the same start and presentation boundaries as page navigation.
    // Waking a polling task every millisecond perturbs the main loop and
    // can include an unrelated event after AppKit has submitted the frame.
    private func nextProcessFrame() async throws -> Timing {
      try await withCheckedThrowingContinuation { continuation in
        let timeout = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self = self, self.model.processFrameReady != nil else { return }
            self.model.processFrameReady = nil
            continuation.resume(throwing: MonitorError(
              "No distinct process refresh in six seconds. " + self.model.presentationState
                + ", active=\(NSApp.isActive), key=\(self.window.isKeyWindow), "
                + "visible=\(self.window.isVisible), minimized=\(self.window.isMiniaturized)"))
          }
        }
        model.processFrameReady = { [self] start, workStart, cpuStart, applied, costs in
          model.processFrameReady = nil
          timeout.invalidate()
          guard NSApp.isActive, window.isKeyWindow else {
            continuation.resume(throwing: MonitorError("The window lost focus during Processes refresh."))
            return
          }
          phases = costs
          settle()
          var sample = Timing(since: start, workStart: workStart)
          phases["mainThreadCPU"] = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1000
          sample.section = .processes
          sample.phases = phases
          sample.phases["applyToSettle"] = (lastSettleStarted - applied) * 1_000_000
          continuation.resume(returning: sample)
        }
      }
    }

    // AppKit can constrain a requested content size to the hosted desktop.
    // Check the live window outside the timed interval, including its title bar.
    private func measuredWindow(_ width: Int, _ height: Int, frame: Bool = false) throws -> Object {
      guard let content = window.contentView?.bounds.size, let screen = window.screen else {
        throw MonitorError("The AppKit window has no screen or content.")
      }
      let available = screen.visibleFrame
      let actual = window.frame
      guard (frame ? actual.size : content) == NSSize(width: width, height: height),
        window.isVisible, !window.isMiniaturized, available.contains(actual)
      else {
        throw MonitorError(
          "Expected \(width) × \(height) \(frame ? "window" : "content") fully on screen. "
            + "Content \(content), window \(actual), available desktop \(available).")
      }
      return [
        "width": Int(content.width), "height": Int(content.height),
        "frame_width": Int(actual.width), "frame_height": Int(actual.height),
        "desktop_width": Int(available.width), "desktop_height": Int(available.height),
        "fully_visible": true,
      ]
    }

    private func record(_ values: [Timing], _ kind: String, _ width: Int, _ mode: String) throws {
      guard values.count >= (kind == "refresh" ? 10 : 18), values.allSatisfy({ $0.work > 0 && $0.work <= $0.elapsed + 25 })
      else { throw MonitorError("Invalid " + kind + " timing cohort.") }
      let work = values.map(\.work).sorted()
      let elapsed = values.map(\.elapsed).sorted()
      let rank = Int(ceil(Double(values.count) * 0.95)) - 1
      let viewport = try measuredWindow(width, 760)
      var row: Object = [
        "kind": kind, "width": width, "height": 760, "mode": mode, "frame_work_n": values.count,
        "viewport": viewport,
        "frame_work_p95_us": Int(ceil(work[rank])),
        "frame_work_total_max_us": Int(ceil(work.last!)),
        "present_elapsed_max_us": Int(ceil(elapsed.last!)),
      ]
      if let slowest = values.max(by: { $0.work < $1.work }), let section = slowest.section {
        row["slowest_section"] = section.title
        row["slowest_phases_us"] = slowest.phases.mapValues { Int(ceil($0)) }
      }
      if kind != "refresh" {
        row["navigation_samples"] = values.map { sample -> Object in
          var entry: Object = [
            "previous_section": sample.previousSection?.title ?? "", "section": sample.section?.title ?? "",
            "elapsed_us": Int(ceil(sample.elapsed)), "frame_work_us": Int(ceil(sample.work)),
            "phase_us": sample.phases.mapValues { Int(ceil($0)) },
          ]
          if let click = sample.clickNumber { entry["click_number"] = click }
          return entry
        }
        row["input_latency_n"] = values.count
        row["input_latency_p95_us"] = Int(ceil(elapsed[rank]))
      }
      var breakdown: [String: Int] = [:]
      for key in ["dispatch", "queue", "sample", "delivery", "apply", "layout", "display", "commit"] {
        let durations = values.compactMap { $0.phases[key] }.sorted()
        if durations.count == values.count { breakdown[key] = Int(ceil(durations[rank])) }
      }
      row["phase_p95_us"] = breakdown
      if kind == "refresh" {
        row["frame_work_samples_us"] = work.map { Int(ceil($0)) }
        row["refresh_samples"] = values.map { sample -> Object in
          ["elapsed_us": Int(ceil(sample.elapsed)), "frame_work_us": Int(ceil(sample.work)),
           "phase_us": sample.phases.mapValues { Int(ceil($0)) }]
        }
      }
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

    private func checkHeaderButtons() throws {
      guard let menu: NSPopUpButton = view("dashboard-actions", in: window.contentView),
            menu.item(at: 0)?.image != nil,
            let scan: NSButton = view("analyze-space", in: window.contentView),
            scan.isHidden == (model.section != .disk),
            model.section != .memory || menu.item(at: 0)?.title == "Export"
      else { throw MonitorError("Section menu or Analyze space entry is missing.") }
      for id in ["dashboard-actions", "reading-inspector"] + (model.section == .disk ? ["analyze-space"] : []) {
        guard let button: NSButton = view(id, in: window.contentView),
          !button.isHiddenOrHasHiddenAncestor else { throw MonitorError("Missing header control: " + id) }
        let usable = button.alignmentRect(forFrame: button.visibleRect).size
        let ideal = button.intrinsicContentSize
        guard usable.width + 0.5 >= ideal.width, usable.height + 0.5 >= ideal.height else {
          throw MonitorError("Header control clipped: " + button.title + " at " + NSStringFromSize(usable))
        }
      }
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
      guard let findEvent = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: now,
        windowNumber: window.windowNumber, context: nil, characters: "f",
        charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3),
        NSApp.mainMenu?.performKeyEquivalent(with: findEvent) == true,
        let field: NSSearchField = view("reading-search", in: window.contentView),
        field.currentEditor() != nil,
        let memoryTable: NSTableView = view("readings", in: window.contentView),
        !memoryTable.isHiddenOrHasHiddenAncestor, memoryTable.numberOfRows == model.page.rows.count
      else { throw MonitorError("Find did not immediately display the current memory readings.") }
      memoryDetails.performClick(nil)
      guard memoryTable.isHiddenOrHasHiddenAncestor else {
        throw MonitorError("Memory details left its readings visible after collapsing.")
      }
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
      try await until("Reading details did not open in the dashboard.") {
        guard let text: NSTextView = self.view("reading-detail-text", in: self.window.contentView),
              let panel: NSView = self.view("reading-details", in: self.window.contentView),
              let list = table.enclosingScrollView else { return false }
        return self.model.inspectedID != nil && !panel.isHiddenOrHasHiddenAncestor
          && !panel.frame.intersects(list.frame) && text.string.contains(title)
          && !NSApp.windows.contains { $0.title == "Reading inspector" && $0.isVisible }
      }
      inspector.performClick(nil)
      guard model.inspectedID == nil else { throw MonitorError("Closing reading details failed.") }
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

    private func checkHardwareSummaries() throws {
      func page(_ section: Section, _ data: Object, _ topic: Int) -> Page {
        let topics = [topic: ["availability": "available", "freshness": "current", "data": data] as Object]
        var builder = PageBuilder(section, topics, [:], Preferences())
        return builder.build()
      }
      let disk = page(.disk, ["disk": ["partitions": [
        ["mount_point": "/", "available_bytes": 25, "total_bytes": 100],
        ["mount_point": "/Volumes/External", "available_bytes": 20, "total_bytes": 50],
      ]]], 3)
      guard disk.metrics.first?.fraction == 0.25, disk.metrics.last?.value == "2",
        disk.rows.contains(where: { $0.id == "volume:/Volumes/External" })
      else { throw MonitorError("Disk summary or volume inventory lost a measured value.") }
      let gpu = page(.gpu, ["gpu": ["adapters": [["name": "Test GPU", "memory_used_mb": 0]]]], 3)
      guard gpu.summary == "Test GPU", gpu.metrics.map(\.label) == ["Graphics memory in use"],
        gpu.metrics[0].value == byteCount(0)
      else { throw MonitorError("GPU summary lost measured zero or displayed a missing counter.") }
      let network = page(.network, ["network": ["total_download_rate": 0, "total_upload_rate": 0,
        "sample": ["observation": ["status": "unavailable"]]]], 1)
      guard network.metrics.isEmpty else { throw MonitorError("Unavailable network rates appeared as measured traffic.") }
      let storageAndCooling = page(.overview, [
        "disk": ["partitions": [
          ["mount_point": "/Volumes/External", "available_bytes": 9, "total_bytes": 10],
          ["mount_point": "/", "available_bytes": 25, "total_bytes": 100]]],
        "thermals": ["cpu_temp": 45, "gpu_temp": 39, "thermal_pressure": "Nominal",
                     "fans": [["speed_percent": 0, "rpm": 0]]],
      ], 3)
      guard storageAndCooling.metrics.map(\.label) == ["Storage free", "CPU temperature", "Fan speed"],
        storageAndCooling.metrics[0].fraction == 0.25,
        storageAndCooling.metrics[1].caption == "GPU 39.0 °C",
        storageAndCooling.metrics[2].value == "0%"
      else { throw MonitorError("Overview lost startup storage, chip temperature or a stopped fan.") }
      let fanless = page(.overview, ["thermals": ["thermal_pressure": "Nominal"]], 3)
      guard fanless.metrics.map(\.label) == ["Thermal pressure"],
        page(.overview, [:], 3).metrics.isEmpty
      else { throw MonitorError("Overview invented missing cooling readings.") }
      let mixed = page(.overview, ["thermals": ["fans": [
        ["label": "Intake", "rpm": 2200], ["label": "Exhaust", "speed_percent": 30]]]], 3)
      let unscaled = page(.overview, ["thermals": ["fans": [["rpm": 1100], ["rpm": 2400]]]], 3)
      guard mixed.metrics.first?.label == "Exhaust", mixed.metrics.first?.value == "30%",
        unscaled.metrics.first?.value == "2400 RPM", unscaled.metrics.first?.fraction == nil
      else { throw MonitorError("Overview compared fans with different units.") }
      let idle = page(.overview, ["network": ["total_download_rate": 0, "total_upload_rate": 1024,
        "sample": ["observation": ["status": "available"]]]], 1)
      guard idle.metrics.first?.value == "0 B/s", idle.metrics.first?.caption == "Upload 1.0 KiB/s",
        page(.overview, ["network": ["total_download_rate": 0]], 1).metrics.isEmpty
      else { throw MonitorError("Overview confused unavailable and measured network traffic.") }
      let sockets = page(.network, ["connections_observation": ["status": "available"],
        "total_count": 47, "matched_count": 3, "page_offset": 0], 2)
      guard sockets.metrics.first?.value == "47", sockets.matched == 3
      else { throw MonitorError("The filtered connections page replaced the total connection count.") }
    }

    private func checkTransferCards() throws {
      let traffic: Object = ["total_download_rate": 0, "total_upload_rate": 1024,
                             "sample": ["observation": ["status": "available"]]]
      let topic: Object = ["availability": "available", "freshness": "current",
                           "data": ["network": traffic]]
      var builder = PageBuilder(.network, [1: topic], [:], Preferences())
      let cards = builder.build().metrics
      let grid = MetricGrid(frame: NSRect(x: 0, y: 0, width: 480, height: 92))
      grid.show(cards)
      grid.layoutSubtreeIfNeeded()
      let arrows = grid.subviews.compactMap { button in
        button.subviews.compactMap { ($0 as? NSImageView)?.image }.first
      }
      guard cards.map(\.label) == ["Receiving", "Sending"],
        cards.map(\.value) == ["0 B/s", "1.0 KiB/s"],
        visibleMetrics(grid, matching: cards), arrows.count == 2, arrows[0] !== arrows[1],
        arrows.allSatisfy({ $0.isTemplate && $0.size.width > 0 && $0.size.height > 0 })
      else { throw MonitorError("Network cards lost the direction or value of a transfer.") }
    }

    private func checkOverviewLinks() async throws {
      for target in [Section.disk, .network, .thermals, .processes] {
        guard let metric = model.page.metrics.first(where: { $0.section == target }) else { continue }
        guard let grid: MetricGrid = view("summary-metrics", in: window.contentView),
          let button = grid.subviews.compactMap({ $0 as? NSButton }).first(where: {
            !$0.isHiddenOrHasHiddenAncestor && $0.accessibilityLabel() == metric.label
          })
        else { throw MonitorError("Missing Overview control for " + metric.label) }
        button.performClick(nil)
        try await until("Overview did not open " + target.title) {
          self.model.section == target && self.model.page.title == target.title
        }
        _ = try await select(.overview, keyboard: true)
      }
    }

    private func checkDetailDisclosures() async throws {
      for section in [Section.disk, .gpu, .network] {
        _ = try await select(section, keyboard: true)
        guard let disclosure: NSButton = view("reading-disclosure", in: window.contentView),
          let table: NSTableView = view("readings", in: window.contentView),
          table.isHiddenOrHasHiddenAncestor
        else { throw MonitorError("Missing collapsed details for " + section.title) }
        disclosure.performClick(nil)
        try await until("Details did not present the current " + section.title + " inventory.") {
          !table.isHiddenOrHasHiddenAncestor && table.numberOfRows == self.model.page.rows.count
        }
        disclosure.performClick(nil)
        try await until("Details did not collapse for " + section.title) { table.isHiddenOrHasHiddenAncestor }
      }
    }

    private func checkThermalInventory() throws {
      let fans: [Object] = [
        ["label": "Unavailable fan"], ["label": "Intake", "rpm": 1600],
        ["label": "Exhaust", "speed_percent": 0, "rpm": 0],
      ]
      let sensors: [Object] = [
        ["device_id": "hid:temperature:12", "label": "gas gauge battery", "temperature": 30.0],
        ["device_id": "hid:temperature:18", "label": "gas gauge battery", "temperature": 32.0],
      ]
      var topics: [Int: Object] = [
        3: ["availability": "available", "freshness": "current", "data": ["thermals": ["fans": fans, "sensors": sensors]]],
        5: ["availability": "available", "freshness": "current", "data": ["drives": [["device_id": "diskA", "model": "SSD", "temperature_celsius": 42]]]],
      ]
      var builder = PageBuilder(.thermals, topics, [:], Preferences())
      let page = builder.build()
      let batteryChannels = page.rows.filter { $0.group == "Battery" }
      guard Set(batteryChannels.map(\.id)).count == 2,
        Set(batteryChannels.map(\.value)) == ["30.0 °C", "32.0 °C"]
      else { throw MonitorError("Same-name battery channels lost their individual readings.") }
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
      guard missingHealth.build().metrics.map(\.label) == ["Intake", "Exhaust", "Battery"] else {
        throw MonitorError("Unavailable drive data appeared in the live thermal summary.")
      }

    }

    private func capturePreview(_ key: String) throws {
      guard let path = ProcessInfo.processInfo.environment[key] else { return }
      let capture = Process()
      capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
      try capture.run()
      capture.waitUntilExit()
      if capture.terminationStatus != 0 {
        FileHandle.standardError.write(Data("Window preview capture unavailable.\n".utf8))
      }
    }

    private func checkProcessCells() throws {
      guard let table: NSTableView = view("readings", in: window.contentView),
        model.section == .processes, let first = model.page.rows.first,
        table.numberOfRows == model.page.rows.count,
        let row = table.rowView(atRow: 0, makeIfNecessary: false),
        row.canDrawSubviewsIntoLayer
      else { throw MonitorError("No visible process row after live updates.") }
      for (index, text) in [first.title, first.value].enumerated() {
        guard let cell = table.view(atColumn: index, row: 0, makeIfNecessary: false),
          cell.accessibilityRole() == .staticText,
          cell.accessibilityValue() as? String == text, cell.toolTip == text,
          !cell.isHiddenOrHasHiddenAncestor, !cell.visibleRect.isEmpty
        else { throw MonitorError("A process cell lost its live text or accessibility value.") }
      }
    }

    func run() async {
      var evidence: Object = [:]
      do {
        let launch = now
        try checkThermalInventory()
        try checkHardwareSummaries()
        // Launch Services activates the same window that receives normal user input.
        let ready = output.deletingLastPathComponent().appendingPathComponent("window-ready")
        try Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to: ready, options: .atomic)
        try await until("Launch Services did not activate the diagnostic window.", timeout: 15) {
          NSApp.isActive && self.window.isKeyWindow
        }
        try await until("Initial live processor and memory sample missing.", timeout: 25) {
          self.model.tooltip.contains("CPU ")
        }
        let overviewReady = now
        // Use the same launch interval as the running CPU check. Leave the app
        // on Overview so the first use of every other page is still measured.
        let remaining = launch + 15 - now
        if remaining > 0 {
          try await Task.sleep(nanoseconds: UInt64(ceil(remaining * 1_000_000_000)))
        }
        guard NSApp.isActive, window.isKeyWindow, model.section == .overview,
          let grid: MetricGrid = view("summary-metrics", in: window.contentView),
          !model.page.metrics.isEmpty, visibleMetrics(grid, matching: model.page.metrics)
        else {
          let grid: MetricGrid? = view("summary-metrics", in: window.contentView)
          throw MonitorError(
            "Initial Overview check failed. active=\(NSApp.isActive), key=\(window.isKeyWindow), "
              + "section=\(model.section.title), metrics=\(model.page.metrics.count), "
              + "grid=\(grid != nil), visible=\(window.isVisible)")
        }
        evidence["startup"] = [
          "overview_ready_us": Int(ceil((overviewReady - launch) * 1_000_000)),
          "interval_us": Int(ceil((now - launch) * 1_000_000)),
        ]
        guard let sidebar: NSTableView = view("sections", in: window.contentView),
          sidebar.accessibilityLabel() == "Diagnostic sections",
          sidebar.numberOfRows == Section.allCases.count,
          window.makeFirstResponder(sidebar), window.firstResponder === sidebar
        else { throw MonitorError("The diagnostic tables could not be named or focused.") }
        // Hosted checks use one window per runner. Keep the standalone
        // two-window check within the same time budget.
        var widths = [950, 1180]
        if let value = ProcessInfo.processInfo.environment["SD300_QUALIFICATION_WIDTH"] {
          guard let width = Int(value), widths.contains(width) else {
            throw MonitorError("Invalid interaction window width.")
          }
          widths = [width]
        }
        let refreshCount = 20 / widths.count
        for width in widths {
          window.setContentSize(NSSize(width: width, height: 760))
          window.center()
          settle()
          await Task.yield()
          settle()
          for mode in ["User mode", "Technician mode"] {
            _ = try measuredWindow(width, 760)
            model.change { $0.audience_mode = mode == "User mode" ? "user" : "technician" }
            var nav: [Timing] = []
            var keyboard: [Timing] = []
            var refresh: [Timing] = []
            let order = Array(Section.allCases.dropFirst()) + [.overview]
            for _ in 0..<3 {
              for section in order { nav.append(try await select(section, keyboard: false)) }
            }
            for i in 0..<20 {
              keyboard.append(
                try await select(i.isMultiple(of: 2) ? .cpu : .overview, keyboard: true))
            }
            try record(keyboard, "keyboard", width, mode)
            _ = try await select(.processes, keyboard: true)
            for _ in 0..<refreshCount {
              refresh.append(try await nextProcessFrame())
            }
            try record(refresh, "refresh", width, mode)
            try checkProcessCells()
            // Include returning to the other pages after real process updates.
            // Keep the first three tours and every individual response in the same group.
            for _ in 0..<2 {
              for section in order { nav.append(try await select(section, keyboard: false)) }
            }
            try record(nav, "navigation", width, mode)
          }
        }
        if model.page.secondaryChart.contains(where: { $0.value != nil }) {
          guard let heading: NSTextField = view("history-heading", in: window.contentView),
            heading.stringValue.contains("● Memory"), !heading.isHiddenOrHasHiddenAncestor
          else { throw MonitorError("Overview lost the memory history legend.") }
        }
        if ProcessInfo.processInfo.environment["SD300_OVERVIEW_PREVIEW"] != nil {
          try await Task.sleep(nanoseconds: 6_000_000_000)
          try capturePreview("SD300_OVERVIEW_PREVIEW")
        }
        // Exercise the real buttons after measuring each page's first visit.
        try checkTransferCards()
        try await checkOverviewLinks()
        try await checkDetailDisclosures()
        _ = try await select(.thermals, keyboard: true)
        guard let disclosure: NSButton = view("reading-disclosure", in: window.contentView) else {
          throw MonitorError("Sensor disclosure missing.")
        }
        if !model.page.metrics.isEmpty {
          guard let grid: MetricGrid = view("summary-metrics", in: window.contentView),
            visibleMetrics(grid, matching: model.page.metrics),
            disclosure.frame.minY >= grid.frame.maxY
          else { throw MonitorError("Temperature summaries were clipped or overlapped the reading list.") }
        }
        try checkHeaderButtons()
        let hasCPUHistory = model.page.chart.contains { $0.value != nil }
        let hasGPUHistory = model.page.secondaryChart.contains { $0.value != nil }
        if hasCPUHistory || hasGPUHistory {
          guard let heading: NSTextField = view("history-heading", in: window.contentView),
            !heading.isHiddenOrHasHiddenAncestor,
            heading.stringValue.contains("● CPU") == hasCPUHistory,
            heading.stringValue.contains("● GPU") == hasGPUHistory,
            let cell = heading.cell,
            ceil(heading.attributedStringValue.size().width) <= cell.drawingRect(forBounds: heading.bounds).width
          else { throw MonitorError("The visible thermal chart legend clipped or omitted a series name.") }
        }
        try capturePreview("SD300_THERMAL_PREVIEW")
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
            !$0.isHiddenOrHasHiddenAncestor && $0.accessibilityLabel() == groupMetric.label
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
        window.center()
        settle()
        let compact = try measuredWindow(650, 420)
        try await checkRapidReturn(sidebar)
        // minSize is the entire frame. Its content is shorter by the title bar.
        _ = try await select(.memory, keyboard: true)
        guard let table: NSTableView = view("readings", in: window.contentView),
          table.selectedRow == -1, model.selected == nil else {
          throw MonitorError("Leaving Processes for Memory kept the old process highlighted.")
        }
        window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: true)
        settle()
        let minimum = try measuredWindow(650, 420, frame: true)
        try await checkRapidReturn(sidebar)
        _ = try measuredWindow(650, 420, frame: true)
        evidence["compact_windows"] = [compact, minimum]
        evidence["rapid_return_verified"] = true
        for section in Section.allCases {
          _ = try await select(section, keyboard: false)
          try checkHeaderButtons()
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
