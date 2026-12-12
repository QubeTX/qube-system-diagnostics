import Foundation

typealias Object = [String: Any]

struct MonitorError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

struct Preferences: Codable, Equatable {
  var audience_mode = "user"
  var temperature_unit = "celsius"
  var chart_density = "balanced"
  var reduced_motion = true
  var tray_enabled = true
  var close_to_tray = true
  var launch_at_login = false
  var last_section = 0
}

// Each instance is confined to the sampling queue. Buffers belong to Swift.
final class Engine {
  private(set) var handle: UnsafeMutableRawPointer?
  let metadata: Object
  private var sequences = [UInt64](repeating: 0, count: 9)
  private var scratch = [UInt8](repeating: 0, count: 8192)

  init() throws {
    guard sd300_engine_abi_version() == 2, sd300_engine_schema_version() == 2 else {
      throw MonitorError("The installed diagnostics engine requires repair.")
    }
    var bytes = [UInt8](repeating: 0, count: 1024)
    var size = 0
    let status = sd300_engine_metadata(&bytes, bytes.count, &size)
    guard status == 0, size > 0, size <= bytes.count, bytes[size - 1] == 0,
      let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(size - 1))) as? Object,
      object["product_version"] as? String == buildVersion
    else {
      throw MonitorError("The monitor and its diagnostics engine have different versions.")
    }
    metadata = object
    guard sd300_engine_create(&handle) == 0 else {
      throw MonitorError("The diagnostics engine could not start.")
    }
  }
  deinit {
    if let h = handle {
      sd300_engine_stop(h)
      sd300_engine_destroy(h)
    }
  }
  func start() throws {
    guard sd300_engine_start(handle) == 0 else { throw MonitorError("Collection could not start.") }
  }

  typealias Read = (UnsafeMutablePointer<UInt8>?, Int, UnsafeMutablePointer<Int>?) -> Int32
  func bytes(_ read: Read) throws -> Data? {
    for _ in 0..<4 {
      var required = 0
      let status = scratch.withUnsafeMutableBufferPointer {
        read($0.baseAddress, $0.count, &required)
      }
      if status == 1 { return nil }
      if status == 2, required > scratch.count, required <= 8 * 1024 * 1024 {
        scratch = [UInt8](repeating: 0, count: required)
        continue
      }
      guard status == 0, required > 0, required <= scratch.count, scratch[required - 1] == 0 else {
        throw MonitorError("Engine read failed (\(status)).")
      }
      return Data(scratch.prefix(required - 1))
    }
    throw MonitorError("The sample grew during collection. Retrying.")
  }

  func topic(_ topic: Int) throws -> Object? {
    let old = sequences[topic]
    var sequence: UInt64 = 0
    let h = handle
    guard
      let data = try bytes({ sd300_engine_read_topic(h, UInt32(topic), old, $0, $1, $2, &sequence) }
      )
    else { return nil }
    guard let result = try JSONSerialization.jsonObject(with: data) as? Object else {
      throw MonitorError("Invalid topic envelope.")
    }
    sequences[topic] = sequence
    return result
  }

  func preferences() throws -> Preferences {
    struct Document: Decodable { let gui: Preferences }
    guard let data = try bytes(sd300_engine_read_settings) else {
      throw MonitorError("Settings unavailable.")
    }
    return try JSONDecoder().decode(Document.self, from: data).gui
  }

  func save(_ settings: Preferences) throws {
    struct Document: Encodable {
      let schema_version = 1
      let gui: Preferences
    }
    let bytes = try JSONEncoder().encode(Document(gui: settings))
    let status = bytes.withUnsafeBytes {
      sd300_engine_write_settings($0.bindMemory(to: UInt8.self).baseAddress, $0.count)
    }
    guard status == 0 else { throw MonitorError("Settings could not be saved.") }
  }

  func processPage(after: UInt64) throws -> (UInt64, Object)? {
    var page = SDProcesses()
    let result = sd300_engine_read_process_summary(handle, after, &page)
    if result == 1 { return nil }
    guard result == 0, page.row_count <= 16 else {
      throw MonitorError("Process inventory could not be read.")
    }
    let count = Int(page.row_count)
    func string<T>(_ field: T, _ length: UInt32) -> String {
      withUnsafeBytes(of: field) { String(decoding: $0.prefix(Int(length)), as: UTF8.self) }
    }
    let rows: [Object] = withUnsafeBytes(of: &page.rows) { buffer in
      buffer.bindMemory(to: SDProcess.self).prefix(count).map { row in
        var item: Object = [
          "pid": row.pid, "name": string(row.name, row.name_len),
          "friendly_name": string(row.friendly_name, row.friendly_name_len),
          "status": string(row.status, row.status_len),
        ]
        if row.availability_flags & 1 != 0 { item["cpu_percent"] = row.cpu_percent }
        if row.availability_flags & 2 != 0 { item["memory_bytes"] = row.memory_bytes }
        if row.availability_flags & 4 != 0 { item["start_time_unix_ms"] = row.start_time_unix_ms }
        return item
      }
    }
    return (
      page.sequence,
      [
        "list": rows, "total_count": page.total_count, "matched_count": page.matched_count,
        "page_offset": page.page_offset, "total_threads": page.total_threads,
        "observation_status": page.observation_status,
      ]
    )
  }
}
