import Foundation
import Sparkle

/// Sparkle's standard update windows, except that the one-time consent prompt
/// waits for a quiet moment.
///
/// Sparkle decides to ask on the next main-queue cycle after it starts and then
/// activates the app to show the window, so checking "quiet" before starting
/// the updater is not enough: dictation can begin in between. Holding the
/// request at presentation time is the only point where that is certain.
/// `updaterShouldPromptForPermissionToCheckForUpdates` can only suppress the
/// prompt, not bring it back later, and `resetUpdateCycle` never re-asks, which
/// is why this subclass exists (ADR 0009).
@MainActor
final class UpdateUserDriver: SPUStandardUserDriver {
    private var heldRequest: (request: SPUUpdatePermissionRequest, reply: (SUUpdatePermissionResponse) -> Void)?
    private let deferral: UpdateDeferral

    init(hostBundle: Bundle, delegate: SPUStandardUserDriverDelegate?, deferral: UpdateDeferral) {
        self.deferral = deferral
        super.init(hostBundle: hostBundle, delegate: delegate)
    }

    override func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        heldRequest = (request, reply)
        deferral.presentConsent { [weak self] in self?.presentHeldRequest() }
    }

    /// `Check for Updates…` while the prompt is held: the user asked, so ask now.
    override func showUpdateInFocus() {
        guard !deferral.presentHeldConsentNow() else { return }
        super.showUpdateInFocus()
    }

    /// Answers a held prompt with the user's choice from Settings instead of
    /// asking again later. Returns whether there was one.
    @discardableResult
    func answerHeldRequest(automaticChecks: Bool) -> Bool {
        guard let held = heldRequest else { return false }
        heldRequest = nil
        deferral.dropHeldConsent()
        held.reply(SUUpdatePermissionResponse(automaticUpdateChecks: automaticChecks, sendSystemProfile: false))
        return true
    }

    private func presentHeldRequest() {
        guard let held = heldRequest else { return }
        heldRequest = nil
        super.show(held.request, reply: held.reply)
    }
}
