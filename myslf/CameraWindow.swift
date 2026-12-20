import AppKit
import AVFoundation
import QuartzCore

private final class PreviewView: NSView {
    private let preview: AVCaptureVideoPreviewLayer

    init(preview: AVCaptureVideoPreviewLayer) {
        self.preview = preview
        super.init(frame: .zero)
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Live camera preview")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard preview.frame != bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
    }
}

private final class CameraPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CameraWindow: NSObject, NSWindowDelegate {
    enum Action {
        case allowAccess, openSettings, chooseCamera, retry
    }

    var onClose: (() -> Void)?
    var onAction: ((Action) -> Void)?

    private let panel: CameraPanel
    private let preferences: Preferences
    private let preview: PreviewView
    private let message = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private let feedback = NSStackView()
    private var action: Action?
    private var hasPlacedWindow = false

    init(preferences: Preferences, previewLayer: AVCaptureVideoPreviewLayer) {
        self.preferences = preferences
        preview = PreviewView(preview: previewLayer)
        panel = CameraPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 400),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.title = "myslf"
        panel.delegate = self
        panel.contentMinSize = WindowGeometry.minimumContentSize
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .none
        setFloating(preferences.floats)

        let content = NSView()
        panel.contentView = content
        content.addSubview(preview)
        content.addSubview(feedback)
        preview.translatesAutoresizingMaskIntoConstraints = false
        feedback.translatesAutoresizingMaskIntoConstraints = false

        message.alignment = .center
        message.textColor = .secondaryLabelColor
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.target = self
        button.action = #selector(performAction)
        button.bezelStyle = .rounded
        feedback.orientation = .vertical
        feedback.alignment = .centerX
        feedback.spacing = 10
        feedback.addArrangedSubview(message)
        feedback.addArrangedSubview(button)

        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            preview.topAnchor.constraint(equalTo: content.topAnchor),
            preview.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            feedback.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            feedback.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            feedback.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 12),
            feedback.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            message.widthAnchor.constraint(lessThanOrEqualTo: feedback.widthAnchor)
        ])
    }

    func show() {
        if !hasPlacedWindow {
            let frame = preferences.windowFrame
            fit(frame, preset: frame == nil ? preferences.aspectRatio : nil)
            hasPlacedWindow = true
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        saveFrame()
        panel.orderOut(nil)
        render(.hidden)
    }

    func setFloating(_ floats: Bool) {
        panel.level = floats ? .floating : .normal
        panel.collectionBehavior = floats
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]
            : [.managed, .fullScreenNone]
    }

    func refit() {
        guard hasPlacedWindow else { return }
        fit(panel.frame)
        saveFrame()
    }

    func applyAspectPreset(_ aspect: AspectRatio) {
        guard hasPlacedWindow else { return }
        fit(panel.frame, preset: aspect)
        saveFrame()
    }

    func render(_ status: CameraStatus) {
        preview.isHidden = status != .live
        feedback.isHidden = status == .live || status == .hidden

        let detail: (String, String?, Action?) = switch status {
        case .hidden, .live: ("", nil, nil)
        case .starting: ("Starting camera…", nil, nil)
        case .permissionRequired: ("Camera access is required.", "Allow Camera Access", .allowAccess)
        case .awaitingPermission: ("Waiting for camera access…", nil, nil)
        case .permissionDenied: ("Camera access is off.", "Open System Settings", .openSettings)
        case .noCamera: ("No camera connected.", "Try Again", .retry)
        case .disconnected: ("Camera disconnected.", "Choose Camera…", .chooseCamera)
        case .interrupted: ("Camera interrupted.", "Try Again", .retry)
        case .unavailable: ("Camera unavailable.", "Try Again", .retry)
        }
        message.stringValue = detail.0
        button.title = detail.1 ?? ""
        button.isHidden = detail.1 == nil
        action = detail.2
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onClose?()
        return false
    }

    func windowDidMove(_ notification: Notification) {
        if !panel.inLiveResize { saveFrame() }
    }

    func windowDidResize(_ notification: Notification) {
        if !panel.inLiveResize { saveFrame() }
    }

    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }

    private func fit(_ frame: CGRect?, preset: AspectRatio? = nil) {
        let screens = NSScreen.screens
        let preferred = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? screens.first
        guard let preferred else { return }
        let titlebar = panel.frame.height - panel.contentRect(forFrameRect: panel.frame).height
        let fitted = WindowGeometry.fittedFrame(
            from: frame, preset: preset, titlebar: titlebar,
            screens: screens.map(\.visibleFrame), preferredScreen: preferred.visibleFrame
        )
        if panel.frame != fitted { panel.setFrame(fitted, display: true) }
    }

    private func saveFrame() {
        if hasPlacedWindow { preferences.windowFrame = panel.frame }
    }

    @objc private func performAction() {
        if let action { onAction?(action) }
    }
}
