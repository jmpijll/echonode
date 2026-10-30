import Foundation
import IOKit.ps

@MainActor protocol PowerSourceMonitoring: AnyObject {
    var isOnBattery: Bool { get }
    func startMonitoring(_ onChange: @escaping @MainActor () -> Void)
    func stopMonitoring()
}

/// Read-only IOKit power-source observation, registered only on the main run loop.
@MainActor final class SystemPowerSource: PowerSourceMonitoring {
    private var source: CFRunLoopSource?
    private var onChange: (@MainActor () -> Void)?

    nonisolated static var currentType: String {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return "Unknown" }
        return type as String
    }

    var isOnBattery: Bool {
        Self.currentType == kIOPMBatteryPowerKey
    }

    func startMonitoring(_ onChange: @escaping @MainActor () -> Void) {
        guard source == nil else { return }
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ @Sendable context in
            SystemPowerSource.changed(context)
        }, context)?.takeRetainedValue() else {
            Log.app.warning("Could not observe power-source changes for polish preparation")
            return
        }
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stopMonitoring() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        source = nil
        onChange = nil
    }

    isolated deinit { stopMonitoring() }

    private nonisolated static func changed(_ context: UnsafeMutableRawPointer?) {
        guard let context else { return }
        // This C callback runs on the main run loop, where the source was added.
        let observer = Unmanaged<SystemPowerSource>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { observer.onChange?() }
    }
}
