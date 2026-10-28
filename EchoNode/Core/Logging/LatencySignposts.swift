#if DEBUG
    import Foundation
    import os
    import OSLog
    import Synchronization

    /// Timing intervals contain no dictated text or field data.
    nonisolated enum LatencySignposts {
        enum Stage {
            case vad, engine, cleanup, polish, insertion, releaseToInsertion
        }

        private static let log = OSLog(subsystem: "com.jmpijll.EchoNode", category: "latency")
        private static let capture = Mutex<OSSignpostID?>(nil)

        static func beginCapture() {
            let id = OSSignpostID(log: log)
            capture.withLock { $0 = id }
            os_signpost(.begin, log: log, name: "Hotkey to first sample", signpostID: id)
        }

        static func firstSample() {
            let id = capture.withLock { id in
                let pending = id
                id = nil
                return pending
            }
            if let id {
                os_signpost(.end, log: log, name: "Hotkey to first sample", signpostID: id)
            }
        }

        static func abandonCapture() {
            capture.withLock { $0 = nil }
        }

        struct Interval {
            let name: String
            let seconds: TimeInterval
        }

        /// DEBUG test hook: reads only this process's completed latency intervals.
        static func recordedIntervals(since date: Date) throws -> [Interval] {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let predicate = NSPredicate(format: "subsystem == %@ AND category == %@", "com.jmpijll.EchoNode", "latency")
            let entries = try store.getEntries(at: store.position(date: date), matching: predicate)
            var starts: [UInt64: (String, Date)] = [:]
            var intervals: [Interval] = []
            for case let entry as OSLogEntrySignpost in entries {
                switch entry.signpostType {
                case .intervalBegin:
                    starts[entry.signpostIdentifier] = (entry.signpostName, entry.date)
                case .intervalEnd:
                    if let (name, start) = starts.removeValue(forKey: entry.signpostIdentifier), name == entry.signpostName {
                        intervals.append(Interval(name: name, seconds: entry.date.timeIntervalSince(start)))
                    }
                default:
                    break
                }
            }
            return intervals
        }

        static func begin(_ stage: Stage) -> OSSignpostID {
            let id = OSSignpostID(log: log)
            switch stage {
            case .vad: os_signpost(.begin, log: log, name: "VAD trim", signpostID: id)
            case .engine: os_signpost(.begin, log: log, name: "Engine", signpostID: id)
            case .cleanup: os_signpost(.begin, log: log, name: "Cleanup", signpostID: id)
            case .polish: os_signpost(.begin, log: log, name: "Polish", signpostID: id)
            case .insertion: os_signpost(.begin, log: log, name: "Insertion", signpostID: id)
            case .releaseToInsertion: os_signpost(.begin, log: log, name: "Release to completion", signpostID: id)
            }
            return id
        }

        static func end(_ stage: Stage, _ id: OSSignpostID) {
            switch stage {
            case .vad: os_signpost(.end, log: log, name: "VAD trim", signpostID: id)
            case .engine: os_signpost(.end, log: log, name: "Engine", signpostID: id)
            case .cleanup: os_signpost(.end, log: log, name: "Cleanup", signpostID: id)
            case .polish: os_signpost(.end, log: log, name: "Polish", signpostID: id)
            case .insertion: os_signpost(.end, log: log, name: "Insertion", signpostID: id)
            case .releaseToInsertion: os_signpost(.end, log: log, name: "Release to completion", signpostID: id)
            }
        }
    }
#endif
