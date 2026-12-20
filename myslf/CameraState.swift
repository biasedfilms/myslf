enum CameraStatus: Equatable, Sendable {
    case hidden, starting, live, permissionRequired, awaitingPermission, permissionDenied
    case noCamera, disconnected, interrupted, unavailable
}

enum CameraAuthorization {
    case granted, requestable, denied

    var blockedStatus: CameraStatus? {
        switch self {
        case .granted: nil
        case .requestable: .permissionRequired
        case .denied: .permissionDenied
        }
    }
}

struct CameraDevice: Equatable, Sendable {
    let id: String
    let name: String
}

enum CameraSelection: Equatable {
    case selected(String)
    case disconnected
    case empty

    init(requestedID: String?, availableIDs: [String]) {
        if let requestedID {
            self = availableIDs.contains(requestedID) ? .selected(requestedID) : .disconnected
        } else {
            self = availableIDs.first.map(Self.selected) ?? .empty
        }
    }
}

struct CameraIntent: Sendable {
    var revision = 0
    var visible = false
    var deviceID: String?
    var mirrored = true

    mutating func update(visible: Bool, deviceID: String?, mirrored: Bool) {
        revision += 1
        self.visible = visible
        self.deviceID = deviceID
        self.mirrored = mirrored
    }

    func accepts(_ snapshot: CameraSnapshot) -> Bool {
        revision == snapshot.revision
    }
}

struct CameraSnapshot: Sendable {
    let revision: Int
    let status: CameraStatus
    let devices: [CameraDevice]
    let selectedID: String?
    let canMirror: Bool
}
