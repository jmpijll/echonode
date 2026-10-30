import FoundationModels
import SwiftUI

/// Cleanup intensity and the standing instruction for the Foundation Models
/// polish step.
struct CleanupPolishSections: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Section("Cleanup & Polish") {
            Picker("Cleanup intensity", selection: $settings.cleanupIntensity) {
                ForEach(CleanupIntensity.allCases, id: \.self) { level in
                    Text(level.displayName).tag(level)
                }
            }
            .settingsAnchor(.cleanup, "Cleanup intensity")
            .pickerStyle(.segmented)
            Text(settings.cleanupIntensity.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle(isOn: $settings.keepPolishReady) {
                InfoLabel("Keep AI polish ready", Text(
                    """
                    Makes the first dictation after a break faster. Uses extra memory while you dictate regularly, \
                    for up to 15 minutes after your last dictation.
                    """
                ))
            }
            .disabled(settings.cleanupIntensity == .off || SystemLanguageModel.default.availability != .available)
            .settingsAnchor(.cleanup, "Keep AI polish ready")
            availabilityStatus
            RecordedShortcutRow(title: "Undo cleanup shortcut", name: .undoCleanup, purpose: .undoCleanup, note: Self.undoNote)
                .settingsAnchor(.cleanup, "Undo cleanup shortcut")
        }
        .settingsAnchor(.cleanup, "Cleanup & Polish")

        Section {
            TextEditor(text: $settings.standingInstruction)
                .frame(minHeight: 60, maxHeight: 100)
                .font(.body)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(.separator, lineWidth: 1)
                )
        } header: {
            InfoLabel("Standing Instruction", Self.standingNote)
        }
        .settingsAnchor(.cleanup, "Standing Instruction")
    }

    /// After a cleaned-up dictation: the pill button and its shortcut.
    private static var undoNote: Text {
        Text(
            """
            After a dictation whose text was cleaned up, a button appears on the pill for a few seconds. \
            This shortcut does the same, and is only active while that button shows. The original wording \
            goes back in only if the field is untouched; otherwise it is copied to the clipboard.
            """
        )
    }

    /// A single literal (a multi-line string, not concatenated)
    /// so the String Catalog extracts it as one translatable unit.
    private static var standingNote: Text {
        Text(
            """
            A preference for AI polish, such as \u{201C}Never use em dashes\u{201D} or \
            \u{201C}Always write numbers as digits.\u{201D} With Keep my words, it must preserve your wording. \
            Leave blank for none.
            """
        )
    }

    @ViewBuilder
    private var availabilityStatus: some View {
        switch SystemLanguageModel.default.availability {
        case .available:
            Label("Apple Intelligence is ready", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
        case let .unavailable(reason):
            Label(unavailableMessage(reason), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .font(.callout)
        }
    }

    private func unavailableMessage(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible:
            String(localized: "This Mac doesn't support Apple Intelligence, so text is cleaned up without AI polish.")
        case .appleIntelligenceNotEnabled:
            String(localized: "Turn on Apple Intelligence in System Settings to enable AI polish.")
        case .modelNotReady:
            String(localized: "Apple Intelligence is still downloading — text is cleaned up without AI polish for now.")
        @unknown default:
            String(localized: "Apple Intelligence is unavailable right now, so text is cleaned up without AI polish.")
        }
    }
}
