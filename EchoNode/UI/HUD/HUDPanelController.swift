import AppKit
import SwiftUI

/// Owns the floating recording pill's window.
///
/// The panel is a borderless, non-activating `NSPanel` so it can never steal
/// *keyboard* focus from the app being dictated into — that would redirect
/// the inserted text. `.nonactivatingPanel` means it can still accept mouse
/// events (needed so the user can drag it, below) without ever becoming key
/// or activating the app, so dragging is safe with respect to insertion
/// targeting. It joins every Space (including full-screen apps) and floats
/// at status-bar level, by default near the bottom of the active screen.
///
/// The pill decides its own size from what it says; the panel follows it
/// (`RecordingHUDView.onSizeChange`) and stays centred on the same point.
@MainActor final class HUDPanelController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private let audio: AudioCaptureService
    private let settings: SettingsStore
    private let design: HUDDesign
    private let visibleFrame: () -> NSRect?
    private let isPrimaryMouseButtonDown: () -> Bool
    private var panel: DraggableHUDPanel?
    private var announcer: HUDAnnouncer?
    private var isPositioning = false
    private var lastContentSize: CGSize?
    private lazy var flashPresenter = HUDFlashPresenter(
        appState: appState,
        present: { [weak self] in self?.showPanel() },
        dismiss: { [weak self] in self?.panel?.orderOut(nil) }
    )

    var isPanelVisible: Bool {
        panel?.isVisible ?? false
    }

    var panelFrame: NSRect? {
        panel?.frame
    }

    /// Optional test hook invoked right before `orderFrontRegardless()` with
    /// the panel's frame; `nil` in production so no frame history is retained.
    var onOrderFrontForTesting: ((NSRect) -> Void)?

    func beginUserDragForTesting() {
        panel?.beginUserDrag()
    }

    /// Right-click menu actions; wired by `AppDependencies`, which owns the
    /// windows they open.
    var onOpenSettings: (() -> Void)?
    var onOpenHistory: (() -> Void)?
    var onOpenMicrophoneSettings: (() -> Void)?
    /// The text of the most recent dictation, for the Copy button.
    var lastDictationText: (() -> String?)?
    /// Called whenever something other than the undo offer shows, replaces or
    /// hides the panel, so the offer can end with it.
    var onTakeover: (() -> Void)?

    init(
        appState: AppState,
        audio: AudioCaptureService,
        settings: SettingsStore,
        design: HUDDesign = .standard,
        visibleFrame: @escaping () -> NSRect? = { (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame },
        isPrimaryMouseButtonDown: @escaping () -> Bool = { (NSEvent.pressedMouseButtons & 1) != 0 }
    ) {
        self.appState = appState
        self.audio = audio
        self.settings = settings
        self.design = design
        self.visibleFrame = visibleFrame
        self.isPrimaryMouseButtonDown = isPrimaryMouseButtonDown
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        announcer = HUDAnnouncer(content: { [appState, audio] in
            Self.resolvedContent(appState: appState, audio: audio)
        })
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private static func resolvedContent(appState: AppState, audio: AudioCaptureService) -> HUDPillContent? {
        HUDPillContent.resolve(HUDPillContent.Inputs(
            phase: appState.phase, mode: appState.hudMode, cancelConfirmationPending: appState.cancelConfirmationPending,
            hasLiveTranscript: !appState.liveTranscript.isEmpty, inputIsSilent: audio.inputIsSilent,
            inputDeviceName: audio.inputDeviceName, flaggedLowConfidence: appState.lastInsertionFlaggedLowConfidence,
            flash: appState.hudFlash, undoOffered: appState.requestCleanupUndo != nil,
            suggestedLanguageName: appState.languageSuggestion?.languageName
        ))
    }

    func show() {
        onTakeover?()
        flashPresenter.cancel()
        showPanel()
    }

    /// Briefly shows an outcome message ("No speech detected") while idle,
    /// then hides again. A recording that starts meanwhile takes the panel
    /// over via `show`. `after` runs once the message has gone — the pill's
    /// next content waits behind what just happened to the text.
    func flash(_ flash: HUDFlash, then after: (() -> Void)? = nil) {
        onTakeover?()
        flashPresenter.flash(flash, then: after)
    }

    /// The low-confidence review state — its own size call (not another
    /// `expanded` case) since the review content (highlighted text + two
    /// buttons) needs meaningfully more room than either existing size.
    /// Still the same non-activating panel as every other HUD state — see
    /// this type's own doc comment on why that matters, and
    /// `DictationCoordinator.awaitLowConfidenceReview`'s doc comment for
    /// what specifically depends on it never stealing key focus here.
    func showReview() {
        onTakeover?()
        flashPresenter.cancel()
        showPanel()
    }

    /// Shows the pill with its "Undo cleanup" button; the caller owns how long
    /// it stays up (`CleanupUndoOffer`).
    func showUndoOffer() {
        flashPresenter.cancel()
        showPanel()
    }

    /// Shows the pill with its "Dictate in German?" offer; the
    /// caller owns how long it stays up (`LanguageSuggestionOffer`).
    func showLanguageSuggestion() {
        flashPresenter.cancel()
        showPanel()
    }

    func hide() {
        onTakeover?()
        flashPresenter.cancel()
        panel?.cancelUserDrag()
        panel?.orderOut(nil)
    }

    private func showPanel() {
        let panel = panel ?? makePanel()
        position(panel, size: lastContentSize ?? panel.frame.size)
        panel.orderFrontRegardless()
    }

    /// The pill drew itself at a new size (a longer message, the timer
    /// appearing); the panel grows or shrinks around the same centre.
    ///
    /// Positive sizes are recorded even while hidden so the next `showPanel()`
    /// positions the panel at its latest size before ordering it front. A zero
    /// size means `RecordingHUDView` rendered `EmptyView()`; if the panel is
    /// still visible with nothing to display, order it out so an empty
    /// transparent panel never lingers at `.statusBar` level.
    func pillResized(to rawSize: CGSize) {
        guard rawSize.width > 0, rawSize.height > 0 else {
            if let panel, panel.isVisible, Self.resolvedContent(appState: appState, audio: audio) == nil {
                panel.orderOut(nil)
            }
            return
        }
        let size = rawSize.roundedUp
        lastContentSize = size
        guard let panel, panel.isVisible, panel.frame.size != size else { return }
        position(panel, size: size)
    }

    private func perform(_ action: HUDFlashAction) {
        switch action {
        case .openSystemSettings:
            NSWorkspace.shared.open(PermissionsService.microphoneSettingsURL)
        case .copyLastDictation:
            guard let text = lastDictationText?() else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            flash(.copiedToClipboard)
        }
    }

    private func makePanel() -> DraggableHUDPanel {
        let panel = DraggableHUDPanel(
            contentRect: NSRect(origin: .zero, size: CGSize(width: RecordingHUDMetrics.minimumWidth, height: RecordingHUDMetrics.height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the pill draws its own material edge
        // Draggable (post-1.0 roadmap item) — needs real mouse events, so
        // this can no longer ignore them the way it did pre-1.0. A
        // nonactivating panel doesn't become key from a click, so the
        // dictation target app's focus is unaffected either way.
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.delegate = self
        panel.isPrimaryMouseButtonDown = isPrimaryMouseButtonDown
        panel.onDoubleClick = { [weak self] in self?.resetPosition() }
        panel.onRightClick = { [weak self] event in self?.showContextMenu(for: event) }
        panel.onOrderFront = { [weak self] frame in self?.onOrderFrontForTesting?(frame) }
        let hosting = NSHostingView(
            rootView: RecordingHUDView(
                appState: appState, audio: audio, design: design,
                onOpenMicrophoneSettings: { [weak self] in self?.onOpenMicrophoneSettings?() },
                onFlashAction: { [weak self] in self?.perform($0) },
                onSizeChange: { [weak self] in self?.pillResized(to: $0) }
            )
        )
        // The panel is sized by `position(_:size:)` alone. A hosting view that is the
        // window's own content view makes SwiftUI resize the window to the fractional
        // content size, anchored at its left edge, which un-centres the pill and shaves
        // the end off the glass; inside a plain container it leaves the window alone.
        hosting.sizingOptions = []
        let container = NSView()
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        self.panel = panel
        return panel
    }

    /// Bottom-center of the screen the user is working on, above the Dock —
    /// offset by however far the user has previously dragged the pill
    /// (`SettingsStore.hudOffsetX/Y`), clamped back onto the *current*
    /// screen's visible frame so a position saved on a since-disconnected
    /// external display can never push the pill off-screen. `size` is
    /// the pill's current size.
    private func position(_ panel: DraggableHUDPanel, size: CGSize) {
        guard let visible = visibleFrame() else { return }
        let frame = HUDPanelGeometry.frame(
            for: size, in: visible, offset: CGPoint(x: settings.hudOffsetX, y: settings.hudOffsetY)
        )
        panel.cancelUserDrag()
        isPositioning = true
        defer { isPositioning = false }
        // Redrawn at once: the Liquid Glass shape otherwise keeps the old width until the next repaint.
        panel.setFrame(frame, display: panel.isVisible)
    }

    /// Double-clicking the pill puts it back at the default bottom-center
    /// position — the only way to recover it without editing UserDefaults
    /// directly if it's ever dragged somewhere awkward. Keeps whatever size
    /// the pill currently is (e.g. mid streaming dictation) — a position
    /// reset shouldn't also silently resize it.
    private func resetPosition() {
        panel?.cancelUserDrag()
        settings.hudOffsetX = 0
        settings.hudOffsetY = 0
        if let panel {
            position(panel, size: panel.frame.size)
        }
    }

    private func showContextMenu(for event: NSEvent) {
        guard let view = panel?.contentView else { return }
        let menu = NSMenu()
        if audio.inputIsSilent {
            menu.addItem(menuItem(String(localized: "Microphone Settings…"), action: #selector(openMicrophoneSettings)))
            menu.addItem(.separator())
        }
        menu.addItem(menuItem(String(localized: "Settings…"), action: #selector(openSettings)))
        menu.addItem(menuItem(String(localized: "Open History"), action: #selector(openHistory)))
        menu.addItem(.separator())
        menu.addItem(menuItem(String(localized: "Reset Position"), action: #selector(resetPositionFromMenu)))
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func openMicrophoneSettings() {
        onOpenMicrophoneSettings?()
    }

    @objc private func openHistory() {
        onOpenHistory?()
    }

    @objc private func resetPositionFromMenu() {
        resetPosition()
    }

    @objc private func screenParametersDidChange(_ notification: Notification) {
        panel?.cancelUserDrag()
    }

    func windowWillMove(_ notification: Notification) {
        guard !isPositioning, isPrimaryMouseButtonDown() else { return }
        panel?.beginUserDrag()
    }

    func windowDidChangeScreen(_ notification: Notification) {
        panel?.handleScreenChange()
    }

    /// Persists a user drag as an offset from the default position (see
    /// `position(_:)`) only during a confirmed user drag. Programmatic
    /// repositions, screen-edge clamping, and AppKit display relocations are
    /// ignored so they never overwrite the user's saved offset.
    func windowDidMove(_ notification: Notification) {
        guard !isPositioning, let panel, panel.consumeUserDragMove(), let visible = visibleFrame() else { return }
        let offset = HUDPanelGeometry.offset(for: panel.frame.origin, size: panel.frame.size, in: visible)
        settings.hudOffsetX = offset.x
        settings.hudOffsetY = offset.y
    }
}

private extension CGSize {
    /// The panel for a pill of this size: whole points plus a few points of clear margin
    /// either side, so rounding in the glass can never shave the end off the capsule.
    var roundedUp: CGSize {
        CGSize(width: width.rounded(.up) + 4, height: height.rounded(.up))
    }
}

/// A plain `NSPanel` that also reports a double-click anywhere in its
/// background — `isMovableByWindowBackground` already handles the drag
/// itself, but AppKit has no built-in "double-click the background" signal
/// to hook into otherwise — and a right-click, for the context menu.
private final class DraggableHUDPanel: NSPanel {
    var onDoubleClick: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var onOrderFront: ((NSRect) -> Void)?
    var isPrimaryMouseButtonDown: () -> Bool = { (NSEvent.pressedMouseButtons & 1) != 0 }
    private var dragGate = HUDDragGate()

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            dragGate.beginDrag()
        case .leftMouseUp:
            dragGate.cancel()
        default:
            break
        }
        super.sendEvent(event)
    }

    override func performDrag(with event: NSEvent) {
        dragGate.beginDrag()
        super.performDrag(with: event)
    }

    override func orderFrontRegardless() {
        onOrderFront?(frame)
        super.orderFrontRegardless()
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    func beginUserDrag() {
        dragGate.beginDrag()
    }

    func cancelUserDrag() {
        dragGate.cancel()
    }

    func handleScreenChange() {
        dragGate.handleScreenChange(isPrimaryMouseButtonDown: isPrimaryMouseButtonDown())
    }

    func consumeUserDragMove() -> Bool {
        dragGate.consumeMove(isPrimaryMouseButtonDown: isPrimaryMouseButtonDown())
    }
}
