#if DEBUG
    import AppKit
    import SwiftData

    /// The way to regenerate the README's screenshots (`scripts/retake-screenshots.sh`,
    /// `docs/DEVELOPMENT.md`). Launched with `-EchoNodeScreenshots <outputDir>`, the
    /// app builds a fixture instead of its real startup: sample data in an
    /// in-memory store, fake "ready" models and granted permissions, and none of the
    /// shortcut listeners, audio, recovery or model preparation. It then opens each
    /// Settings pane in the app's own window, writes that window's contents to a
    /// PNG with `cacheDisplay` (no Screen Recording permission needed for an
    /// app's own views) and quits.
    ///
    /// It writes to this process's `UserDefaults` domain, so it refuses to run as
    /// the installed app's bundle ID; the script runs a copy under a throwaway ID.
    @MainActor final class ScreenshotRun {
        static let launchArgument = "-EchoNodeScreenshots"
        static let installedAppBundleID = "com.jmpijll.EchoNode"

        let dependencies: AppDependencies
        let outputDirectory: URL
        let scene: Scene?
        let appearance: Appearance
        let permissionStates: PermissionStates

        /// The directory named after the launch flag, if the arguments carry both.
        static func outputDirectory(in arguments: [String]) -> URL? {
            guard let flag = arguments.firstIndex(of: launchArgument), arguments.indices.contains(flag + 1) else { return nil }
            return URL(fileURLWithPath: arguments[flag + 1])
        }

        /// Whether `bundleID` is the installed app, whose defaults a run would erase.
        static func isInstalledApp(bundleID: String?) -> Bool {
            bundleID == nil || bundleID == installedAppBundleID
        }

        /// `nil` unless the launch arguments ask for a screenshot run. Exits when
        /// they do but the process is the installed app's bundle ID.
        static func fromLaunchArguments() -> ScreenshotRun? {
            guard let outputDirectory = outputDirectory(in: CommandLine.arguments) else { return nil }
            guard !isInstalledApp(bundleID: Bundle.main.bundleIdentifier), let bundleID = Bundle.main.bundleIdentifier else {
                fail("Refusing to run \(launchArgument) as \(installedAppBundleID): it would overwrite the real defaults. "
                    + "Use scripts/retake-screenshots.sh, which runs a copy under its own bundle ID.")
            }
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
            Fixture.seedDefaults(UserDefaults.standard)
            Fixture.recordDictationShortcut()
            let container = AppDependencies.makeModelContainer(inMemory: true)
            Fixture.seedStores(container.mainContext)
            // The README's Library numbers stay as they were; the Coach needs a month of history.
            if scene(in: CommandLine.arguments) != nil {
                Fixture.seedMonthOfHistory(container.mainContext)
                Fixture.attachKeptRecordingNames(container.mainContext)
                UserDefaults.standard.set(true, forKey: SettingsStore.Keys.keepRecordings)
            }
            let scene = scene(in: CommandLine.arguments)
            if scene == nil, CommandLine.arguments.contains(sceneArgument) {
                let message = "Unknown \(sceneArgument) value; the scenes are \(Scene.allCases.map(\.rawValue).joined(separator: ", "))."
                try? Data((message + "\n").utf8).write(to: outputDirectory.appending(path: "ERROR.txt"))
                fail(message)
            }
            let permissionStates = PermissionStates(
                microphone: scene?.startsWithoutPermissions == true ? .notDetermined : .granted,
                accessibility: scene?.startsWithoutPermissions == true ? .denied : .granted
            )
            let permissions = PermissionsService { (permissionStates.microphone, permissionStates.accessibility) }
            // A path that never exists, so no enrollment is read and none can be written.
            let enrollment = VoiceEnrollmentStore(
                fileURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/enrollment.f32")
            )
            let dependencies = AppDependencies(
                permissions: permissions, modelContainer: container, voiceEnrollment: enrollment,
                recordings: RecordingFiles(
                    directory: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/Recordings")
                ),
                startsServices: false
            )
            return ScreenshotRun(
                dependencies: dependencies, outputDirectory: outputDirectory, scene: scene,
                appearance: appearance(in: CommandLine.arguments), permissionStates: permissionStates
            )
        }

        private init(
            dependencies: AppDependencies, outputDirectory: URL, scene: Scene?, appearance: Appearance, permissionStates: PermissionStates
        ) {
            self.dependencies = dependencies
            self.outputDirectory = outputDirectory
            self.scene = scene
            self.appearance = appearance
            self.permissionStates = permissionStates
        }

        /// Opens Settings and photographs every pane, then terminates the app.
        func start() {
            Task {
                do {
                    try await run()
                    NSApp.terminate(nil)
                } catch {
                    fail("Screenshot run failed: \(error)")
                }
            }
        }

        private func run() async throws {
            NSApp.appearance = appearance.nsAppearance
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try await pause(1.5)
            if let scene {
                try await run(scene)
                return
            }
            NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil)
            let window = try await settingsWindow()
            // A background launch can lose the activation race; an inactive window
            // draws grey controls and a dimmed sidebar.
            for _ in 0 ..< 30 where !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                try await pause(0.1)
            }
            for tab in SettingsTab.allCases {
                dependencies.selectedSettingsTab = tab
                // The Library fills its stats in off the main actor.
                try await pause(tab == .library ? 2.5 : 1.0)
                scrollDetail(of: window, to: Self.scrollOffsets[tab] ?? 0)
                try await pause(0.3)
                try write(window, as: "settings-\(tab.rawValue).png")
            }
            try await captureMenu()
        }

        /// How far down a pane to scroll before its picture, where the top of the
        /// pane is mostly explanatory text.
        private static let scrollOffsets: [SettingsTab: CGFloat] = [.apps: 190, .dictation: 480]

        func scrollDetail(of window: NSWindow, to offset: CGFloat) {
            guard let scrollView = Self.descendants(of: window.contentView?.superview).compactMap({ $0 as? NSScrollView })
                .first(where: { $0.documentView?.isFlipped == true && $0.frame.width > 400 })
            else { return }
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        static func descendants(of view: NSView?) -> [NSView] {
            guard let view else { return [] }
            return view.subviews + view.subviews.flatMap { descendants(of: $0) }
        }

        /// Opens the menu bar menu the way a click does and photographs its window
        /// while it is open. Opening blocks the main thread in menu tracking, so
        /// the capture is scheduled from the main queue ahead of the click.
        func captureMenu(as name: String = "menu-bar.png") async throws {
            let button = NSApp.windows
                .compactMap { Self.descendants(of: $0.contentView).compactMap { $0 as? NSStatusBarButton }.first }
                .first
            guard let button else { throw CaptureError.noMenuBarItem }
            // Common-modes timers: the main queue is not drained while a menu tracks.
            // The menu is Liquid Glass hosting SwiftUI, which follows the menu bar
            // (dark over a dark wallpaper), not the app, so every view and the glass
            // itself are switched to light first and given a moment to redraw.
            let capture = Timer(timeInterval: 3.0, repeats: false) { [self] _ in
                MainActor.assumeIsolated {
                    do {
                        guard let menu = Self.menuWindow() else { throw CaptureError.noMenuWindow }
                        try write(menu, as: name)
                    } catch {
                        fail("Menu capture failed: \(error)")
                    }
                    NSApp.terminate(nil)
                }
            }
            let lighten = Timer(timeInterval: 1.0, repeats: false) { [appearance] _ in
                MainActor.assumeIsolated {
                    guard appearance == .light, let menu = Self.menuWindow() else { return }
                    menu.appearance = NSAppearance(named: .aqua)
                    menu.contentView?.appearance = NSAppearance(named: .aqua)
                    for view in Self.descendants(of: menu.contentView) {
                        view.appearance = NSAppearance(named: .aqua)
                    }
                    if let glass = menu.contentView as? NSGlassEffectView {
                        glass.style = .regular
                        glass.tintColor = NSColor.white.withAlphaComponent(0.7)
                    }
                    menu.displayIfNeeded()
                }
            }
            RunLoop.main.add(lighten, forMode: .common)
            RunLoop.main.add(capture, forMode: .common)
            button.performClick(nil)
        }

        static func menuWindow() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Menu") }
        }

        func settingsWindow() async throws -> NSWindow {
            for _ in 0 ..< 100 {
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }) {
                    window.makeKeyAndOrderFront(nil)
                    return window
                }
                try await pause(0.1)
            }
            throw CaptureError.noSettingsWindow
        }

        func pause(_ seconds: Double) async throws {
            try await Task.sleep(for: .seconds(seconds))
        }

        /// The window as the compositor draws it: title bar, toolbar and the
        /// sidebar's glass, which `cacheDisplay` and `CALayer.render` leave out.
        func write(_ window: NSWindow, as name: String) throws {
            let includingWindow: UInt32 = 1 << 3
            let ignoreFraming: UInt32 = 1 << 0
            try save(
                compositedImage(of: .null, listOption: includingWindow, windowID: UInt32(window.windowNumber), imageOption: ignoreFraming),
                as: name
            )
        }

        /// `CGWindowListCreateImage` is unavailable to Swift in this SDK, hence
        /// `dlsym`. Asking for only this process's own windows needs no Screen
        /// Recording permission.
        func compositedImage(of rect: CGRect, listOption: UInt32, windowID: UInt32, imageOption: UInt32) throws -> CGImage {
            typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
            guard let symbol = dlsym(rtldDefault, "CGWindowListCreateImage") else { throw CaptureError.noWindowCapture }
            let createImage = unsafeBitCast(symbol, to: CreateImage.self)
            guard let image = createImage(rect, listOption, windowID, imageOption)?.takeRetainedValue() else {
                throw CaptureError.noWindowCapture
            }
            return image
        }

        func save(_ image: CGImage, as name: String) throws {
            guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw CaptureError.noWindowCapture
            }
            try png.write(to: outputDirectory.appending(path: name))
        }

        enum CaptureError: Error {
            case noSettingsWindow
            case noWindowCapture
            case noMenuBarItem
            case noMenuWindow
            case noScrollView
            case noPanel
        }

        /// Reports through stderr and, for the script that launched the app through
        /// `open` (which drops stderr), an `ERROR.txt` beside the images.
        func fail(_ message: String) -> Never {
            try? Data((message + "\n").utf8).write(to: outputDirectory.appending(path: "ERROR.txt"))
            Self.fail(message)
        }

        private static func fail(_ message: String) -> Never {
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(2)
        }
    }
#endif
