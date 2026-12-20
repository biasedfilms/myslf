import Foundation

enum AspectRatio: String, CaseIterable {
    case portrait, square, landscape, widescreen

    var title: String {
        switch self {
        case .portrait: "Portrait (3:4)"
        case .square: "Square (1:1)"
        case .landscape: "Landscape (4:3)"
        case .widescreen: "Widescreen (16:9)"
        }
    }

    var size: CGSize {
        switch self {
        case .portrait: CGSize(width: 3, height: 4)
        case .square: CGSize(width: 1, height: 1)
        case .landscape: CGSize(width: 4, height: 3)
        case .widescreen: CGSize(width: 16, height: 9)
        }
    }
}

struct Preferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var aspectRatio: AspectRatio {
        get { defaults.string(forKey: "aspectRatio").flatMap(AspectRatio.init) ?? .portrait }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "aspectRatio") }
    }

    var mirrored: Bool {
        get { defaults.object(forKey: "mirrored") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "mirrored") }
    }

    var floats: Bool {
        get { defaults.object(forKey: "floats") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "floats") }
    }

    var cameraID: String? {
        get {
            guard let id = defaults.object(forKey: "cameraID") as? String,
                  !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return id
        }
        nonmutating set { defaults.set(newValue, forKey: "cameraID") }
    }

    var windowFrame: CGRect? {
        get {
            guard let value = defaults.string(forKey: "windowFrame") else { return nil }
            let frame = NSRectFromString(value)
            return WindowGeometry.isUsable(frame) ? frame : nil
        }
        nonmutating set {
            guard let newValue else {
                defaults.removeObject(forKey: "windowFrame")
                return
            }
            if WindowGeometry.isUsable(newValue) {
                defaults.set(NSStringFromRect(newValue), forKey: "windowFrame")
            }
        }
    }
}

enum WindowGeometry {
    static let minimumContentSize = CGSize(width: 170, height: 110)

    static func isUsable(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite && frame.size.width > 0 && frame.size.height > 0
            && [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
    }

    static func fittedFrame(
        from proposed: CGRect?, preset: AspectRatio? = nil, titlebar: CGFloat,
        screens: [CGRect], preferredScreen: CGRect
    ) -> CGRect {
        let validFrame = proposed.flatMap { isUsable($0) ? $0 : nil }
        let fittingScreen = validFrame.flatMap { frame in
            screens.filter { $0.intersects(frame) }.max {
                intersectionArea($0, frame) < intersectionArea($1, frame)
            }
        }
        let screen = fittingScreen ?? preferredScreen
        let size: CGSize
        if let validFrame, preset == nil {
            size = CGSize(
                width: min(max(minimumContentSize.width, validFrame.width), screen.width),
                height: min(max(minimumContentSize.height + titlebar, validFrame.height), screen.height)
            )
        } else {
            size = presetSize(preset ?? .portrait, replacing: validFrame, titlebar: titlebar, on: screen)
        }
        let x = fittingScreen == nil ? screen.midX - size.width / 2 : (validFrame?.minX ?? screen.minX)
        let y = fittingScreen == nil ? screen.midY - size.height / 2 : (validFrame?.maxY ?? screen.maxY) - size.height
        return CGRect(
            origin: CGPoint(
                x: min(max(screen.minX, x), screen.maxX - size.width),
                y: min(max(screen.minY, y), screen.maxY - size.height)
            ),
            size: size
        )
    }

    private static func presetSize(
        _ aspect: AspectRatio, replacing frame: CGRect?, titlebar: CGFloat, on screen: CGRect
    ) -> CGSize {
        let ratio = aspect.size.width / aspect.size.height
        let minimumWidth = max(minimumContentSize.width, minimumContentSize.height * ratio)
        let maximumWidth = min(screen.width, max(1, screen.height - titlebar) * ratio)
        let area = frame.map { $0.width * max(1, $0.height - titlebar) } ?? 120_000
        let width = min(max(minimumWidth, (area * ratio).squareRoot()), maximumWidth)
        return CGSize(width: width, height: width / ratio + titlebar)
    }

    private static func intersectionArea(_ first: CGRect, _ second: CGRect) -> CGFloat {
        let overlap = first.intersection(second)
        return overlap.width * overlap.height
    }
}
