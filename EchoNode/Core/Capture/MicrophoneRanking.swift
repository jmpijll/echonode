import Foundation

/// One entry of the user's microphone ranking: a device's UID (stable across
/// reconnects, unlike its `AudioDeviceID`) and the name it had when it was
/// ranked, kept so an unplugged microphone still has a label in the list.
nonisolated struct RankedMicrophone: Hashable, Identifiable {
    /// Stands for "whatever macOS considers the default input".
    static let systemDefaultUID = "systemDefault"
    static let systemDefault = RankedMicrophone(uid: systemDefaultUID, name: "")

    let uid: String
    let name: String

    var id: String {
        uid
    }

    var isSystemDefault: Bool {
        uid == Self.systemDefaultUID
    }
}

/// The ranked microphone list: which device to record from, in what order to
/// fall back, and the one-way migration from the two settings it replaced.
nonisolated enum MicrophoneRanking {
    enum Candidate: Equatable {
        case device(AudioInputDevice)
        /// Leave the input alone and record from whatever macOS has selected.
        case systemDefault
    }

    /// What to try, best first. Ranked devices that aren't connected are
    /// skipped.
    ///
    /// A *ranked* "System Default" entry means whatever macOS has selected and
    /// is always honored, even when that is a virtual or aggregate device
    /// (Krisp, BlackHole): the user chose it in macOS, and an install migrated
    /// to `[System Default]` keeps recording what it always did. The
    /// virtual-device rule only limits EchoNode's own choices:
    /// - the system default appended as the last resort when the ranking
    ///   doesn't name it is skipped if it is an unranked virtual device;
    /// - a virtual device is otherwise only used when it is ranked itself.
    ///
    /// The connected non-virtual devices (built-in first) always follow the
    /// ranked candidates as a last resort, so a ranked device that is listed
    /// but fails to start can't leave the recording with nothing to fall to.
    /// With no real device at all, and no ranked System Default, the list is
    /// empty and the caller has no microphone to record from. `systemDefault` is
    /// the device macOS currently has selected, if known.
    static func candidates(
        ranking: [RankedMicrophone], devices: [AudioInputDevice], systemDefault: AudioInputDevice?
    ) -> [Candidate] {
        var result: [Candidate] = []
        for entry in ranking {
            let candidate: Candidate
            if entry.isSystemDefault {
                candidate = .systemDefault
            } else if let device = devices.first(where: { $0.uid == entry.uid }) {
                candidate = .device(device)
            } else {
                continue
            }
            if !result.contains(candidate) {
                result.append(candidate)
            }
        }
        let defaultIsAcceptableLastResort = systemDefault.map { device in
            !device.isVirtual || ranking.contains { $0.uid == device.uid }
        } ?? true
        if defaultIsAcceptableLastResort, !result.contains(.systemDefault) {
            result.append(.systemDefault)
        }
        // Always after the ranked candidates, so one that is listed but fails to
        // start can't hide them.
        let real = devices.filter { !$0.isVirtual }
        for device in real.filter(\.isBuiltIn) + real.filter({ !$0.isBuiltIn }) where !result.contains(.device(device)) {
            result.append(.device(device))
        }
        return result
    }

    // MARK: - Persistence

    /// The ranking as stored: an array of `["uid": …, "name": …]` property-list
    /// dictionaries, so `UserDefaults` needs no encoding step.
    static func decode(_ stored: [[String: String]]) -> [RankedMicrophone] {
        var seen = Set<String>()
        return stored.compactMap { entry in
            guard let uid = entry["uid"], !uid.isEmpty, seen.insert(uid).inserted else { return nil }
            return RankedMicrophone(uid: uid, name: entry["name"] ?? "")
        }
    }

    static func encode(_ ranking: [RankedMicrophone]) -> [[String: String]] {
        ranking.map { ["uid": $0.uid, "name": $0.name] }
    }

    // MARK: - Listing

    /// One line of the Settings list.
    struct Row: Equatable, Identifiable {
        let entry: RankedMicrophone
        /// The live device's name, else the name saved when it was ranked;
        /// `nil` for the system default, which the view names itself.
        let name: String?
        /// False for a ranked microphone that isn't plugged in right now.
        let isConnected: Bool

        var id: String {
            entry.uid
        }
    }

    static func rows(ranking: [RankedMicrophone], devices: [AudioInputDevice]) -> [Row] {
        ranking.map { entry in
            if entry.isSystemDefault {
                return Row(entry: entry, name: nil, isConnected: true)
            }
            let device = devices.first { $0.uid == entry.uid }
            let saved = entry.name.isEmpty ? entry.uid : entry.name
            return Row(entry: entry, name: device?.name ?? saved, isConnected: device != nil)
        }
    }

    /// Connected devices that aren't ranked yet. Virtual ones (Krisp,
    /// BlackHole, aggregates) are listed apart so they are only ever ranked on
    /// purpose.
    static func addableDevices(
        ranking: [RankedMicrophone], devices: [AudioInputDevice], virtual: Bool
    ) -> [AudioInputDevice] {
        devices.filter { device in
            device.isVirtual == virtual && !ranking.contains { $0.uid == device.uid }
        }
    }

    // MARK: - Editing

    /// New entries go above the system default (which is always available, so
    /// anything below it would never be used) and otherwise at the end.
    static func adding(_ entry: RankedMicrophone, to ranking: [RankedMicrophone]) -> [RankedMicrophone] {
        guard !ranking.contains(where: { $0.uid == entry.uid }) else { return ranking }
        var result = ranking
        let index = entry.isSystemDefault ? result.count : (result.firstIndex(where: \.isSystemDefault) ?? result.count)
        result.insert(entry, at: index)
        return result
    }

    static func moving(_ uid: String, by offset: Int, in ranking: [RankedMicrophone]) -> [RankedMicrophone] {
        guard let index = ranking.firstIndex(where: { $0.uid == uid }),
              ranking.indices.contains(index + offset)
        else { return ranking }
        var result = ranking
        result.swapAt(index, index + offset)
        return result
    }

    // MARK: - Migration

    /// The two settings the ranking replaced.
    enum LegacyKeys {
        static let preferredDeviceUID = "preferredInputDeviceUID"
        static let preferBuiltIn = "preferBuiltInMicrophone"
        static let all = [preferredDeviceUID, preferBuiltIn]
    }

    /// Replaces the single chosen device and "prefer built-in" with the ranking
    /// under `key` (once): the first launch that finds no value there derives
    /// one from them and removes them, so later launches skip this and a
    /// change made since is never overwritten. The result records what the old
    /// settings did: a chosen device first, else the built-in microphone first
    /// when it was preferred, then the system default. `connectedDevices` is
    /// only read when a legacy setting needs a device's name or the built-in
    /// microphone looked up.
    static func migrateLegacySettings(
        in defaults: UserDefaults, key: String, connectedDevices: () -> [AudioInputDevice]
    ) {
        guard defaults.object(forKey: key) == nil else { return }
        let legacy = LegacyKeys.self
        var ranking: [RankedMicrophone] = []
        if let uid = defaults.string(forKey: legacy.preferredDeviceUID) {
            let name = connectedDevices().first { $0.uid == uid }?.name ?? uid
            ranking.append(RankedMicrophone(uid: uid, name: name))
        } else if defaults.bool(forKey: legacy.preferBuiltIn),
                  let builtIn = connectedDevices().first(where: \.isBuiltIn) {
            ranking.append(RankedMicrophone(uid: builtIn.uid, name: builtIn.name))
        }
        ranking.append(.systemDefault)
        defaults.set(encode(ranking), forKey: key)
        for legacyKey in legacy.all {
            defaults.removeObject(forKey: legacyKey)
        }
    }
}
