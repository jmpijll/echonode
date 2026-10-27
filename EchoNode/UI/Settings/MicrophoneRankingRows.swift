import SwiftUI

/// The rows of Settings → General → Microphone: the ranked list with reorder
/// and remove buttons, then the ways to add a device.
struct MicrophoneRankingRows: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        let settings = dependencies.settings
        let monitor = dependencies.audioCapture.devices
        let ranking = settings.microphoneRanking
        let rows = MicrophoneRanking.rows(ranking: ranking, devices: monitor.devices)

        Group {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                rowView(row, index: index, count: rows.count, in: settings)
            }
            addControls(ranking: ranking, devices: monitor.devices, in: settings)
            Text(
                """
                EchoNode records from the first connected microphone in this list, and carries on with the next if it \
                disappears. System Default means whatever macOS has selected, even a virtual device such as Krisp, and is \
                always available, so anything below it is never used. Virtual devices you haven't added are never picked on \
                their own. Putting the built-in microphone first keeps a Bluetooth headset from dropping your recording to \
                call quality.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .onAppear { monitor.beginObserving() }
        .onDisappear { monitor.endObserving() }
    }

    private func rowView(_ row: MicrophoneRanking.Row, index: Int, count: Int, in settings: SettingsStore) -> some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 16, alignment: .trailing)
            Text(row.name ?? String(localized: "System Default"))
                .foregroundStyle(row.isConnected ? .primary : .secondary)
            if !row.isConnected {
                Text("Not connected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                settings.microphoneRanking = MicrophoneRanking.moving(row.entry.uid, by: -1, in: settings.microphoneRanking)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(index == 0)
            .accessibilityLabel(Text("Move up"))
            Button {
                settings.microphoneRanking = MicrophoneRanking.moving(row.entry.uid, by: 1, in: settings.microphoneRanking)
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(index == count - 1)
            .accessibilityLabel(Text("Move down"))
            Button {
                settings.microphoneRanking.removeAll { $0.uid == row.entry.uid }
            } label: {
                Image(systemName: "minus.circle")
            }
            .accessibilityLabel(Text("Remove"))
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private func addControls(ranking: [RankedMicrophone], devices: [AudioInputDevice], in settings: SettingsStore) -> some View {
        let regular = MicrophoneRanking.addableDevices(ranking: ranking, devices: devices, virtual: false)
        let virtual = MicrophoneRanking.addableDevices(ranking: ranking, devices: devices, virtual: true)
        let systemDefaultMissing = !ranking.contains(where: \.isSystemDefault)

        Menu("Add microphone") {
            ForEach(regular) { device in
                Button(device.name) { add(device, to: settings) }
            }
            if systemDefaultMissing {
                Button("System Default") { settings.microphoneRanking = MicrophoneRanking.adding(.systemDefault, to: ranking) }
            }
        }
        .settingsAnchor(.general, "Add microphone")
        .settingsAnchor(.general, virtual.isEmpty ? "Show other devices" : "Other devices fallback")
        .disabled(regular.isEmpty && !systemDefaultMissing)

        if !virtual.isEmpty {
            DisclosureGroup("Show other devices") {
                ForEach(virtual) { device in
                    HStack {
                        Text(device.name)
                        Spacer()
                        Button("Add") { add(device, to: settings) }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .settingsAnchor(.general, "Show other devices")
        }
    }

    private func add(_ device: AudioInputDevice, to settings: SettingsStore) {
        settings.microphoneRanking = MicrophoneRanking.adding(
            RankedMicrophone(uid: device.uid, name: device.name), to: settings.microphoneRanking
        )
    }
}
