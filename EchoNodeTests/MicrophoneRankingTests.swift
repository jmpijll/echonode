@testable import EchoNode
import Foundation
import Testing

struct MicrophoneRankingTests {
    private static let builtIn = AudioInputDevice(id: 1, uid: "built-in", name: "MacBook Microphone", isBuiltIn: true, isVirtual: false)
    private static let usb = AudioInputDevice(id: 2, uid: "usb", name: "Studio USB", isBuiltIn: false, isVirtual: false)
    private static let headset = AudioInputDevice(id: 3, uid: "headset", name: "Headset", isBuiltIn: false, isVirtual: false)
    private static let krisp = AudioInputDevice(id: 4, uid: "krisp", name: "Krisp Microphone", isBuiltIn: false, isVirtual: true)

    private func entry(_ device: AudioInputDevice) -> RankedMicrophone {
        RankedMicrophone(uid: device.uid, name: device.name)
    }

    // MARK: - Resolution

    @Test func theHighestRankedConnectedDeviceComesFirst() {
        let ranking = [entry(Self.usb), entry(Self.builtIn), .systemDefault]
        let candidates = MicrophoneRanking.candidates(ranking: ranking, devices: [Self.builtIn, Self.usb, Self.headset], systemDefault: nil)
        // The headset isn't ranked, so it only follows as a last resort.
        #expect(candidates == [.device(Self.usb), .device(Self.builtIn), .systemDefault, .device(Self.headset)])
    }

    @Test func aRankedDeviceThatIsNotConnectedIsSkipped() {
        let ranking = [entry(Self.usb), entry(Self.builtIn), .systemDefault]
        let candidates = MicrophoneRanking.candidates(ranking: ranking, devices: [Self.builtIn, Self.headset], systemDefault: nil)
        #expect(candidates == [.device(Self.builtIn), .systemDefault, .device(Self.headset)])
    }

    @Test func theSystemDefaultIsAlwaysTheLastResort() {
        #expect(
            MicrophoneRanking.candidates(ranking: [], devices: [Self.builtIn], systemDefault: nil)
                == [.systemDefault, .device(Self.builtIn)]
        )
        #expect(
            MicrophoneRanking.candidates(ranking: [entry(Self.usb)], devices: [Self.usb], systemDefault: nil)
                == [.device(Self.usb), .systemDefault]
        )
        #expect(MicrophoneRanking.candidates(ranking: [entry(Self.usb)], devices: [], systemDefault: nil) == [.systemDefault])
    }

    @Test func aRankedSystemDefaultKeepsItsPlaceAndAppearsOnce() {
        let ranking = [.systemDefault, entry(Self.usb), .systemDefault]
        let candidates = MicrophoneRanking.candidates(ranking: ranking, devices: [Self.usb], systemDefault: nil)
        #expect(candidates == [.systemDefault, .device(Self.usb)])
    }

    @Test func aVirtualDeviceIsNeverChosenUnlessItIsRanked() {
        let devices = [Self.krisp, Self.builtIn]
        #expect(MicrophoneRanking.candidates(ranking: [entry(Self.builtIn)], devices: devices, systemDefault: nil) == [
            .device(Self.builtIn),
            .systemDefault
        ])
        #expect(
            MicrophoneRanking.candidates(ranking: [entry(Self.krisp), entry(Self.builtIn)], devices: devices, systemDefault: nil)
                == [.device(Self.krisp), .device(Self.builtIn), .systemDefault]
        )
    }

    // A ranked System Default is the user's own macOS choice, virtual or not.

    @Test func aRankedSystemDefaultIsHonoredEvenWhenMacOSPointsItAtAVirtualDevice() {
        let devices = [Self.krisp, Self.builtIn]
        #expect(
            MicrophoneRanking.candidates(ranking: [.systemDefault], devices: devices, systemDefault: Self.krisp)
                == [.systemDefault, .device(Self.builtIn)]
        )
        let ranking = [RankedMicrophone.systemDefault, entry(Self.builtIn)]
        #expect(
            MicrophoneRanking.candidates(ranking: ranking, devices: devices, systemDefault: Self.krisp)
                == [.systemDefault, .device(Self.builtIn)]
        )
    }

    @Test func aRankedSystemDefaultIsHonoredWhenOnlyVirtualDevicesAreConnected() {
        #expect(
            MicrophoneRanking.candidates(ranking: [.systemDefault], devices: [Self.krisp], systemDefault: Self.krisp)
                == [.systemDefault]
        )
    }

    // The appended last-resort System Default is EchoNode's own choice.

    @Test func theAppendedLastResortSystemDefaultIsSkippedWhenItIsAnUnrankedVirtualDevice() {
        let devices = [Self.krisp, Self.usb, Self.builtIn]
        // The ranked USB microphone is unplugged: the Krisp default is skipped
        // and a real device, built-in first, takes over.
        let unplugged = MicrophoneRanking.candidates(
            ranking: [entry(Self.usb)], devices: [Self.krisp, Self.builtIn], systemDefault: Self.krisp
        )
        #expect(unplugged == [.device(Self.builtIn)])

        let empty = MicrophoneRanking.candidates(ranking: [], devices: devices, systemDefault: Self.krisp)
        #expect(empty == [.device(Self.builtIn), .device(Self.usb)])
    }

    @Test func aRankedRealDeviceStillComesBeforeTheLastResort() {
        let candidates = MicrophoneRanking.candidates(
            ranking: [entry(Self.usb)], devices: [Self.usb, Self.krisp, Self.builtIn], systemDefault: Self.krisp
        )
        #expect(candidates == [.device(Self.usb), .device(Self.builtIn)])
    }

    @Test func aListedRankedDeviceThatFailsCannotHideTheRealFallbacks() {
        // The ranked USB microphone is still listed (it may fail to start), the
        // system default is an unranked virtual device, and a built-in works.
        let candidates = MicrophoneRanking.candidates(
            ranking: [entry(Self.usb)], devices: [Self.usb, Self.krisp, Self.builtIn, Self.headset], systemDefault: Self.krisp
        )
        #expect(candidates == [.device(Self.usb), .device(Self.builtIn), .device(Self.headset)])
    }

    @Test func fallbacksAreNotRepeatedWhenTheyAreAlreadyRanked() {
        let candidates = MicrophoneRanking.candidates(
            ranking: [entry(Self.builtIn), entry(Self.usb)], devices: [Self.usb, Self.builtIn], systemDefault: nil
        )
        #expect(candidates == [.device(Self.builtIn), .device(Self.usb), .systemDefault])
    }

    @Test func withNoRealDeviceLeftAndNoRankedSystemDefaultThereIsNothingToRecordFrom() {
        let candidates = MicrophoneRanking.candidates(
            ranking: [entry(Self.usb)], devices: [Self.krisp], systemDefault: Self.krisp
        )
        #expect(candidates.isEmpty)
    }

    @Test func theAppendedLastResortSystemDefaultIsUsedWhenItIsReal() {
        let candidates = MicrophoneRanking.candidates(
            ranking: [entry(Self.usb)], devices: [Self.builtIn], systemDefault: Self.builtIn
        )
        #expect(candidates == [.systemDefault, .device(Self.builtIn)])
    }

    @Test func aVirtualSystemDefaultTheUserRankedIsUsed() {
        let ranking = [entry(Self.builtIn), entry(Self.krisp), .systemDefault]
        let candidates = MicrophoneRanking.candidates(
            ranking: ranking, devices: [Self.krisp, Self.builtIn], systemDefault: Self.krisp
        )
        #expect(candidates == [.device(Self.builtIn), .device(Self.krisp), .systemDefault])
    }

    @Test func aRealSystemDefaultIsAlwaysEligible() {
        #expect(
            MicrophoneRanking.candidates(ranking: [], devices: [Self.builtIn], systemDefault: Self.builtIn)
                == [.systemDefault, .device(Self.builtIn)]
        )
    }

    // MARK: - Listing

    @Test func rowsShowLiveNamesAndMarkDevicesThatAreAway() {
        let ranking = [
            RankedMicrophone(uid: "usb", name: "Old Name"),
            RankedMicrophone(uid: "gone", name: "Travel Mic"),
            RankedMicrophone(uid: "nameless", name: ""),
            .systemDefault
        ]
        let rows = MicrophoneRanking.rows(ranking: ranking, devices: [Self.usb])
        #expect(rows.map(\.name) == ["Studio USB", "Travel Mic", "nameless", nil])
        #expect(rows.map(\.isConnected) == [true, false, false, true])
    }

    @Test func virtualDevicesAreOfferedApartFromTheOthers() {
        let devices = [Self.builtIn, Self.krisp, Self.usb]
        let ranking = [entry(Self.usb)]
        #expect(MicrophoneRanking.addableDevices(ranking: ranking, devices: devices, virtual: false) == [Self.builtIn])
        #expect(MicrophoneRanking.addableDevices(ranking: ranking, devices: devices, virtual: true) == [Self.krisp])
    }

    // MARK: - Editing

    @Test func newEntriesGoAboveTheSystemDefault() {
        let ranking = [entry(Self.usb), .systemDefault]
        #expect(MicrophoneRanking.adding(entry(Self.headset), to: ranking) == [entry(Self.usb), entry(Self.headset), .systemDefault])
        #expect(MicrophoneRanking.adding(entry(Self.headset), to: [entry(Self.usb)]) == [entry(Self.usb), entry(Self.headset)])
    }

    @Test func theSystemDefaultIsAddedAtTheEndAndNothingIsAddedTwice() {
        #expect(MicrophoneRanking.adding(.systemDefault, to: [entry(Self.usb)]) == [entry(Self.usb), .systemDefault])
        let ranking = [entry(Self.usb), .systemDefault]
        #expect(MicrophoneRanking.adding(entry(Self.usb), to: ranking) == ranking)
        #expect(MicrophoneRanking.adding(.systemDefault, to: ranking) == ranking)
    }

    @Test func movingSwapsNeighboursAndStopsAtTheEnds() {
        let ranking = [entry(Self.usb), entry(Self.headset), .systemDefault]
        #expect(MicrophoneRanking.moving("headset", by: -1, in: ranking) == [entry(Self.headset), entry(Self.usb), .systemDefault])
        #expect(MicrophoneRanking.moving("usb", by: -1, in: ranking) == ranking)
        #expect(MicrophoneRanking.moving(RankedMicrophone.systemDefaultUID, by: 1, in: ranking) == ranking)
        #expect(MicrophoneRanking.moving("missing", by: 1, in: ranking) == ranking)
    }

    // MARK: - Storage

    @Test func theStoredFormRoundTripsAndDropsDuplicatesAndBlanks() {
        let ranking = [entry(Self.usb), .systemDefault]
        #expect(MicrophoneRanking.decode(MicrophoneRanking.encode(ranking)) == ranking)

        let messy: [[String: String]] = [["uid": "usb", "name": "A"], ["uid": "usb", "name": "B"], ["uid": ""], ["name": "no uid"]]
        #expect(MicrophoneRanking.decode(messy) == [RankedMicrophone(uid: "usb", name: "A")])
    }
}

/// The one-way move from "chosen device" and "prefer built-in" to the ranking.
struct MicrophoneRankingMigrationTests {
    private static let builtIn = AudioInputDevice(id: 1, uid: "built-in", name: "MacBook Microphone", isBuiltIn: true, isVirtual: false)
    private static let usb = AudioInputDevice(id: 2, uid: "usb", name: "Studio USB", isBuiltIn: false, isVirtual: false)
    private let key = SettingsStore.Keys.microphoneRanking

    private func makeDefaults() throws -> UserDefaults {
        let suite = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func aChosenDeviceBecomesAOneEntryRankingAheadOfTheSystemDefault() throws {
        let defaults = try makeDefaults()
        defaults.set("usb", forKey: "preferredInputDeviceUID")

        let store = SettingsStore(defaults: defaults, connectedDevices: { [Self.builtIn, Self.usb] })

        #expect(store.microphoneRanking == [RankedMicrophone(uid: "usb", name: "Studio USB"), .systemDefault])
        #expect(defaults.object(forKey: "preferredInputDeviceUID") == nil)
    }

    @Test func aChosenDeviceThatIsNotPluggedInKeepsItsPlace() throws {
        let defaults = try makeDefaults()
        defaults.set("usb", forKey: "preferredInputDeviceUID")

        let store = SettingsStore(defaults: defaults, connectedDevices: { [Self.builtIn] })

        #expect(store.microphoneRanking == [RankedMicrophone(uid: "usb", name: "usb"), .systemDefault])
    }

    @Test func aChosenDeviceWinsOverPreferBuiltIn() throws {
        let defaults = try makeDefaults()
        defaults.set("usb", forKey: "preferredInputDeviceUID")
        defaults.set(true, forKey: "preferBuiltInMicrophone")

        let store = SettingsStore(defaults: defaults, connectedDevices: { [Self.builtIn, Self.usb] })

        #expect(store.microphoneRanking.map(\.uid) == ["usb", RankedMicrophone.systemDefaultUID])
        #expect(defaults.object(forKey: "preferBuiltInMicrophone") == nil)
    }

    @Test func preferBuiltInPutsTheBuiltInMicrophoneFirst() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: "preferBuiltInMicrophone")

        let store = SettingsStore(defaults: defaults, connectedDevices: { [Self.usb, Self.builtIn] })

        #expect(store.microphoneRanking == [RankedMicrophone(uid: "built-in", name: "MacBook Microphone"), .systemDefault])
        #expect(defaults.object(forKey: "preferBuiltInMicrophone") == nil)
    }

    @Test func preferBuiltInOnAMacWithoutOneLeavesTheSystemDefault() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: "preferBuiltInMicrophone")

        #expect(SettingsStore(defaults: defaults, connectedDevices: { [Self.usb] }).microphoneRanking == [.systemDefault])
    }

    @Test func preferBuiltInTurnedOffChangesNothing() throws {
        let defaults = try makeDefaults()
        defaults.set(false, forKey: "preferBuiltInMicrophone")

        #expect(SettingsStore(defaults: defaults, connectedDevices: { [Self.builtIn] }).microphoneRanking == [.systemDefault])
    }

    @Test func aFreshInstallNeverLooksAtTheDevices() throws {
        let defaults = try makeDefaults()
        let store = SettingsStore(defaults: defaults, connectedDevices: {
            Issue.record("a fresh install has nothing to migrate")
            return []
        })
        #expect(store.microphoneRanking == [.systemDefault])
        #expect(defaults.object(forKey: key) != nil)
    }

    @Test func theMigrationRunsOnceAndNeverOverwritesALaterChange() throws {
        let defaults = try makeDefaults()
        defaults.set("usb", forKey: "preferredInputDeviceUID")
        let first = SettingsStore(defaults: defaults, connectedDevices: { [Self.usb] })
        first.microphoneRanking = [.systemDefault]

        // The old keys reappearing (a downgrade and back) must not redo it.
        defaults.set("usb", forKey: "preferredInputDeviceUID")
        defaults.set(true, forKey: "preferBuiltInMicrophone")
        let second = SettingsStore(defaults: defaults, connectedDevices: { [Self.usb, Self.builtIn] })

        #expect(second.microphoneRanking == [.systemDefault])
    }

    @Test func anExistingRankingIsLeftAlone() throws {
        let defaults = try makeDefaults()
        let stored = [RankedMicrophone(uid: "headset", name: "Headset")]
        defaults.set(MicrophoneRanking.encode(stored), forKey: key)
        defaults.set("usb", forKey: "preferredInputDeviceUID")

        #expect(SettingsStore(defaults: defaults, connectedDevices: { [Self.usb] }).microphoneRanking == stored)
    }
}
