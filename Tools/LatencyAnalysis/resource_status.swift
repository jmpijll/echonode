// Read-only supervisor input. No application graph, models or permissions.
import CoreGraphics
import Darwin
import Foundation
import IOKit.ps

var load = [Double](repeating: 0, count: 3)
_ = load.withUnsafeMutableBufferPointer { getloadavg($0.baseAddress, 3) }
var pressure: Int32 = 0
var size = MemoryLayout.size(ofValue: pressure)
let pressureRead = sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) == 0
var source = "unknown"
if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
   let value = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
    source = value as String
}

let session = CGSessionCopyCurrentDictionary() as? [String: Any]
let locked = session?["CGSSessionScreenIsLocked"] as? Bool ?? (session == nil)
let payload: [String: Any] = [
    "at": Date.now.ISO8601Format(.init(includingFractionalSeconds: true)),
    "load": load, "pressure": pressureRead ? Int(pressure) : 0,
    "source": source, "ac": source == "AC Power", "locked": locked,
    "low_power_mode": ProcessInfo.processInfo.isLowPowerModeEnabled
]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
FileHandle.standardOutput.write(data + Data([10]))
