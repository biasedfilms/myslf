import XCTest

final class WindowGeometryTests: XCTestCase {
    private let primary = CGRect(x: 0, y: 24, width: 1440, height: 840)
    private let secondary = CGRect(x: -1280, y: -200, width: 1280, height: 800)
    private let titlebar: CGFloat = 24

    func testDefaultPortraitUsesContentDimensions() {
        XCTAssertEqual(fit(nil), CGRect(x: 570, y: 232, width: 300, height: 424))
    }

    func testValidFrameOnNegativeOriginDisplayIsPreserved() {
        let frame = CGRect(x: -1000, y: -180, width: 225, height: 511)
        XCTAssertEqual(fit(frame), frame)
    }

    func testCustomDimensionsSurviveRestoringAfterAnyPreset() {
        let adjustedFrames = [
            CGRect(x: 170, y: 200, width: 920, height: 140),
            CGRect(x: 400, y: 180, width: 180, height: 625)
        ]
        for aspect in AspectRatio.allCases {
            let presetFrame = fit(nil, preset: aspect)
            XCTAssertEqual(
                presetFrame.width / (presetFrame.height - titlebar),
                aspect.size.width / aspect.size.height,
                accuracy: 0.001
            )
        }
        for frame in adjustedFrames {
            XCTAssertEqual(fit(frame), frame)
        }
    }

    func testRemovedDisplayRecoversOntoPreferredDisplay() {
        let frame = CGRect(x: -1000, y: -180, width: 225, height: 324)
        let result = WindowGeometry.fittedFrame(
            from: frame, titlebar: titlebar, screens: [primary], preferredScreen: primary
        )

        XCTAssertTrue(primary.contains(result))
        XCTAssertEqual(result.midX, primary.midX)
        XCTAssertEqual(result.size, frame.size)
    }

    func testPartialOverlapClampsToDisplay() {
        let frame = CGRect(x: -1400, y: 400, width: 300, height: 424)
        let result = fit(frame)

        XCTAssertTrue(secondary.contains(result))
        XCTAssertEqual(result.minX, secondary.minX)
        XCTAssertEqual(result.maxY, secondary.maxY)
    }

    func testAllPresetsFitMinimumDimensionsAndApplyToContent() {
        for aspect in AspectRatio.allCases {
            let frame = fit(CGRect(x: 200, y: 200, width: 12, height: 40), preset: aspect)
            let minimum = WindowGeometry.minimumContentSize

            XCTAssertGreaterThanOrEqual(frame.width, minimum.width)
            XCTAssertGreaterThanOrEqual(frame.height - titlebar, minimum.height - 0.001)
            XCTAssertEqual(
                frame.width / (frame.height - titlebar), aspect.size.width / aspect.size.height, accuracy: 0.001
            )
        }
    }

    func testMinimumWidthAndHeightAreClampedIndependently() {
        XCTAssertEqual(fit(CGRect(x: 200, y: 200, width: 25, height: 300)).size, CGSize(width: 170, height: 300))
        XCTAssertEqual(fit(CGRect(x: 200, y: 200, width: 600, height: 40)).size, CGSize(width: 600, height: 134))
    }

    func testAspectChangeKeepsTopEdgeAndPreviewAreaWhenThereIsRoom() {
        let frame = CGRect(x: 300, y: 200, width: 300, height: 424)
        let result = fit(frame, preset: .widescreen)

        XCTAssertEqual(result.maxY, frame.maxY)
        XCTAssertEqual(result.width * (result.height - titlebar), 120_000, accuracy: 0.001)
    }

    func testOversizedWindowFitsWorkArea() {
        let result = fit(CGRect(x: 100, y: 100, width: 3000, height: 4024))

        XCTAssertTrue(primary.contains(result))
        XCTAssertEqual(result.height, primary.height)
    }

    func testOversizedWidthDoesNotChangeOtherwiseValidHeight() {
        let result = fit(CGRect(x: 100, y: 100, width: 3000, height: 232))
        XCTAssertEqual(result.size, CGSize(width: primary.width, height: 232))
    }

    func testInvalidFramesUseDefault() {
        let invalidFrames = [
            CGRect.zero, CGRect.null, CGRect.infinite,
            CGRect(x: CGFloat.nan, y: 20, width: 300, height: 424),
            CGRect(x: 200, y: 200, width: -300, height: 424)
        ]
        for invalid in invalidFrames {
            XCTAssertEqual(fit(invalid), fit(nil))
        }
    }

    private func fit(_ frame: CGRect?, preset: AspectRatio? = nil) -> CGRect {
        WindowGeometry.fittedFrame(
            from: frame, preset: preset, titlebar: titlebar,
            screens: [primary, secondary], preferredScreen: primary
        )
    }
}
