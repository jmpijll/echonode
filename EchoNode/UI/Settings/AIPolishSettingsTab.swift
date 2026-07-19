import FoundationModels
import SwiftData
import SwiftUI

/// Cleanup intensity, per-app-category tone, and app-category assignment
/// for the Foundation Models polish step (M6).
struct AIPolishSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \AppCategoryAssignment.bundleID) private var assignments: [AppCategoryAssignment]

    @State private var newBundleID = ""
    @State private var newCategory: AppCategory = .other

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Picker("Cleanup intensity", selection: $settings.cleanupIntensity) {
                    ForEach(CleanupIntensity.allCases, id: \.self) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                Text(settings.cleanupIntensity.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                availabilityStatus
            }

            Section("Standing Instruction") {
                // A single literal (a multi-line string, not concatenated)
                // so the String Catalog extracts it as one translatable unit.
                Text(
                    """
                    An always-on style preference applied to every AI polish, on top of tone and intensity — \
                    e.g. \u{201C}Never use em dashes\u{201D} or \u{201C}Always write numbers as digits.\u{201D} \
                    Leave blank for none.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                TextEditor(text: $settings.standingInstruction)
                    .frame(minHeight: 60, maxHeight: 100)
                    .font(.body)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(.separator, lineWidth: 1)
                    )
            }

            Section("Tone by App Category") {
                ForEach(AppCategory.allCases, id: \.self) { category in
                    Picker(category.displayName, selection: toneBinding(for: category)) {
                        ForEach(ToneStyle.allCases, id: \.self) { tone in
                            Text(tone.displayName).tag(tone)
                        }
                    }
                }
            }

            Section("App Categories") {
                Text("Assign apps to a category so their tone applies automatically. Unassigned apps use \u{201C}Other.\u{201D}")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    AppPickerField(bundleID: $newBundleID)
                    Picker("Category", selection: $newCategory) {
                        ForEach(AppCategory.allCases, id: \.self) { category in
                            Text(category.displayName).tag(category)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                    Button("Add", action: addAssignment)
                        .disabled(trimmedBundleID.isEmpty)
                }
                ForEach(assignments) { assignment in
                    HStack {
                        Text(InstalledApplicationDirectory.displayName(forBundleID: assignment.bundleID))
                        Spacer()
                        Text((AppCategory(rawValue: assignment.category) ?? .other).displayName)
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            modelContext.delete(assignment)
                            try? modelContext.save()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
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

    private func toneBinding(for category: AppCategory) -> Binding<ToneStyle> {
        Binding(
            get: { dependencies.settings.tone(for: category) },
            set: { dependencies.settings.setTone($0, for: category) }
        )
    }

    private func addAssignment() {
        // Update in place rather than inserting a duplicate row (M13) if
        // this bundle ID already has an assignment.
        if let existing = assignments.first(where: { $0.bundleID == trimmedBundleID }) {
            existing.category = newCategory.rawValue
        } else {
            modelContext.insert(AppCategoryAssignment(bundleID: trimmedBundleID, category: newCategory.rawValue))
        }
        try? modelContext.save()
        newBundleID = ""
        newCategory = .other
    }

    private var trimmedBundleID: String {
        newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
