import AppKit

struct RevealRegion: Codable, Identifiable, Equatable {
    var id = UUID()
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static var entireScreen: RevealRegion {
        RevealRegion(rect: CGRect(x: 0, y: 0, width: 1, height: 1), canvas: CGSize(width: 1, height: 1))
    }

    init(id: UUID = UUID(), rect: CGRect, canvas: CGSize) {
        self.id = id
        let clipped = rect.standardized.intersection(CGRect(origin: .zero, size: canvas))
        guard canvas.width > 0, canvas.height > 0, !clipped.isNull else {
            x = 0; y = 0; width = 0; height = 0
            return
        }
        x = clipped.minX / canvas.width
        y = clipped.minY / canvas.height
        width = clipped.width / canvas.width
        height = clipped.height / canvas.height
    }

    var isValid: Bool {
        [x, y, width, height].allSatisfy(\.isFinite)
            && x >= 0 && y >= 0 && width > 0 && height > 0
            && x + width <= 1.000001 && y + height <= 1.000001
    }

    func rect(in canvas: CGSize) -> CGRect {
        guard isValid else { return .zero }
        return CGRect(x: x * canvas.width, y: y * canvas.height,
                      width: width * canvas.width, height: height * canvas.height)
    }
}

enum ImageLayout: String, Codable, CaseIterable, Identifiable {
    case fill, fit, tile
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fill: return "等比例填充"
        case .fit: return "等比例适应"
        case .tile: return "平铺"
        }
    }
}

enum ResizeCorner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    private var leading: Bool { self == .topLeft || self == .bottomLeft }
    private var top: Bool { self == .topLeft || self == .topRight }

    func handle(in rect: CGRect) -> CGRect {
        CGRect(x: (leading ? rect.minX : rect.maxX) - 7,
               y: (top ? rect.minY : rect.maxY) - 7, width: 14, height: 14)
    }

    func resize(_ original: CGRect, delta: CGPoint, canvas: CGSize) -> CGRect {
        // Keep the opposite corner anchored; do not flip when dragging across it.
        let minSize: CGFloat = 12
        let left = leading ? min(max(0, original.minX + delta.x), original.maxX - minSize) : original.minX
        let right = leading ? original.maxX : max(min(canvas.width, original.maxX + delta.x), original.minX + minSize)
        let upper = top ? min(max(0, original.minY + delta.y), original.maxY - minSize) : original.minY
        let lower = top ? original.maxY : max(min(canvas.height, original.maxY + delta.y), original.minY + minSize)
        return CGRect(x: left, y: upper, width: right - left, height: lower - upper)
    }
}

enum DisplaySleepPolicy: String, Codable, CaseIterable, Identifiable {
    case system, never, delayed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .never: return "永不自动息屏"
        case .delayed: return "定时后允许系统息屏"
        }
    }
}

struct ScreenProfile: Codable, Equatable {
    var imageName: String?
    var layout: ImageLayout = .fill
    var backgroundHex = "101417"
    var regions: [RevealRegion] = []
    var geometrySignature: String = ""
}

struct AppConfiguration: Codable {
    var version = 1
    var profiles: [String: ScreenProfile] = [:]
    var keepRunning = true
    var sleepPolicy: DisplaySleepPolicy = .system
    var delayMinutes = 5
}

struct DisplayInfo: Identifiable {
    let id: String
    let number: Int
    let name: String
    let screen: NSScreen
    let frame: CGRect
    let signature: String
    var sizeDescription: String {
        "\(Int(screen.frame.width)) × \(Int(screen.frame.height)) pt · \(screen.backingScaleFactor.formatted())×"
    }
}

/// Full display geometry, deliberately excluding the usable frame occupied by Dock/menu bar.
struct DisplayGeometry: Equatable {
    let frame: CGRect
    let signature: String
}

enum DisplayChangePolicy {
    static func requiresCover(previous: [String: DisplayGeometry], current: [String: DisplayGeometry],
                              afterWake: Bool = false) -> Bool {
        afterWake || previous != current
    }
}

/// A completed authentication may only unlock the session which requested it.
struct LockSession {
    private(set) var id: UUID?
    private(set) var authentication: UUID?
    var isLocked: Bool { id != nil }

    mutating func lock() { id = UUID(); authentication = nil }

    mutating func beginAuthentication() -> UUID? {
        guard isLocked, authentication == nil else { return nil }
        let token = UUID()
        authentication = token
        return token
    }

    mutating func finishAuthentication(_ token: UUID, success: Bool) -> Bool {
        guard isLocked, authentication == token else { return false }
        authentication = nil
        if success { id = nil }
        return success
    }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt32(hex, radix: 16) ?? 0x101417
        self.init(srgbRed: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255, alpha: 1)
    }

    var rgbHex: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "101417" }
        return String(format: "%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
    }
}
