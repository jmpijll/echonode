import Darwin
import Foundation

/// Peak physical footprint of this process so far, in MB. This is what Activity
/// Monitor calls "Memory"; Neural Engine buffers are not in it.
func peakFootprintMB() -> Double {
    var info = rusage_info_current()
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0)
        }
    }
    guard status == 0 else { return -1 }
    return Double(info.ri_lifetime_max_phys_footprint) / 1_048_576
}

func currentFootprintMB() -> Double {
    var info = rusage_info_current()
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0)
        }
    }
    guard status == 0 else { return -1 }
    return Double(info.ri_phys_footprint) / 1_048_576
}

func timed<T>(_ body: () async throws -> T) async rethrows -> (T, Double) {
    let start = ContinuousClock.now
    let value = try await body()
    let elapsed = ContinuousClock.now - start
    return (value, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
}

func fmt(_ value: Double, _ digits: Int = 1) -> String {
    String(format: "%.\(digits)f", value)
}

struct Word: Codable {
    var text: String
    var start: Double
    var end: Double
}

struct SpeakerTurn: Codable {
    var speaker: String
    var start: Double
    var end: Double
}

func readJSON<T: Decodable>(_ type: T.Type, _ path: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(contentsOf: URL(fileURLWithPath: path)))
}

func writeJSON(_ value: some Encodable, _ path: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted]
    try encoder.encode(value).write(to: URL(fileURLWithPath: path))
}
