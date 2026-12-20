import AVFoundation
import CoreMedia
import Dispatch
import OSLog

actor CameraCapture {
    enum Command: Sendable {
        case apply(CameraIntent, retry: Bool)
        case devicesChanged
        case session(UUID, SessionEvent)
        case quit
    }

    enum SessionEvent: Sendable {
        case interrupted, interruptionEnded, failed(code: Int)
    }

    private let queue = DispatchSerialQueue(label: "com.mikaelkalesaran.myslf.capture", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let session: AVCaptureSession
    // AppKit owns the layer's appearance and layout. The capture executor uses
    // its identity to wire a video connection; it never mutates layer properties.
    nonisolated(unsafe) private let preview: AVCaptureVideoPreviewLayer
    private lazy var discovery = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
        mediaType: .video,
        position: .unspecified
    )
    private let log = Logger(subsystem: "com.mikaelkalesaran.myslf", category: "Camera")
    private var intent = CameraIntent()
    private var input: AVCaptureDeviceInput?
    private var connection: AVCaptureConnection?
    private var automaticID: String?
    private var attempt: UUID?
    private var observations: [NSObjectProtocol] = []
    private var interrupted = false
    private var failed = false

    init() {
        let session = AVCaptureSession()
        self.session = session
        preview = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
    }

    @MainActor
    var previewLayer: AVCaptureVideoPreviewLayer { preview }

    func run(
        _ commands: AsyncStream<Command>,
        continuation: AsyncStream<Command>.Continuation,
        isCurrent: @MainActor @Sendable (Int) -> Bool,
        onUpdate: @MainActor @Sendable (CameraSnapshot) -> Void
    ) async {
        let center = NotificationCenter.default
        let deviceObservers = [
            AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification
        ].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { notification in
                guard (notification.object as? AVCaptureDevice)?.hasMediaType(.video) == true else { return }
                continuation.yield(.devicesChanged)
            }
        }
        defer {
            deviceObservers.forEach(center.removeObserver)
            stop()
            continuation.finish()
        }

        for await command in commands {
            switch command {
            case let .apply(newIntent, retry):
                if newIntent.visible {
                    guard await isCurrent(newIntent.revision) else { continue }
                }
                if !newIntent.visible || retry { stop() }
                if !newIntent.visible || retry || intent.deviceID != newIntent.deviceID { failed = false }
                intent = newIntent
            case .devicesChanged:
                break
            case let .session(id, event):
                guard id == attempt else { continue }
                handle(event)
            case .quit:
                return
            }

            if intent.visible {
                guard await isCurrent(intent.revision) else { continue }
            }
            let snapshot = reconcile(continuation)
            await onUpdate(snapshot)
        }
    }

    private func reconcile(_ continuation: AsyncStream<Command>.Continuation) -> CameraSnapshot {
        let devices = discovery.devices.filter(\.isConnected).sorted { first, second in
            let firstBuiltIn = first.deviceType == .builtInWideAngleCamera
            let secondBuiltIn = second.deviceType == .builtInWideAngleCamera
            if firstBuiltIn != secondBuiltIn { return firstBuiltIn }
            let order = first.localizedName.localizedStandardCompare(second.localizedName)
            return order == .orderedSame ? first.uniqueID < second.uniqueID : order == .orderedAscending
        }
        let choices = devices.map { CameraDevice(id: $0.uniqueID, name: $0.localizedName) }
        let selection = CameraSelection(
            requestedID: intent.deviceID ?? automaticID, availableIDs: choices.map(\.id)
        )
        let selectedID: String? = if case let .selected(id) = selection { id } else { nil }

        func snapshot(_ status: CameraStatus) -> CameraSnapshot {
            CameraSnapshot(
                revision: intent.revision, status: status, devices: choices, selectedID: selectedID,
                canMirror: status == .live && connection?.isVideoMirroringSupported == true
            )
        }

        guard intent.visible else { return snapshot(.hidden) }

        let authorization: CameraAuthorization = switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .granted
        case .notDetermined: .requestable
        default: .denied
        }
        if let blocked = authorization.blockedStatus {
            stop()
            return snapshot(blocked)
        }

        guard let device = devices.first(where: { $0.uniqueID == selectedID }) else {
            stop()
            failed = false
            return snapshot(selection == .disconnected ? .disconnected : .noCamera)
        }
        if device.isSuspended {
            stop()
            return snapshot(.unavailable)
        }
        if failed { return snapshot(.unavailable) }

        if input?.device.uniqueID != device.uniqueID {
            stop()
            do {
                try configure(device)
                limitPreviewFrameRate(for: device)
            } catch {
                log.error("Could not configure camera: \(String(describing: type(of: error)), privacy: .public)")
                stop()
                failed = true
                return snapshot(.unavailable)
            }
            observeSession(continuation)
        }
        if interrupted { return snapshot(.interrupted) }

        if let connection, connection.isVideoMirroringSupported {
            if connection.automaticallyAdjustsVideoMirroring {
                connection.automaticallyAdjustsVideoMirroring = false
            }
            if connection.isVideoMirrored != intent.mirrored {
                connection.isVideoMirrored = intent.mirrored
            }
        }
        if !session.isRunning { session.startRunning() }
        if session.isRunning {
            if intent.deviceID == nil { automaticID = device.uniqueID }
            return snapshot(.live)
        }

        return snapshot(.unavailable)
    }

    private enum ConfigurationError: Error { case input, preview }

    private func configure(_ device: AVCaptureDevice) throws {
        let newInput = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(newInput) else { throw ConfigurationError.input }
        session.addInputWithNoConnections(newInput)
        input = newInput

        if let preset = [AVCaptureSession.Preset.hd1280x720, .medium, .high]
            .first(where: session.canSetSessionPreset) {
            session.sessionPreset = preset
        }
        guard let port = newInput.ports.first(where: { $0.mediaType == .video }) else {
            throw ConfigurationError.preview
        }
        let newConnection = AVCaptureConnection(inputPort: port, videoPreviewLayer: preview)
        guard session.canAddConnection(newConnection) else { throw ConfigurationError.preview }
        session.addConnection(newConnection)
        connection = newConnection
    }

    private func limitPreviewFrameRate(for device: AVCaptureDevice) {
        guard let connection, connection.isVideoMinFrameDurationSupported,
              device.activeFormat.videoSupportedFrameRateRanges.contains(where: {
                  $0.minFrameRate <= 30 && $0.maxFrameRate >= 30
              }) else { return }
        connection.videoMinFrameDuration = CMTime(value: 1, timescale: 30)
    }

    private func observeSession(_ continuation: AsyncStream<Command>.Continuation) {
        let center = NotificationCenter.default
        let id = UUID()
        attempt = id
        observations = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) {
                let error = $0.userInfo?[AVCaptureSessionErrorKey] as? AVError
                continuation.yield(.session(id, .failed(code: error?.errorCode ?? 0)))
            },
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { _ in
                continuation.yield(.session(id, .interrupted))
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { _ in
                continuation.yield(.session(id, .interruptionEnded))
            }
        ]
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case .interrupted:
            interrupted = true
        case .interruptionEnded:
            interrupted = false
        case let .failed(code):
            log.error("Capture session reported AVFoundation error \(code, privacy: .public)")
            stop()
            failed = true
        }
    }

    private func stop() {
        observations.forEach(NotificationCenter.default.removeObserver)
        observations.removeAll()
        attempt = nil
        interrupted = false
        if let input {
            session.stopRunning()
            session.beginConfiguration()
            session.removeInput(input)
            session.commitConfiguration()
            self.input = nil
        }
        connection = nil
    }
}
