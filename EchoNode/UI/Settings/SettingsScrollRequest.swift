import Observation
import SwiftUI

nonisolated struct SettingsAnchor: Hashable {
    let tab: SettingsTab
    let label: String
}

@MainActor @Observable final class SettingsScrollRequest {
    private(set) var count = 0
    private(set) var isPending = false
    private(set) var target = SettingsAnchor(tab: .general, label: "Microphone")
    private(set) var appBundleID: String?

    func request(_ target: SettingsAnchor = SettingsAnchor(tab: .general, label: "Microphone"), appBundleID: String? = nil) {
        self.target = target
        self.appBundleID = appBundleID
        count += 1
        isPending = true
    }

    func consume() {
        isPending = false
    }
}

private struct SettingsAnchorModifier: ViewModifier {
    @Environment(AppDependencies.self) private var dependencies
    let anchor: SettingsAnchor
    @State private var highlighted = false

    func body(content: Content) -> some View {
        content
            .id(anchor)
            .background(highlighted ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onChange(of: dependencies.microphoneSectionRequest.count) { highlightIfRequested() }
            .onAppear { highlightIfRequested() }
    }

    private func highlightIfRequested() {
        let request = dependencies.microphoneSectionRequest
        guard request.target == anchor, request.isPending else {
            highlighted = false
            return
        }
        highlighted = true
        let count = request.count
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if request.count == count {
                highlighted = false
            }
        }
    }
}

extension View {
    func settingsAnchor(_ tab: SettingsTab, _ label: String) -> some View {
        modifier(SettingsAnchorModifier(anchor: SettingsAnchor(tab: tab, label: label)))
    }
}
