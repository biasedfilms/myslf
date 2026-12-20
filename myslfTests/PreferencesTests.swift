import XCTest

final class PreferencesTests: XCTestCase {
    func testDefaultsAndInvalidStoredValues() throws {
        try withDefaults { defaults in
            defaults.set("invalid ratio", forKey: "aspectRatio")
            defaults.set("false", forKey: "floats")
            defaults.set("false", forKey: "mirrored")
            defaults.set(" ", forKey: "cameraID")
            defaults.set("invalid frame", forKey: "windowFrame")

            let preferences = Preferences(defaults: defaults)
            XCTAssertEqual(preferences.aspectRatio, .portrait)
            XCTAssertTrue(preferences.mirrored)
            XCTAssertTrue(preferences.floats)
            XCTAssertNil(preferences.cameraID)
            XCTAssertNil(preferences.windowFrame)
        }
    }

    func testChangesSurviveReopeningPreferences() throws {
        try withDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            let frame = CGRect(x: -840, y: 120, width: 352, height: 376)
            preferences.aspectRatio = .square
            preferences.mirrored = false
            preferences.floats = false
            preferences.cameraID = "camera-B"
            preferences.windowFrame = frame
            preferences.windowFrame = .zero

            let restored = Preferences(defaults: defaults)
            XCTAssertEqual(restored.aspectRatio, .square)
            XCTAssertFalse(restored.mirrored)
            XCTAssertFalse(restored.floats)
            XCTAssertEqual(restored.cameraID, "camera-B")
            XCTAssertEqual(restored.windowFrame, frame)

            restored.cameraID = nil
            restored.windowFrame = nil
            XCTAssertNil(preferences.cameraID)
            XCTAssertNil(preferences.windowFrame)
        }
    }

    private func withDefaults(_ test: (UserDefaults) -> Void) throws {
        let name = "myslf.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        test(defaults)
    }
}
