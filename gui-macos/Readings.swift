import Foundation

enum Section: Int, CaseIterable, Identifiable {
  case overview, cpu, memory, disk, gpu, network, processes, thermals, drivers
  var id: Int { rawValue }
  var title: String {
    ["Overview", "CPU", "Memory", "Disk", "GPU", "Network", "Processes", "Thermals", "Drivers"][
      rawValue]
  }
  var symbol: String {
    [
      "rectangle.grid.2x2", "cpu", "memorychip", "internaldrive", "display", "network",
      "list.bullet", "thermometer", "externaldrive.connected.to.line.below",
    ][rawValue]
  }
  var hasSummary: Bool { self != .processes && self != .drivers }
  var topics: [Int] {
    switch self {
    case .overview: return [0, 1, 3, 7, 8]
    case .cpu, .memory: return [0, 1]
    case .disk: return [1, 3, 4, 5]
    case .gpu: return [3]
    case .thermals: return [3, 5]
    case .network: return [0, 1, 2, 4]
    case .processes: return []
    case .drivers: return [6]
    }
  }
}

struct Reading: Identifiable, Equatable {
  let id: String
  let title: String
  let value: String
  let detail: String
  let sortValue: Double?
  var group: String?
}

struct ChartPoint: Equatable {
  let date: Double
  let value: Double?
}
struct Page: Equatable {
  var title = ""
  var summary = ""
  var metrics: [Metric] = []
  var rows: [Reading] = []
  var matched = 0
  var offset = 0
  var limit = 0
  var chart: [ChartPoint] = []
  var secondaryChart: [ChartPoint] = []
  var chartTitle = ""
  var chartInterval = 1.0
  var storageNotice: String?
  var storageDevices: [String] = []
  var networkNotice = ""
  var smartNotice = ""
}

extension Dictionary where Key == String, Value == Any {
  fileprivate func object(_ key: String) -> Object { self[key] as? Object ?? [:] }
  fileprivate func objects(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
  fileprivate func number(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }
  fileprivate func text(_ key: String) -> String? { self[key] as? String }
}

func percent(_ n: Double?) -> String { n.map { String(format: "%.1f%%", $0) } ?? "Unavailable" }
func byteCount(_ n: Double?) -> String {
  guard let n = n, n.isFinite, n >= 0 else { return "Unavailable" }
  let units = ["B", "KiB", "MiB", "GiB", "TiB"]
  var value = n
  var index = 0
  while value >= 1024 && index < units.count - 1 {
    value /= 1024
    index += 1
  }
  return String(format: index == 0 ? "%.0f %@" : "%.1f %@", value, units[index])
}
func readable(_ key: String) -> String { key.replacingOccurrences(of: "_", with: " ").capitalized }
func describe(_ value: Any) -> String {
  if let text = value as? String { return text }
  if value is NSNull { return "Unavailable" }
  if let n = value as? NSNumber {
    if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "Yes" : "No" }
    return n.stringValue
  }
  if let obj = value as? Object {
    if let status = obj.text("status"), let source = obj.text("source") {
      return [readable(status), source, obj.text("detail")].compactMap { $0 }.joined(
        separator: " · ")
    }
    return obj.keys.sorted().map { "\(readable($0)): \(describe(obj[$0]!))" }.joined(
      separator: "\n")
  }
  if let a = value as? [Any] { return a.map(describe).joined(separator: "\n") }
  return "Unavailable"
}

// Only prepare the visible section. The engine owns units, identity, availability,
// and ordering of paged inventories. Detail expands the same captured record.
struct PageBuilder {
  let section: Section
  let topics: [Int: Object]
  let processes: Object
  let settings: Preferences
  var inspectedID: String?
  var page = Page()
  private var data: [Int: Object] { topics.mapValues { $0.object("data") } }

  init(_ section: Section, _ topics: [Int: Object], _ processes: Object, _ settings: Preferences) {
    self.section = section
    self.topics = topics
    self.processes = processes
    self.settings = settings
  }
  mutating func build() -> Page {
    page.title = section.title
    let data = self.data
    let fast = data[1] ?? [:]
    let slow = data[3] ?? [:]
    let inventory = data[0] ?? [:]
    let system = inventory.object("system")
    let cpu = fast.object("cpu")
    let memory = fast.object("memory")
    let thermal = live(3) ? slow.object("thermals") : [:]
    let gpu = slow.object("gpu")
    let network = fast.object("network")
    let diagnostics = data[4] ?? [:]
    let health = data[5] ?? [:]
    let cpuValue = live(1) ? cpu.number("total_usage") : nil
    let used = live(1) ? memory.number("used_bytes") : nil
    let total = memory.number("total_bytes")
    func temperature(_ n: Double?) -> String {
      guard let n = n else { return "Unavailable" }
      return settings.temperature_unit == "fahrenheit"
        ? String(format: "%.1f °F", n * 1.8 + 32) : String(format: "%.1f °C", n)
    }
    func metric(
      _ label: String, _ value: String, _ caption: String, _ target: Section,
      _ fraction: Double? = nil, _ group: String? = nil, symbol: String? = nil
    ) -> Metric {
      Metric(
        label: label, value: value, caption: caption, symbol: symbol ?? target.symbol,
        section: target, fraction: fraction, sensorGroup: group)
    }
    let adapter = gpu.objects("adapters").first
    if section == .overview, let load = cpuValue {
      page.metrics.append(
        metric("CPU", percent(load), cpu.text("cpu_model") ?? "Processor", .cpu, load / 100))
    }
    if section == .overview || section == .memory, let used = used, let total = total, total > 0 {
      page.metrics.append(
        metric(section == .memory ? "Memory in use" : "Memory", byteCount(used),
               "of " + byteCount(total), .memory, used / total))
    }
    if section == .overview || section == .gpu, live(3), let adapter = adapter,
      let load = adapter.number("utilization_percent")
    {
      page.metrics.append(
        metric(section == .gpu ? "Utilization" : "GPU", percent(load),
               section == .gpu && gpu.objects("adapters").count == 1 ? "" : adapter.text("name") ?? "Graphics", .gpu, load / 100))
    }
    if section == .network, live(1),
      network.object("sample").object("observation").text("status") == "available"
    {
      for (key, label, icon) in [
        ("total_download_rate", "Receiving", "arrow.down.circle"),
        ("total_upload_rate", "Sending", "arrow.up.circle"),
      ] {
        if let speed = network.number(key) {
          page.metrics.append(
            metric(label, rate(speed), "", .network, nil, nil, symbol: icon))
        }
      }
    }
    if section == .disk || section == .overview, live(3),
      let volume = slow.object("disk").objects("partitions").first(where: {
        $0.text("mount_point") == "/"
      }),
      let free = volume.number("available_bytes"), let size = volume.number("total_bytes"), size > 0
    {
      page.metrics.append(
        metric(
          section == .overview ? "Storage free" : "Startup volume free",
          byteCount(free), "of " + byteCount(size), .disk, free / size))
    }
    switch section {
    case .overview:
      let os = system.text("os_name").map { $0 == "Darwin" ? "macOS" : $0 }
      page.summary = [system.text("model"), cpu.text("cpu_model"), os]
        .compactMap { $0 }.joined(separator: " · ")
      let processSummary = fast.object("processes")
      if live(1), processSummary.object("observation").text("status") == "available",
        let count = processSummary.number("total_count")
      {
        let threads = processSummary.number("total_threads").map { "\(Int($0)) threads" } ?? ""
        page.metrics.append(metric("Processes", String(Int(count)), threads, .processes))
      }
      if live(1), network.object("sample").object("observation").text("status") == "available" {
        let down = network.number("total_download_rate")
        let up = network.number("total_upload_rate")
        if let speed = down ?? up {
          let caption = down != nil && up != nil ? "Upload " + rate(up) : ""
          page.metrics.append(metric(down == nil ? "Upload" : "Download", rate(speed), caption, .network))
        }
      }
      let cpuTemp = thermal.number("cpu_temp")
      let gpuTemp = thermal.number("gpu_temp")
      if let hot = cpuTemp ?? gpuTemp {
        let zone = cpuTemp != nil ? "CPU" : "GPU"
        let caption = cpuTemp != nil && gpuTemp != nil ? "GPU " + temperature(gpuTemp) : ""
        page.metrics.append(metric(zone + " temperature", temperature(hot), caption, .thermals, nil, zone))
      }
      let pressure = thermal.text("thermal_pressure")
      let fans = thermal.objects("fans").filter { $0.number("speed_percent") != nil || $0.number("rpm") != nil }
      let scaled = fans.filter { $0.number("speed_percent") != nil }
      let candidates = scaled.isEmpty ? fans : scaled
      let key = scaled.isEmpty ? "rpm" : "speed_percent"
      if let fan = candidates.max(by: { ($0.number(key) ?? 0) < ($1.number(key) ?? 0) }),
        let speed = fan.number(key)
      {
        let value = scaled.isEmpty ? "\(Int(speed)) RPM" : String(format: "%.0f%%", speed)
        let label = fans.count == 1 ? "Fan speed"
          : candidates.count == fans.count ? "Fastest fan" : fan.text("label") ?? "Fan speed"
        let caption = pressure.map { "Pressure · " + $0 } ?? ""
        page.metrics.append(metric(label, value, caption, .thermals, scaled.isEmpty ? nil : speed / 100,
                                   "Fans", symbol: "fanblades"))
      } else if let pressure = pressure {
        page.metrics.append(metric("Thermal pressure", pressure, "", .thermals))
      }
      row("cpu", "Processor", percent(cpuValue), cpu, 1, cpuValue)
      row("memory", "Memory", "\(byteCount(used)) of \(byteCount(total))", memory, 1, used)
      row(
        "gpu", "Graphics",
        gpu.objects("adapters").compactMap { $0.text("name") }.joined(separator: ", "), gpu, 3)
      row(
        "cpu-temp", "CPU temperature", temperature(thermal.number("cpu_temp")),
        thermal.object("cpu_temperature_status"), 3)
      for f in fast.objects("findings") {
        row(
          "finding:" + (f.text("id") ?? ""), f.text("title") ?? "Finding", f.text("evidence") ?? "",
          f, 1)
      }
      for (i, w) in (topics[7]?["data"] as? [Object] ?? []).enumerated() {
        row("warning:\(i)", w.text("source") ?? "Warning", w.text("message") ?? "", w, 7)
      }
      for (i, d) in inventory.object("displays").objects("displays").enumerated() {
        row("display:\(i)", d.text("label") ?? "Display", d.text("connection") ?? "Display", d, 0)
      }
      if settings.audience_mode == "technician" {
        row("machine", "Machine details", system.text("model") ?? "Unavailable", system, 0)
        for c in topics[8]?["data"] as? [Object] ?? [] {
          let name = c.text("id") ?? "capability"
          row("cap:\(name)", readable(name), c.text("status").map(readable) ?? "Unavailable", c, 8)
        }
      }
    case .cpu:
      page.summary = cpu.text("cpu_model") ?? ""
      if let usage = cpuValue {
        page.metrics.append(metric("CPU usage", percent(usage), "", .cpu, usage / 100))
      }
      for g in system.objects("cpu_groups") {
        let name = g.text("name") ?? "Processor"
        if let count = g.number("logical_cpus"), count > 0 {
          page.metrics.append(metric(name, String(Int(count)), "Logical processors", .cpu))
        }
        row(
          "group:\(name)", "\(name) cores",
          g.number("logical_cpus").map { "\(Int($0)) logical processors" } ?? "Unavailable", g, 0)
      }
      let frequencies = cpu["per_core_frequency"] as? [Double] ?? []
      for (i, load) in (cpu["per_core_usage"] as? [Double] ?? []).enumerated() {
        let frequency =
          frequencies.indices.contains(i) && frequencies[i] > 0
          ? "\(Int(frequencies[i])) MHz" : "Unavailable"
        row(
          "cpu:\(i)", "Logical processor \(i+1)", percent(live(1) ? load : nil),
          ["frequency": frequency], 1, load)
      }
    case .memory:
      if live(1) {
        if let available = memory.number("available_bytes") {
          page.metrics.append(metric("Available", byteCount(available), "", .memory))
        }
        if let swap = memory.number("swap_used_bytes"), let capacity = memory.number("swap_total_bytes"),
          capacity > 0 {
          page.metrics.append(metric("Swap in use", byteCount(swap), "of " + byteCount(capacity),
                                     .memory, swap / capacity, symbol: "internaldrive"))
        }
      }
      for (key, name) in [
        ("used_bytes", "Used"), ("available_bytes", "Available"), ("total_bytes", "Total memory"),
        ("swap_used_bytes", "Swap in use"), ("swap_total_bytes", "Total swap"),
      ] {
        row(key, name, byteCount(memory.number(key)), [:], 1, memory.number(key))
      }
      let pressure = memory.object("pressure_status")
      row("pressure", "OS memory pressure", memory.text("pressure") ?? readable(pressure.text("status") ?? "unavailable"), pressure, 1)
      for (i, m) in inventory.objects("memory_modules").enumerated() {
        row(
          "module:\(i)", m.text("locator") ?? "Memory module",
          byteCount(m.number("capacity_bytes")), m, 0)
      }
      let status = inventory.object("memory_module_status")
      if !status.isEmpty { row("modules", "Module inventory", describe(status), status, 0) }
    case .disk:
      let volumes = slow.object("disk").objects("partitions")
      if live(3), !volumes.isEmpty {
        page.metrics.append(metric("Mounted volumes", String(volumes.count), "", .disk))
      }
      for p in volumes {
        let name = p.text("mount_point") ?? p.text("name") ?? "Volume"
        row(
          "volume:\(name)", name,
          "\(byteCount(p.number("available_bytes"))) free of \(byteCount(p.number("total_bytes")))",
          p, 3)
      }
      for d in fast.object("disk_activity").objects("devices") {
        let id = d.text("device_id") ?? "disk"
        row(
          "io:\(id)", id,
          "Read \(rate(d.number("read_bytes_per_sec"))) · Write \(rate(d.number("write_bytes_per_sec")))",
          d, 1)
      }
      for (i, d) in health.objects("drives").enumerated() {
        row(
          "health:\(i)", d.text("model") ?? "Drive health",
          describe(d["health_status"] ?? NSNull()), d, 5)
        if let id = d.text("device_id") { page.storageDevices.append(id) }
      }
      let probe = diagnostics.object("storage_probe")
      if probe["awaiting_consent"] as? Bool == true {
        page.storageNotice = probe.text("notice") ?? probe.text("message")
      }
      if !probe.isEmpty {
        row("probe", "Storage diagnostics", probe.text("message") ?? "Ready", probe, 4)
      }
      page.smartNotice = diagnostics.text("setup_smart_notice") ?? ""
    case .gpu:
      let adapters = gpu.objects("adapters")
      if live(3) {
        page.summary = adapters.compactMap { $0.text("name") }.joined(separator: " · ")
        if let adapter = adapter {
          let caption = adapters.count > 1 ? adapter.text("name") ?? "" : ""
          if let temp = adapter.number("temperature_celsius") {
            page.metrics.append(metric("Temperature", temperature(temp), caption, .gpu,
                                       symbol: "thermometer"))
          }
          for (key, label) in [("memory_used_mb", "Graphics memory in use"),
                               ("recommended_working_set_mb", "Recommended working set"),
                               ("dedicated_memory_mb", "Dedicated memory")] {
            if let size = adapter.number(key), size > 0 || key == "memory_used_mb" {
              page.metrics.append(metric(label, byteCount(size * 1_048_576), caption, .gpu,
                                         symbol: "memorychip"))
            }
          }
        }
      }
      for (i, g) in adapters.enumerated() {
        let id = g.text("device_id") ?? "\(i)"
        row(
          "\(id):name", g.text("name") ?? "Graphics adapter",
          g["unified_memory"] as? Bool == true ? "Unified memory" : "Graphics adapter", g, 3)
        row(
          "\(id):load", "GPU utilization", percent(g.number("utilization_percent")),
          g.object("fields").object("utilization_percent"), 3, g.number("utilization_percent"))
        row(
          "\(id):temperature", "GPU temperature", temperature(g.number("temperature_celsius")),
          g.object("fields").object("temperature_celsius"), 3)
        for (key, label) in [
          ("recommended_working_set_mb", "Recommended working set"),
          ("dedicated_memory_mb", "Dedicated memory"), ("memory_used_mb", "Graphics memory in use"),
        ] {
          if let n = g.number(key) {
            row("\(id):\(key)", label, byteCount(n * 1_048_576), [:], 3, n)
          }
        }
      }
    case .network:
      let sockets = data[2] ?? [:]
      if live(2), sockets.object("connections_observation").text("status") == "available",
        let count = sockets["total_count"] as? Int, count >= 0 {
        page.metrics.append(metric("Connections", String(count), "", .network))
      }
      for n in network.objects("interfaces") {
        let name = n.text("name") ?? "Interface"
        row(
          "if:\(name)", name,
          "↓ \(rate(n.number("download_rate")))   ↑ \(rate(n.number("upload_rate")))", n, 1)
      }
      for key in ["gateway", "dns", "internet"] {
        let item = diagnostics.object(key)
        if !item.isEmpty {
          row(
            key, readable(key),
            item.text("error") ?? describe(item["reachable"] ?? item["success"] ?? NSNull()), item,
            4)
        }
      }
      let connections = data[2] ?? [:]
      paginate(connections, limit: 20)
      for (i, c) in connections.objects("active_connections").enumerated() {
        let title = "\(c.text("local_addr") ?? "*"):\(Int(c.number("local_port") ?? 0))"
        row("socket:\(page.offset+i)", title, describe(c["state"] ?? NSNull()), c, 2)
      }
      page.networkNotice = diagnostics.text("setup_network_notice") ?? ""
      for (i, line) in (diagnostics["companion_lines"] as? [String] ?? []).enumerated() {
        row("companion:\(i)", "Network diagnostics", line, [:], 4)
      }
    case .processes:
      paginate(processes, limit: 16)
      page.summary =
        "\(Int(processes.number("total_count") ?? 0)) processes · \(Int(processes.number("total_threads") ?? 0)) threads"
      for p in processes.objects("list") {
        let pid = Int(p.number("pid") ?? 0)
        let start = Int(p.number("start_time_unix_ms") ?? 0)
        row(
          "pid:\(pid):\(start)", p.text("name") ?? "Process",
          "\(percent(p.number("cpu_percent"))) CPU · \(byteCount(p.number("memory_bytes")))", p, 1,
          p.number("cpu_percent"))
      }
    case .thermals:
      if let state = thermal.text("thermal_pressure") {
        row("pressure", "Thermal pressure", state, ["source": "NSProcessInfo.thermalState"], 3)
      }
      for (i, fan) in thermal.objects("fans").enumerated() {
        let speed = fan.number("speed_percent")
        let rpm = fan.number("rpm")
        guard
          let value = speed.map({ String(format: "%.0f%%", $0) }) ?? rpm.map({ "\(Int($0)) RPM" })
        else { continue }
        page.metrics.append(
          metric(
            fan.text("label") ?? "Fan", value,
            speed != nil ? (rpm.map { "\(Int($0)) RPM" } ?? "") : "", .thermals,
            speed.map { $0 / 100 }, "Fans", symbol: "fanblades"))
        row(
          fan.text("device_id") ?? "fan:\(i)", fan.text("label") ?? "Fan", value, fan, 3,
          speed ?? rpm, group: "Fans")
      }
      var groupTemperatures: [String: [Double]] = [:]
      for (i, drive) in health.objects("drives").enumerated() where live(5) {
        if let value = drive.number("temperature_celsius") {
          groupTemperatures["Storage", default: []].append(value)
          let id = drive.text("device_id") ?? String(i)
          row(
            "sensor:drive:" + id, drive.text("model") ?? "Drive temperature", temperature(value),
            drive, 5, value, group: "Storage")
        }
      }
      for (key, label) in [("cpu_temp", "CPU temperature"), ("gpu_temp", "GPU temperature")] {
        if let value = thermal.number(key) {
          row(
            key, label, temperature(value),
            thermal.object(key == "cpu_temp" ? "cpu_temperature_status" : "gpu_temperature_status"),
            3, value)
        }
      }
      var occurrences: [String: Int] = [:]
      for s in thermal.objects("sensors") {
        let label = s.text("label") ?? "Temperature sensor"
        guard let degrees = s.number("temperature") else { continue }
        let group: String
        switch s.text("kind") {
        case "cpu": group = "CPU"
        case "gpu": group = "GPU"
        default:
          if label.localizedCaseInsensitiveContains("battery") {
            group = "Battery"
          } else if label.localizedCaseInsensitiveContains("NAND") {
            group = "Storage"
          } else {
            group = "Other sensors"
          }
        }
        groupTemperatures[group, default: []].append(degrees)
        let identity = [s.text("device_id") ?? "", s.text("source") ?? "", label].joined(
          separator: "/")
        let index = occurrences[identity, default: 0]
        occurrences[identity] = index + 1
        row(
          "sensor:" + identity + "/\(index)", label,
          temperature(degrees), s, 3, degrees, group: group)
      }
      for (group, icon) in [
        ("CPU", "cpu"), ("GPU", "display"), ("Battery", "battery.100"),
        ("Storage", "internaldrive"), ("Other sensors", "thermometer"),
      ] {
        guard let values = groupTemperatures[group], let high = values.max() else { continue }
        let caption = values.count == 1 ? "1 sensor" : "Peak across \(values.count) sensors"
        page.metrics.append(
          metric(group, temperature(high), caption, .thermals, nil, group, symbol: icon))
      }
      if let state = thermal.text("thermal_pressure") {
        page.summary = "Thermal pressure · " + state.capitalized
      }
      let battery = thermal.object("battery")
      if let power = thermal.text("power_source"), power != "unknown" {
        row("power", "Power source", readable(power), battery, 3)
      }
      if let charge = battery.number("percent") {
        row("battery", "Battery", percent(charge), battery, 3, charge)
        if let cycles = battery.number("cycle_count") {
          row("cycles", "Battery cycles", String(Int(cycles)), thermal.object("battery_status"), 3, cycles)
        }
      }
    case .drivers:
      let drivers = data[6] ?? [:]
      paginate(drivers, limit: 32)
      page.summary =
        "\(Int(drivers.number("total_count") ?? 0)) devices · \(Int(drivers.number("attention_count") ?? 0)) need attention"
      for (i, v) in drivers.objects("devices").enumerated() {
        row(
          "device:\(v.text("device_id") ?? String(page.offset+i))", v.text("name") ?? "Device",
          describe(v["status"] ?? NSNull()), v, 6)
      }
      for (i, v) in drivers.objects("services").enumerated() {
        row("service:\(i)", v.text("name") ?? "Service", describe(v["status"] ?? NSNull()), v, 6)
      }
    }
    return page
  }
  private func rate(_ n: Double?) -> String { n.map { byteCount($0) + "/s" } ?? "Unavailable" }
  private func live(_ topic: Int) -> Bool {
    guard let envelope = topics[topic], envelope.text("availability") == "available" else {
      return false
    }
    return envelope.text("freshness") == "current"
  }
  private mutating func paginate(_ data: Object, limit: Int) {
    page.limit = limit
    page.matched = Int(data.number("matched_count") ?? 0)
    page.offset = Int(data.number("page_offset") ?? 0)
  }
  private mutating func row(
    _ id: String, _ title: String, _ value: String, _ object: Object, _ topic: Int,
    _ number: Double? = nil, group: String? = nil
  ) {
    let envelope = topics[topic] ?? [:]
    var details = id == inspectedID ? describe(object) : ""
    if id == inspectedID && settings.audience_mode == "technician" {
      let source = envelope.text("provenance") ?? "SD-300 diagnostics engine"
      let capture = envelope.number("captured_unix_ms").map {
        Date(timeIntervalSince1970: $0 / 1000).formattedForMonitor
      }
      details = [details, source, capture].compactMap { $0 }.filter { !$0.isEmpty }.joined(
        separator: "\n")
    }
    page.rows.append(
      Reading(
        id: id, title: title, value: value.isEmpty ? "Unavailable" : value, detail: details,
        sortValue: number, group: group))
  }
}
extension Date {
  fileprivate var formattedForMonitor: String {
    DateFormatter.localizedString(from: self, dateStyle: .short, timeStyle: .medium)
  }
}
