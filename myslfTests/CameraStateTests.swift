import XCTest

final class CameraStateTests: XCTestCase {
    func testAuthorizationStates() {
        XCTAssertNil(CameraAuthorization.granted.blockedStatus)
        XCTAssertEqual(CameraAuthorization.requestable.blockedStatus, .permissionRequired)
        XCTAssertEqual(CameraAuthorization.denied.blockedStatus, .permissionDenied)
    }

    func testAutomaticSelectionUsesFirstAvailableCamera() {
        XCTAssertEqual(CameraSelection(requestedID: nil, availableIDs: ["built-in", "external"]), .selected("built-in"))
        XCTAssertEqual(CameraSelection(requestedID: nil, availableIDs: ["external"]), .selected("external"))
        XCTAssertEqual(CameraSelection(requestedID: nil, availableIDs: []), .empty)
    }

    func testUnavailableSelectionDoesNotSilentlySwitchAndCanReturn() {
        XCTAssertEqual(CameraSelection(requestedID: "external", availableIDs: ["built-in"]), .disconnected)
        XCTAssertEqual(CameraSelection(requestedID: "external", availableIDs: []), .disconnected)
        XCTAssertEqual(
            CameraSelection(requestedID: "external", availableIDs: ["built-in", "external"]),
            .selected("external")
        )
    }

    func testHideReopenAndSwitchRejectEarlierSnapshots() {
        var intent = CameraIntent()
        intent.update(visible: true, deviceID: "first", mirrored: true)
        let firstPreview = snapshot(intent.revision, status: .live, deviceID: "first")
        XCTAssertTrue(intent.accepts(firstPreview))

        intent.update(visible: false, deviceID: "first", mirrored: true)
        let hidden = snapshot(intent.revision, status: .hidden, deviceID: "first")
        XCTAssertFalse(intent.accepts(firstPreview))
        XCTAssertTrue(intent.accepts(hidden))

        intent.update(visible: true, deviceID: "first", mirrored: true)
        let obsoleteFailure = snapshot(intent.revision, status: .unavailable, deviceID: "first")
        intent.update(visible: true, deviceID: "second", mirrored: false)
        let secondPreview = snapshot(intent.revision, status: .live, deviceID: "second")
        XCTAssertFalse(intent.accepts(hidden))
        XCTAssertFalse(intent.accepts(obsoleteFailure))
        XCTAssertTrue(intent.accepts(secondPreview))
    }

    private func snapshot(_ revision: Int, status: CameraStatus, deviceID: String) -> CameraSnapshot {
        CameraSnapshot(revision: revision, status: status, devices: [], selectedID: deviceID, canMirror: false)
    }
}
