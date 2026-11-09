#if DEBUG
    import Foundation
    import os
    import OSLog
    import Synchronization

    /// Timing intervals contain no dictated text or field data.
    nonisolated enum LatencySignposts {
        enum Stage {
            case captureStop, unmute, destination, review, readback, postInsertion, modelResponse
            case vad, engine, cleanup, polish, insertion, releaseToInsertion

            var signpostName: StaticString {
                switch self {
                case .modelResponse: "Model response"
                case .captureStop: "Capture stop"
                case .unmute: "Audio restore"
                case .destination: "Destination resolution"
                case .review: "Insertion review"
                case .readback: "Pre-insertion readback"
                case .postInsertion: "Post-insertion work"
                case .vad: "VAD trim"
                case .engine: "Engine"
                case .cleanup: "Cleanup"
                case .polish: "Polish"
                case .insertion: "Insertion"
                case .releaseToInsertion: "Release to insertion"
                }
            }
        }

        private static let log = OSLog(subsystem: "com.jmpijll.EchoNode", category: "latency")
        private static let capture = Mutex<OSSignpostID?>(nil)
        private static let release = Mutex<OSSignpostID?>(nil)

        private struct Recording {
            var enabled = false
            var starts: [UInt64: (String, ContinuousClock.Instant)] = [:]
            var intervals: [Interval] = []
        }

        private static let recording = Mutex(Recording())

        static func startRecording() {
            recording.withLock { $0 = Recording(enabled: true) }
        }

        static func finishRecording() -> [Interval] {
            recording.withLock {
                let result = $0.intervals
                $0 = Recording()
                return result
            }
        }

        private static func noteBegin(_ name: String, id: OSSignpostID) {
            recording.withLock {
                if $0.enabled {
                    $0.starts[id.rawValue] = (name, .now)
                }
            }
        }

        private static func noteEnd(id: OSSignpostID) {
            let now = ContinuousClock.now
            recording.withLock {
                guard $0.enabled, let (name, start) = $0.starts.removeValue(forKey: id.rawValue) else { return }
                let duration = start.duration(to: now).components
                $0.intervals.append(Interval(name: name, seconds: Double(duration.seconds) + Double(duration.attoseconds) / 1e18))
            }
        }

        static func beginRelease() {
            release.withLock {
                guard $0 == nil else { return }
                $0 = begin(.releaseToInsertion)
            }
        }

        static func inserted() {
            let id = release.withLock { pending in
                let id = pending
                pending = nil
                return id
            }
            if let id {
                end(.releaseToInsertion, id)
            }
        }

        static func abandonRelease() {
            release.withLock { $0 = nil }
        }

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
            noteBegin(String(describing: stage), id: id)
            os_signpost(.begin, log: log, name: stage.signpostName, signpostID: id)
            return id
        }

        static func end(_ stage: Stage, _ id: OSSignpostID) {
            noteEnd(id: id)
            os_signpost(.end, log: log, name: stage.signpostName, signpostID: id)
        }
    }
#endif
