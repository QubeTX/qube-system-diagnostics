import AppKit

private final class SamplingSession {
  let engine: Engine
  var envelopes: [Int: Object] = [:]
  var processes: Object = [:]
  var processSequence: UInt64 = 0
  var history: [Section: [ChartPoint]] = [:]
  var gpuTemperatures: [ChartPoint] = []
  var pendingExport = false
  var lastProfile: UInt32?
  init() throws { engine = try Engine() }

  func profile(_ value: UInt32) throws {
    guard value != lastProfile else { return }
    guard sd300_engine_set_profile(engine.handle, value) == 0 else {
      throw MonitorError("Could not select collection profile.")
    }
    lastProfile = value
  }

  func sample(
    _ section: Section, settings: Preferences, hidden: Bool, refresh: Bool, inspectedID: String?
  ) throws -> (
    Page?, String, String?
  ) {
    try profile(hidden ? 1 : section == .overview ? 2 : section == .processes ? 3 : 0)
    var fast = SDFast()
    var tray = SDTray()
    let hasFast = sd300_engine_read_fast_summary(engine.handle, &fast) == 0
    let hasTray = sd300_engine_read_tray_summary(engine.handle, &tray) == 0
    var summary = [
      hasFast ? "CPU \(percent(Double(fast.cpu_percent)))" : "Collecting",
      hasFast ? "Memory \(percent(Double(fast.memory_percent)))" : "",
    ]
    if hasTray && tray.gpu_available != 0 {
      summary.append("GPU \(percent(Double(tray.gpu_percent)))")
    }
    if hasTray && tray.storage_available != 0 {
      summary.append("Disk free \(percent(Double(tray.storage_free_percent)))")
    }
    let tooltip = summary.filter { !$0.isEmpty }.joined(separator: " · ")
    var message: String?
    if pendingExport {
      let handle = engine.handle
      if let bytes = try engine.bytes({ sd300_engine_read_export_status(handle, $0, $1, $2) }),
        let status = try JSONSerialization.jsonObject(with: bytes) as? Object
      {
        if let path = status["path"] as? String {
          message = "Exported to \(path)"
          pendingExport = false
        }
        if let error = status["error"] as? String {
          message = error
          pendingExport = false
        }
      }
    }
    guard !hidden else { return (nil, tooltip, message) }
    var changed = refresh
    for key in section.topics {
      if let envelope = try engine.topic(key) {
        envelopes[key] = envelope
        changed = true
        updateHistory(key, envelope)
      }
    }
    if section == .processes, let (sequence, page) = try engine.processPage(after: processSequence)
    {
      processes = page
      processSequence = sequence
      changed = true
    }
    guard changed else { return (nil, tooltip, message) }
    var builder = PageBuilder(section, envelopes, processes, settings)
    builder.inspectedID = inspectedID
    var page = builder.build()
    let chartSection: Section = section == .overview ? .cpu : section
    page.chart = history[chartSection] ?? []
    page.chartTitle =
      [.cpu: "CPU usage", .gpu: "GPU utilization", .memory: "Memory in use"][chartSection] ?? ""
    page.chartInterval = chartSection == .gpu ? 5 : 1
    if section == .overview {
      page.secondaryChart = history[.memory] ?? []
      page.chartTitle = "Activity"
    }
    if section == .thermals {
      page.secondaryChart = gpuTemperatures
      page.chartInterval = 5
      page.chartTitle = "Temperature history"
    }
    return (page, tooltip, message)
  }

  private func updateHistory(_ topic: Int, _ envelope: Object) {
    guard topic == 1 || topic == 3, let capture = envelope["captured_unix_ms"] as? Double,
      capture > 0,
      let data = envelope["data"] as? Object
    else { return }
    let available =
      envelope["availability"] as? String == "available"
      && envelope["freshness"] as? String == "current"
    func append(_ points: inout [ChartPoint], _ number: Double?) {
      let seconds = capture / 1000
      if let last = points.last, last.date >= seconds {
        if last.date == seconds { return }
        points.removeAll(keepingCapacity: true)
      }
      points.append(ChartPoint(date: seconds, value: available ? number : nil))
      if points.count > 120 { points.removeFirst(points.count - 120) }
    }
    if topic == 1 {
      append(&history[.cpu, default: []], (data["cpu"] as? Object)?["total_usage"] as? Double)
      let memory = data["memory"] as? Object
      let used = memory?["used_bytes"] as? Double
      let total = memory?["total_bytes"] as? Double
      append(
        &history[.memory, default: []],
        used.flatMap { bytes in total.flatMap { $0 > 0 ? bytes * 100 / $0 : nil } })
    } else {
      let readings = data["thermals"] as? Object
      append(&history[.thermals, default: []], readings?["cpu_temp"] as? Double)
      append(&gpuTemperatures, readings?["gpu_temp"] as? Double)
      let gpu = data["gpu"] as? Object
      append(
        &history[.gpu, default: []],
        (gpu?["adapters"] as? [Object])?.compactMap { $0["utilization_percent"] as? Double }.first)
    }
  }
}

final class MonitorModel {
  private(set) var page = Page()
  private(set) var settings = Preferences()
  private(set) var section: Section = .overview
  private var requestedSection: Section = .overview
  var filter = ""
  var notice = "" { didSet { if notice != oldValue { noticeDidChange?(notice) } } }
  private(set) var tooltip = "SD-300"
  var selected: String?
  var mlab = false
  var processSort = 0
  var attentionOnly = false
  var sectionRequested: ((Section) -> Void)?
  var pageDidChange: ((Page, Bool) -> Void)?
  var noticeDidChange: ((String) -> Void)?
  var tooltipDidChange: ((String) -> Void)?
  private var sectionSave: Timer?
  var settingsDidChange: (() -> Void)?
  private let queue = DispatchQueue(
    label: "dev.qubetx.sd300.mac.sampling", qos: .userInitiated, autoreleaseFrequency: .workItem)
  private var session: SamplingSession?  // accessed only on queue
  private var timer: Timer?
  private var hidden = false
  private var pending = false
  private var needsRefresh = true
  private var generation = 0
  var inspectedID: String? {
    didSet {
      if inspectedID != oldValue {
        generation += 1
        invalidate()
      }
    }
  }
  #if QUALIFICATION
    private(set) var navigationSampleRequestedAt = 0.0
    private(set) var navigationAppliedAt = 0.0
    private(set) var lastNavigationPhases: [String: Double] = [:]
    var presentationIdle: Bool { !pending && !needsRefresh }
    var presentationState: String {
      "requested=\(requestedSection.title), shown=\(section.title), rows=\(page.rows.count), "
        + "hidden=\(hidden), pending=\(pending), refresh=\(needsRefresh)"
    }
    var pagePresented: (() -> Void)?
    var processFrameReady: ((Double, Double, UInt64, Double, [String: Double]) -> Void)?
  #endif
  private var running = false

  func start(backgroundLaunch: Bool) throws {
    try queue.sync {
      let s = try SamplingSession()
      settings = try s.engine.preferences()
      section = Section(rawValue: settings.last_section) ?? .overview
      requestedSection = section
      hidden = backgroundLaunch && settings.tray_enabled
      try s.profile(hidden ? 1 : section == .overview ? 2 : section == .processes ? 3 : 0)
      try s.engine.start()
      session = s
    }
    running = true
    scheduleTimer()
  }
  func stop() {
    running = false
    generation += 1
    timer?.invalidate()
    timer = nil
    let saveSection = sectionSave != nil
    sectionSave?.invalidate()
    sectionSave = nil
    queue.sync {
      if saveSection {
        do { try session?.engine.save(settings) } catch {
          FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        }
      }
      session = nil
    }
  }
  func visibility(hidden: Bool) {
    guard self.hidden != hidden else { return }
    self.hidden = hidden
    generation += 1
    if running { scheduleTimer() }
  }
  private func scheduleTimer() {
    timer?.invalidate()
    let timer = Timer(timeInterval: hidden ? 2.0 : 0.5, repeats: true) { [weak self] _ in
      self?.tick()
    }
    timer.tolerance = hidden ? 0.25 : 0.025
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    invalidate()
  }
  func invalidate() {
    needsRefresh = true
    tick()
  }
  private func tick() {
    guard running, !pending else { return }
    let inspectedID = self.inspectedID
    let token = generation
    let section = requestedSection
    let settings = self.settings
    let hidden = self.hidden
    let refresh = needsRefresh
    #if QUALIFICATION
      let tickStarted = ProcessInfo.processInfo.systemUptime
      let workStart = MainLoopWork.shared.seconds
      let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    #endif
    pending = true
    needsRefresh = false
    queue.async { [weak self] in
      guard let self = self, let session = self.session else { return }
      #if QUALIFICATION
        let samplingStarted = ProcessInfo.processInfo.systemUptime
      #endif
      let result = Result {
        try session.sample(
          section, settings: settings, hidden: hidden, refresh: refresh, inspectedID: inspectedID)
      }
      #if QUALIFICATION
        let sampled = ProcessInfo.processInfo.systemUptime
      #endif
      DispatchQueue.main.async {
        self.pending = false
        guard self.running else { return }
        if self.generation == token {
          switch result {
          case .success(let (page, tooltip, message)):
            #if QUALIFICATION
              var processApply: (Double, Double)?
            #endif
            if let page = page, page != self.page || section != self.section {
              let navigated = section != self.section
              if navigated {
                self.filter = ""
                self.attentionOnly = false
                self.selected = nil
                self.mlab = false
              }
              self.section = section
              self.page = page
              #if QUALIFICATION
                let applying = ProcessInfo.processInfo.systemUptime
              #endif
              self.pageDidChange?(page, navigated)
              #if QUALIFICATION
                if navigated {
                  self.navigationSampleRequestedAt = tickStarted
                  self.navigationAppliedAt = ProcessInfo.processInfo.systemUptime
                  self.lastNavigationPhases = [
                    "queue": (samplingStarted - tickStarted) * 1_000_000,
                    "sample": (sampled - samplingStarted) * 1_000_000,
                    "delivery": (applying - sampled) * 1_000_000,
                    "apply": (self.navigationAppliedAt - applying) * 1_000_000,
                  ]
                }
                self.pagePresented?()
                if section == .processes && !refresh && !navigated {
                  processApply = (applying, ProcessInfo.processInfo.systemUptime)
                }
              #endif
            }
            if tooltip != self.tooltip {
              self.tooltip = tooltip
              self.tooltipDidChange?(tooltip)
            }
            if let message = message { self.notice = message }
            #if QUALIFICATION
              if let (applying, applied) = processApply {
                self.processFrameReady?(tickStarted, workStart, cpuStart, applied, [
                  "queue": (samplingStarted - tickStarted) * 1_000_000,
                  "sample": (sampled - samplingStarted) * 1_000_000,
                  "delivery": (applying - sampled) * 1_000_000,
                  "apply": (applied - applying) * 1_000_000,
                ])
              }
            #endif
          case .failure(let error): self.notice = error.localizedDescription
          }
        }
        if self.needsRefresh { self.tick() }
      }
    }
  }
  private func perform(_ operation: @escaping (SamplingSession) throws -> Void) {
    queue.async { [weak self] in
      guard let self = self, let session = self.session else { return }
      do {
        try operation(session)
        DispatchQueue.main.async { self.invalidate() }
      } catch { DispatchQueue.main.async { self.notice = error.localizedDescription } }
    }
  }
  func select(_ value: Section) {
    guard value != requestedSection else { return }
    generation += 1
    requestedSection = value
    // A second input can arrive before the worker returns the first page.
    // Follow the latest request immediately, even when it cancels a switch.
    sectionRequested?(value)
    settings.last_section = value.rawValue
    // Coalesce repeated navigation. Preference writes fsync both the file and its
    // directory, so keep them off the path to the responding frame.
    sectionSave?.invalidate()
    sectionSave = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
      guard let self = self else { return }
      self.sectionSave = nil
      let saved = self.settings
      self.queue.async { [weak self] in
        do { try self?.session?.engine.save(saved) } catch {
          DispatchQueue.main.async { self?.notice = error.localizedDescription }
        }
      }
    }
    if value == section {
      // The current page never left the screen. Preserve its query and selection.
      invalidate()
    } else {
      query(offset: 0)
    }
  }
  func change(_ change: (inout Preferences) -> Void) {
    var value = settings
    change(&value)
    guard value != settings else { return }
    // Publish after the write so a failed preference cannot change close/login behavior.
    do {
      try queue.sync {
        guard let s = session else { throw MonitorError("Engine is unavailable.") }
        if value.launch_at_login != settings.launch_at_login
          || (value.launch_at_login && value.tray_enabled != settings.tray_enabled)
        {
          let status = sd300_engine_set_launch_at_login(
            value.launch_at_login ? 1 : 0, value.tray_enabled ? 1 : 0)
          guard status == 0 else { throw MonitorError("Login item could not be changed.") }
        }
        try s.engine.save(value)
      }
      sectionSave?.invalidate()
      sectionSave = nil
      settings = value
      generation += 1
      settingsDidChange?()
      invalidate()
    } catch { notice = error.localizedDescription }
  }
  func query(offset: Int) {
    let section = requestedSection
    let search = section == self.section ? filter : ""
    let sort = processSort
    let attention = section == self.section && attentionOnly
    guard [.processes, .drivers, .network].contains(section) else {
      invalidate()
      return
    }
    let text = Array(search.utf8)
    guard text.count <= 256 else {
      notice = "Search is limited to 256 UTF-8 bytes."
      return
    }
    generation += 1
    perform { s in
      let value = UInt32(clamping: max(0, offset))
      let result = text.withUnsafeBufferPointer { p -> Int32 in
        if section == .processes {
          let sortResult = sd300_engine_set_process_sort(s.engine.handle, UInt32(sort))
          if sortResult != 0 { return sortResult }
          return sd300_engine_set_process_query(s.engine.handle, p.baseAddress, p.count, value)
        }
        return sd300_engine_set_inventory_query(
          s.engine.handle, section == .drivers ? 6 : 2, p.baseAddress, p.count, value,
          attention ? 1 : 0)
      }
      guard result == 0 else { throw MonitorError("The inventory query was rejected (\(result)).") }
    }
  }
  func analyze(_ action: UInt32, filter: String, receive: @escaping (SpaceView?) -> Void) {
    queue.async { [weak self] in
      guard let handle = self?.session?.engine.handle else {
        DispatchQueue.main.async { receive(nil) }
        return
      }
      var output = [UInt8](repeating: 0, count: 2 * 1024 * 1024)
      let capacity = output.count
      var size = 0
      let status = Array(filter.unicodeScalars.prefix(64).map(String.init).joined().utf8).withUnsafeBufferPointer {
        sd300_engine_analyze_space(handle, action | 0x10000, $0.baseAddress, $0.count, &output, capacity, &size)
      }
      let view = status == 0 ? try? JSONDecoder().decode(SpaceView.self, from: Data(output.prefix(size-1))) : nil
      DispatchQueue.main.async { receive(view) }
    }
  }

  enum Action {
    case scan
    case export(UInt32)
    case companion(UInt32, Bool)
    case storage(UInt32, String)
    case update
  }
  func action(_ action: Action) {
    perform { s in
      let h = s.engine.handle
      var result: Int32
      var message: String?
      switch action {
      case .scan:
        result = sd300_engine_request_driver_scan(h)
        message = "Device scan requested."
      case .export(let kind):
        result = sd300_engine_request_export(h, kind)
        if result == 0 { s.pendingExport = true }
      case .companion(let action, let mlab):
        result = sd300_engine_request_companion(h, action, mlab ? 1 : 0)
      case .storage(let action, let device):
        result = Array(device.utf8).withUnsafeBufferPointer {
          sd300_engine_request_storage_probe(h, action, $0.baseAddress, $0.count)
        }
      case .update:
        var text = [UInt8](repeating: 0, count: 4096)
        var size = 0
        result = sd300_engine_request_update(&text, text.count, &size)
        message =
          result == 0
          ? "Update coordinator started." : String(decoding: text.prefix(size), as: UTF8.self)
      }
      guard result == 0 else {
        throw MonitorError(message ?? "The operation could not start (\(result)).")
      }
      if let message = message { DispatchQueue.main.async { self.notice = message } }
    }
  }
}
