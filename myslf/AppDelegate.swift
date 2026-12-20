import AppKit
import AVFoundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let preferences = Preferences()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let cameraMenu = NSMenu()
    private let aspectMenu = NSMenu()
    private var window: CameraWindow?
    private var commands: AsyncStream<CameraCapture.Command>.Continuation?
    private var worker: Task<Void, Never>?
    private var authorizationTask: Task<Void, Never>?
    private var intent = CameraIntent()
    private var snapshot: CameraSnapshot?
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenu()
        let capture = CameraCapture()
        let window = CameraWindow(preferences: preferences, previewLayer: capture.previewLayer)
        self.window = window
        window.onClose = { [weak self] in self?.hideCamera() }
        window.onAction = { [weak self] in self?.perform($0) }

        let (stream, continuation) = AsyncStream<CameraCapture.Command>.makeStream()
        commands = continuation
        worker = Task { [weak self] in
            await capture.run(stream, continuation: continuation) { [weak self] revision in
                guard let self, !terminating else { return false }
                return intent.revision == revision
            } onUpdate: { [weak self] snapshot in
                self?.receive(snapshot)
            }
        }
        showCamera()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !intent.visible { showCamera() }
        return true
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        window?.refit()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let worker else { return .terminateNow }
        guard !terminating else { return .terminateLater }
        terminating = true
        authorizationTask?.cancel()
        window?.hide()
        commands?.yield(.quit)
        Task {
            await worker.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === self.menu { updateMenu() }
    }

    private func configureMenu() {
        menu.delegate = self
        menu.autoenablesItems = false
        cameraMenu.autoenablesItems = false
        aspectMenu.autoenablesItems = false
        statusItem.button?.image = NSImage(systemSymbolName: "video", accessibilityDescription: "myslf")
        statusItem.button?.setAccessibilityLabel("myslf")
        statusItem.button?.toolTip = "myslf"
        updateMenu()
        statusItem.menu = menu
    }

    private func updateMenu() {
        menu.removeAllItems()
        menu.addItem(command(intent.visible ? "Hide Camera" : "Show Camera", #selector(toggleCamera)))
        menu.addItem(.separator())

        let devices = snapshot?.devices ?? []
        cameraMenu.removeAllItems()
        if devices.isEmpty {
            let empty = NSMenuItem(title: "No Cameras Available", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            cameraMenu.addItem(empty)
        }
        for device in devices {
            let title = device.name.count > 52 ? String(device.name.prefix(51)) + "…" : device.name
            let item = command(title, #selector(selectCamera(_:)))
            item.toolTip = device.name
            item.representedObject = device.id
            item.state = device.id == (preferences.cameraID ?? snapshot?.selectedID) ? .on : .off
            cameraMenu.addItem(item)
        }
        let camera = NSMenuItem(title: "Camera", action: nil, keyEquivalent: "")
        camera.submenu = cameraMenu
        menu.addItem(camera)

        aspectMenu.removeAllItems()
        for aspect in AspectRatio.allCases {
            let item = command(aspect.title, #selector(selectAspect(_:)))
            item.representedObject = aspect.rawValue
            aspectMenu.addItem(item)
        }
        let aspect = NSMenuItem(title: "Aspect Ratio", action: nil, keyEquivalent: "")
        aspect.submenu = aspectMenu
        menu.addItem(aspect)

        let mirror = command("Mirror", #selector(toggleMirror))
        mirror.state = preferences.mirrored ? .on : .off
        mirror.isEnabled = intent.visible && snapshot?.canMirror == true
        menu.addItem(mirror)

        let floating = command("Always on Top", #selector(toggleFloating))
        floating.state = preferences.floats ? .on : .off
        menu.addItem(floating)

        if intent.visible, let status = snapshot?.status, [.unavailable, .interrupted].contains(status) {
            menu.addItem(command("Retry Camera", #selector(retryCamera)))
        }

        menu.addItem(.separator())
        let quit = command("Quit myslf", #selector(NSApplication.terminate(_:)))
        quit.target = NSApp
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func command(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    private func showCamera() {
        guard !terminating else { return }
        window?.render(.starting)
        window?.show()
        submit(visible: true)
        requestAccessIfNeeded()
    }

    private func hideCamera() {
        window?.hide()
        submit(visible: false)
    }

    private func submit(visible: Bool, retry: Bool = false) {
        guard !terminating else { return }
        intent.update(visible: visible, deviceID: preferences.cameraID, mirrored: preferences.mirrored)
        commands?.yield(.apply(intent, retry: retry))
    }

    private func requestAccessIfNeeded() {
        guard authorizationTask == nil,
              AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined else { return }
        window?.render(.awaitingPermission)
        authorizationTask = Task { [weak self] in
            guard self?.intent.visible == true, !Task.isCancelled else {
                self?.authorizationTask = nil
                return
            }
            _ = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, !Task.isCancelled else { return }
            authorizationTask = nil
            if intent.visible { submit(visible: true) }
        }
    }

    private func receive(_ update: CameraSnapshot) {
        guard !terminating, intent.accepts(update) else { return }
        snapshot = update
        if intent.visible {
            window?.render(update.status == .permissionRequired && authorizationTask != nil ? .awaitingPermission : update.status)
        }
    }

    private func perform(_ action: CameraWindow.Action) {
        switch action {
        case .allowAccess:
            showCamera()
        case .openSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                let opened = NSWorkspace.shared.open(url)
                if !opened { retryCamera() }
            }
        case .chooseCamera:
            statusItem.button?.performClick(nil)
        case .retry:
            retryCamera()
        }
    }

    @objc private func toggleCamera() {
        if intent.visible { hideCamera() } else { showCamera() }
    }

    @objc private func selectCamera(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, id != preferences.cameraID else { return }
        preferences.cameraID = id
        if intent.visible, snapshot?.status != .live || snapshot?.selectedID != id {
            window?.render(.starting)
        }
        submit(visible: intent.visible)
    }

    @objc private func selectAspect(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let aspect = AspectRatio(rawValue: value) else { return }
        preferences.aspectRatio = aspect
        window?.applyAspectPreset(aspect)
    }

    @objc private func toggleMirror() {
        preferences.mirrored.toggle()
        submit(visible: intent.visible)
    }

    @objc private func toggleFloating() {
        preferences.floats.toggle()
        window?.setFloating(preferences.floats)
    }

    @objc private func retryCamera() {
        window?.render(.starting)
        submit(visible: intent.visible, retry: true)
        requestAccessIfNeeded()
    }
}
