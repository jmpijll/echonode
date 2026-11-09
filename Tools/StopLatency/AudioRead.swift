// Read-only output-device timing. No mute/volume write and no microphone.
import CoreAudio
import Foundation

@main struct AudioRead {
    static func main() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            print("output_device_unavailable=true")
            return
        }
        for (name, selector) in [("mute", kAudioDevicePropertyMute), ("volume", kAudioDevicePropertyVolumeScalar)] {
            var values: [Double] = []
            var errors = 0
            for _ in 0 ..< 100 {
                var property = AudioObjectPropertyAddress(
                    mSelector: selector,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: kAudioObjectPropertyElementMain
                )
                var value: UInt32 = 0
                var size = UInt32(MemoryLayout.size(ofValue: value))
                let start = ContinuousClock.now
                let status = AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value)
                let duration = start.duration(to: .now).components
                values.append(Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
                if status != noErr {
                    errors += 1
                }
            }
            values.sort()
            print("output_\(name)_read_median_seconds=\(values[50]) max_seconds=\(values.last ?? 0) errors=\(errors)")
        }
    }
}
