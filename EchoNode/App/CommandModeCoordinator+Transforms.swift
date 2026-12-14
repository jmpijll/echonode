import Foundation

/// Menu-triggered selection rewrites (Transforms and Casing).
extension CommandModeCoordinator {
    /// Runs a saved Transform preset against the current selection —
    /// the menu-triggered counterpart to `beginCommand`/`endCommand`,
    /// skipping straight past the recording/transcribing steps since the
    /// instruction is already known and stored. Requires a non-empty
    /// selection: unlike spoken Command Mode, there's no "generate inline"
    /// fallback here — a Transform is specifically "rewrite what's selected."
    func runTransform(_ preset: TransformPreset) async {
        guard appState.phase == .idle, let (bundleID, _) = resolvedFrontmostTarget() else { return }
        guard commandSession.isAvailable else {
            setOutcome(.unavailable)
            return
        }
        guard let selection = selectionForMenuAction() else { return }
        // Pinned alongside `selection` — the AI rewrite call below can
        // take a moment, and insertion should still land in the field the
        // selection came from even if focus has since moved on.
        let element = focusedElement()
        guard appState.transition(to: .generating) else { return }

        let outcome = await transformRunner.presetOutcome(preset, selection: selection, commandSession: commandSession)
        setOutcome(outcome)

        var flash: HUDFlash?
        if case let .transformCompleted(_, text) = outcome {
            appState.transition(to: .inserting)
            flash = await transformRunner.insertAndRecord(
                text, rawText: preset.instruction, targeting: bundleID, element: element, engineTag: "transform"
            )
        }
        // Hide before the phase transition so an existing undo/language offer
        // panel whose timer was cancelled by `.generating` is never left
        // ordered front with an empty view when `flash == nil`.
        hud.hide()
        appState.transition(to: .idle)
        if let flash {
            hud.flash(flash)
        }
    }

    /// Deterministic casing conversion, the menu-triggered counterpart
    /// to `runTransform` — but unlike a saved Transform (or spoken Command
    /// Mode), this needs no Foundation Models call at all: camelCase/
    /// snake_case/PascalCase/kebab-case each have exactly one correct
    /// answer per input, computed directly by `CasingConverter`. Works even
    /// when Apple Intelligence is unavailable, which is why there's no
    /// `commandSession.isAvailable` guard here unlike every other method in
    /// this coordinator.
    func runCasing(_ style: CasingStyle) async {
        guard appState.phase == .idle, let (bundleID, _) = resolvedFrontmostTarget() else { return }
        guard let selection = selectionForMenuAction() else { return }
        // Pinned alongside `selection` — same reasoning as `runTransform`,
        // even though `CasingConverter` itself is synchronous/instant: keeps
        // both menu-triggered rewrite paths consistent.
        let element = focusedElement()
        guard appState.transition(to: .generating) else { return }

        let text = CasingConverter.convert(selection, to: style)
        setOutcome(.transformCompleted(presetName: style.displayName, text: text))
        appState.transition(to: .inserting)
        let flash = await transformRunner.insertAndRecord(
            text, rawText: "casing:\(style.rawValue)", targeting: bundleID, element: element, engineTag: "casing"
        )

        // Hide before the phase transition — see `runTransform(_:)`.
        hud.hide()
        appState.transition(to: .idle)
        if let flash {
            hud.flash(flash)
        }
    }
}
