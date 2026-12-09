import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppController: NSObject, ObservableObject {
    @Published private(set) var configuration = AppConfiguration()
    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var session = LockSession()
    @Published private(set) var isEditing = false
    @Published private(set) var isBusy = false
    @Published var selectedDisplayID: String?
    @Published var message: String?
    @Published var errorMessage: String?

    let store = ProfileStore()
    private let authentication = AuthenticationService()
    private let power = PowerManager()
    private var settingsWindow: NSWindow?
    private var overlays: [OverlayWindow] = []
    private var draftProfiles: [String: ScreenProfile] = [:]
    private var originalPresentation: NSApplication.PresentationOptions?
    private var statusItem: NSStatusItem?
    private var observers: [NSObjectProtocol] = []

    var isLocked: Bool { session.isLocked }
    var selectedDisplay: DisplayInfo? { displays.first { $0.id == selectedDisplayID } }
    var selectedProfile: ScreenProfile {
        selectedDisplayID.flatMap { configuration.profiles[$0] } ?? ScreenProfile()
    }

    func start() {
        do { configuration = try store.load() } catch { errorMessage = error.localizedDescription }
        refreshDisplays()
        setupMenu()
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.screenConfigurationChanged() } })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.screenConfigurationChanged(afterWake: true) } })
        showSettings()
    }

    private func refreshDisplays() {
        var seen = Set<String>()
        displays = NSScreen.screens.enumerated().compactMap { index, screen in
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            // Mirrored physical displays are not independent workspaces.
            let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
            let baseID = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "display-\(displayID)"
            guard seen.insert(baseID).inserted else { return nil }
            let signature = "\(Int(screen.frame.width))x\(Int(screen.frame.height))@\(screen.backingScaleFactor)-\(CGDisplayRotation(displayID))"
            return DisplayInfo(id: baseID, number: index + 1, name: screen.localizedName,
                               screen: screen, frame: screen.frame, signature: signature)
        }
        for display in displays {
            var profile = configuration.profiles[display.id] ?? ScreenProfile()
            if profile.geometrySignature != display.signature {
                profile.regions = []
                profile.geometrySignature = display.signature
            }
            configuration.profiles[display.id] = profile
        }
        if !displays.contains(where: { $0.id == selectedDisplayID }) { selectedDisplayID = displays.first?.id }
    }

    private var displayGeometry: [String: DisplayGeometry] {
        Dictionary(uniqueKeysWithValues: displays.map {
            ($0.id, DisplayGeometry(frame: $0.frame, signature: $0.signature))
        })
    }

    private func screenConfigurationChanged(afterWake: Bool = false) {
        let wasEditing = isEditing
        let previous = displayGeometry
        refreshDisplays()
        // Hiding Dock/menu bar can notify without changing actual display geometry.
        // Such notifications must not cancel editing or erase the locked reveal regions.
        guard DisplayChangePolicy.requiresCover(previous: previous, current: displayGeometry,
                                                afterWake: afterWake) else { return }
        if wasEditing {
            cancelEditing()
            message = "显示器配置发生变化，已取消本次编辑。请重新确认选区。"
        } else if isLocked {
            // Keep old windows until replacement windows are ordered, and remove all holes.
            for window in overlays { (window.contentView as? OverlayView)?.hideRegions() }
            var covered = configuration.profiles
            for id in covered.keys { covered[id]?.regions = [] }
            replaceOverlays(mode: .locked, profiles: covered)
            for window in overlays {
                (window.contentView as? OverlayView)?.showPrompt(message: "屏幕发生变化 · 解锁后重新确认选区")
            }
        }
    }

    func updateProfile(_ change: (inout ScreenProfile) -> Void) {
        guard !isLocked, !isEditing, !isBusy, let id = selectedDisplayID else { return }
        var profile = configuration.profiles[id] ?? ScreenProfile()
        change(&profile)
        configuration.profiles[id] = profile
        persist()
    }

    func updateRunning(_ value: Bool) {
        guard !isLocked, !isBusy else { return }
        configuration.keepRunning = value
        persist()
    }

    func updateSleepPolicy(_ value: DisplaySleepPolicy) {
        guard !isLocked, !isBusy else { return }
        configuration.sleepPolicy = value
        persist()
    }

    func updateDelay(_ minutes: Int) {
        guard !isLocked, !isBusy else { return }
        configuration.delayMinutes = min(240, max(1, minutes))
        persist()
    }

    func selectImage() {
        guard !isLocked, !isEditing, !isBusy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "用作遮罩"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isBusy = true
        let directory = store.directory
        // A separate store confines decoding/cache mutations to the background task.
        Task {
            do {
                let name = try await Task.detached(priority: .userInitiated) {
                    try ProfileStore(directory: directory).importImage(url)
                }.value
                isBusy = false
                updateProfile { $0.imageName = name }
            } catch {
                isBusy = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func showSettings() {
        if isLocked { requestUnlock(); return }
        guard !isEditing else { return }
        if settingsWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1020, height: 720),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Lumen"
            window.minSize = CGSize(width: 900, height: 650)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.contentView = NSHostingView(rootView: SettingsView(controller: self))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func beginEditing() {
        guard !isLocked, !isEditing, !isBusy, !displays.isEmpty else { return }
        draftProfiles = configuration.profiles
        isEditing = true
        settingsWindow?.orderOut(nil)
        replaceOverlays(mode: .editing, profiles: draftProfiles)
    }

    func saveEditing() {
        guard isEditing else { return }
        configuration.profiles = draftProfiles
        persist()
        endEditing()
    }

    func cancelEditing() {
        guard isEditing else { return }
        endEditing()
    }

    private func endEditing() {
        closeOverlays()
        isEditing = false
        draftProfiles = [:]
        showSettings()
    }

    func testAuthentication() {
        guard !isLocked, !isBusy, !isEditing else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await authentication.authenticate(reason: "测试 Lumen 的解锁方式")
                message = "身份验证成功，可以使用系统密码或可用的 Touch ID 解锁。"
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func lock() {
        guard !isLocked, !isEditing, !isBusy, !displays.isEmpty else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await authentication.authenticate(reason: "确认你能解锁 Lumen，随后锁定所有屏幕")
                // Screens may have changed while the system authentication UI was open.
                refreshDisplays()
                guard !displays.isEmpty else { return }
                try power.start(configuration: configuration)
                originalPresentation = NSApp.presentationOptions
                session.lock()
                settingsWindow?.orderOut(nil)
                replaceOverlays(mode: .locked, profiles: configuration.profiles)
                NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]
                persist()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func requestUnlock(quitAfter: Bool = false) {
        guard isLocked, !isBusy, let token = session.beginAuthentication() else { return }
        isBusy = true
        for window in overlays {
            // Keep covering the desktop, but let the system authentication UI be foreground.
            window.level = .floating
            (window.contentView as? OverlayView)?.showPrompt(message: "正在验证身份…", busy: true)
        }
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableHideApplication]
        Task {
            var failure: Error?
            do { try await authentication.authenticate(reason: quitAfter ? "解锁并退出 Lumen" : "解除 Lumen 隐私遮罩") }
            catch { failure = error }
            let unlocked = session.finishAuthentication(token, success: failure == nil)
            isBusy = false
            if unlocked {
                power.stop()
                NSApp.presentationOptions = originalPresentation ?? []
                originalPresentation = nil
                closeOverlays()
                if quitAfter { NSApp.terminate(nil) } else { showSettings() }
            } else if isLocked {
                NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]
                for window in overlays {
                    window.level = .statusBar
                    (window.contentView as? OverlayView)?.showPrompt(message: "未解锁 · 可以重试身份验证")
                    window.orderFrontRegardless()
                }
                overlays.first?.makeKey()
            }
        }
    }

    private func replaceOverlays(mode: OverlayView.Mode, profiles: [String: ScreenProfile]) {
        let old = overlays
        overlays = displays.map { display in
            let profile = profiles[display.id] ?? ScreenProfile()
            let window = OverlayWindow(contentRect: display.screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false, screen: display.screen)
            window.setFrame(display.screen.frame, display: false)
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = session.authentication != nil && mode == .locked ? .floating : .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = false
            window.acceptsMouseMovedEvents = true
            window.isMovable = false
            window.sharingType = .none
            let view = OverlayView(frame: CGRect(origin: .zero, size: display.screen.frame.size),
                                   displayName: "\(display.number) · \(display.name)", profile: profile,
                                   image: store.image(named: profile.imageName), mode: mode)
            view.autoresizingMask = [.width, .height]
            view.onSave = { [weak self] in self?.saveEditing() }
            view.onCancel = { [weak self] in self?.cancelEditing() }
            view.onUnlock = { [weak self] quit in self?.requestUnlock(quitAfter: quit) }
            view.onChange = { [weak self] regions in self?.draftProfiles[display.id]?.regions = regions }
            window.contentView = view
            window.orderFrontRegardless()
            window.makeFirstResponder(view)
            return window
        }
        overlays.first?.makeKey()
        old.forEach { $0.close() }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeOverlays() {
        overlays.forEach { $0.close() }
        overlays = []
    }

    private func persist() {
        do { try store.save(configuration) } catch { errorMessage = "无法保存配置：\(error.localizedDescription)" }
    }

    func prepareToTerminate() -> Bool {
        if isLocked { requestUnlock(quitAfter: true); return false }
        guard !isBusy else { return false }
        if isEditing { cancelEditing() }
        return true
    }

    func cleanup() {
        power.stop()
        if let originalPresentation { NSApp.presentationOptions = originalPresentation }
    }

    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            icon.size = NSSize(width: 20, height: 20)
            icon.isTemplate = false
            statusItem?.button?.image = icon
        } else {
            statusItem?.button?.image = NSImage(systemSymbolName: "rectangle.inset.filled", accessibilityDescription: "Lumen")
        }
        statusItem?.button?.imagePosition = .imageOnly
        statusItem?.button?.imageScaling = .scaleProportionallyDown
        statusItem?.button?.toolTip = "Lumen · 屏幕隐私遮罩"
        statusItem?.button?.setAccessibilityLabel("Lumen")
        let menu = NSMenu()
        for (title, selector, key) in [
            ("打开 Lumen", #selector(openSettings), ","),
            ("编辑可见区域", #selector(editRegions), ""),
            ("锁定所有屏幕", #selector(lockScreens), "l")
        ] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 Lumen", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem?.menu = menu
    }

    @objc private func openSettings() { showSettings() }
    @objc private func editRegions() { if isLocked { requestUnlock() } else { beginEditing() } }
    @objc private func lockScreens() { lock() }
    @objc private func quitApp() { NSApp.terminate(nil) }
}
