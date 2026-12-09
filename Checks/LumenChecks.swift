import AppKit

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

@main
struct LumenChecks {
    @MainActor
    static func main() {
        let checks: [(String, () throws -> Void)] = [
            ("选区裁剪和跨分辨率缩放", checkGeometry),
            ("屏幕外和零尺寸选区拒绝", checkInvalidRegions),
            ("四角缩放、边界和最小尺寸", checkCornerResizing),
            ("验证失败、重入和过期回调", checkAuthentication),
            ("上一轮验证不能解锁新会话", checkSessionIsolation),
            ("配置往返与损坏配置拒绝", checkPersistence),
            ("相同屏幕通知保留选区，实际变化与唤醒保持遮挡", checkDisplayChanges),
            ("重叠选区透明渲染与视图命中", checkRendering)
        ]
        var failures = 0
        for (name, check) in checks {
            do { try check(); print("PASS \(name)") }
            catch { failures += 1; print("FAIL \(name): \(error)") }
        }
        print("\(checks.count - failures)/\(checks.count) checks passed")
        if failures > 0 { exit(1) }
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw CheckFailure(description: message) }
    }

    static func checkGeometry() throws {
        let region = RevealRegion(rect: CGRect(x: -100, y: 100, width: 500, height: 200),
                                  canvas: CGSize(width: 1000, height: 500))
        try expect(region.isValid, "裁剪后选区应有效")
        try expect(region.rect(in: CGSize(width: 2000, height: 1000)) == CGRect(x: 0, y: 200, width: 800, height: 400), "缩放结果不一致")
    }

    static func checkInvalidRegions() throws {
        let outside = RevealRegion(rect: CGRect(x: 2000, y: 0, width: 100, height: 100),
                                   canvas: CGSize(width: 1000, height: 500))
        let zero = RevealRegion(rect: .zero, canvas: .zero)
        try expect(!outside.isValid && !zero.isValid, "无效选区被接受")
        try expect(outside.rect(in: CGSize(width: 1000, height: 500)) == .zero, "无效选区不应展示")
    }

    static func checkCornerResizing() throws {
        let original = CGRect(x: 100, y: 100, width: 200, height: 100)
        let canvas = CGSize(width: 500, height: 400)
        let cases: [(ResizeCorner, CGRect, CGPoint, CGPoint)] = [
            (.topLeft, CGRect(x: 150, y: 140, width: 150, height: 60), CGPoint(x: -1000, y: -1000), CGPoint(x: 1000, y: 1000)),
            (.topRight, CGRect(x: 100, y: 140, width: 250, height: 60), CGPoint(x: 1000, y: -1000), CGPoint(x: -1000, y: 1000)),
            (.bottomLeft, CGRect(x: 150, y: 100, width: 150, height: 140), CGPoint(x: -1000, y: 1000), CGPoint(x: 1000, y: -1000)),
            (.bottomRight, CGRect(x: 100, y: 100, width: 250, height: 140), CGPoint(x: 1000, y: 1000), CGPoint(x: -1000, y: -1000))
        ]
        for (corner, expected, outward, inward) in cases {
            let result = corner.resize(original, delta: CGPoint(x: 50, y: 40), canvas: canvas)
            try expect(result == expected, "\(corner) 缩放方向或固定角错误")
            let expanded = corner.resize(original, delta: outward, canvas: canvas)
            try expect(CGRect(origin: .zero, size: canvas).contains(expanded), "\(corner) 超出屏幕边界")
            let shrunk = corner.resize(original, delta: inward, canvas: canvas)
            try expect(shrunk.width == 12 && shrunk.height == 12, "\(corner) 未遵守最小尺寸")
        }
    }

    static func checkAuthentication() throws {
        var session = LockSession()
        try expect(session.beginAuthentication() == nil, "未锁定时不应验证解锁")
        session.lock()
        guard let old = session.beginAuthentication() else { throw CheckFailure(description: "未创建验证请求") }
        try expect(session.beginAuthentication() == nil, "重复验证请求未被拒绝")
        try expect(!session.finishAuthentication(old, success: false) && session.isLocked, "失败验证不应解除锁定")
        guard let current = session.beginAuthentication() else { throw CheckFailure(description: "无法重试验证") }
        try expect(!session.finishAuthentication(old, success: true) && session.isLocked, "过期请求解除了锁定")
        try expect(session.finishAuthentication(current, success: true) && !session.isLocked, "有效验证无法解锁")
    }

    static func checkSessionIsolation() throws {
        var session = LockSession()
        session.lock()
        guard let old = session.beginAuthentication() else { throw CheckFailure(description: "未创建验证请求") }
        session.lock()
        try expect(!session.finishAuthentication(old, success: true) && session.isLocked, "上一轮回调解锁了新会话")
    }

    static func checkPersistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProfileStore(directory: directory)
        var configuration = AppConfiguration()
        configuration.profiles["test-display"] = ScreenProfile(regions: [
            RevealRegion(rect: CGRect(x: 40, y: 50, width: 200, height: 80), canvas: CGSize(width: 1000, height: 500))
        ])
        try store.save(configuration)
        let loaded = try store.load()
        try expect(loaded.profiles == configuration.profiles, "配置读写不一致")
        var invalid = configuration.profiles["test-display"]!.regions[0]
        invalid.width = 2
        configuration.profiles["test-display"]?.regions = [invalid]
        try store.save(configuration)
        do {
            _ = try store.load()
        } catch ProfileStore.StoreError.invalidConfiguration { return }
        throw CheckFailure(description: "损坏配置未被拒绝")
    }

    @MainActor
    static func checkDisplayChanges() throws {
        let main = DisplayGeometry(frame: CGRect(x: 0, y: 0, width: 1470, height: 956), signature: "1470x956@2.0-0.0")
        let external = DisplayGeometry(frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), signature: "1920x1080@1.0-0.0")
        let before = ["main": main, "external": external]
        // A duplicated notification / menu-bar visibility change leaves full geometry unchanged.
        try expect(!DisplayChangePolicy.requiresCover(previous: before, current: before), "普通通知不应隐藏透明选区")
        try expect(DisplayChangePolicy.requiresCover(previous: before, current: ["main": main]), "拔出显示器应重新遮挡")
        let moved = DisplayGeometry(frame: CGRect(x: 1470, y: 0, width: 1920, height: 1080), signature: external.signature)
        try expect(DisplayChangePolicy.requiresCover(previous: before, current: ["main": main, "external": moved]), "屏幕移动应重新遮挡")
        let scaled = DisplayGeometry(frame: main.frame, signature: "1470x956@1.0-0.0")
        try expect(DisplayChangePolicy.requiresCover(previous: before, current: ["main": scaled, "external": external]), "缩放变化应重新遮挡")
        try expect(DisplayChangePolicy.requiresCover(previous: before, current: before, afterWake: true), "唤醒仍应采用全遮挡策略")
    }

    @MainActor
    static func checkRendering() throws {
        _ = NSApplication.shared
        let size = CGSize(width: 200, height: 100)
        let profile = ScreenProfile(backgroundHex: "FFFFFF", regions: [
            RevealRegion(rect: CGRect(x: 20, y: 20, width: 100, height: 60), canvas: size),
            RevealRegion(rect: CGRect(x: 80, y: 20, width: 100, height: 60), canvas: size)
        ])
        let view = OverlayView(frame: CGRect(origin: .zero, size: size), displayName: "Test",
                               profile: profile, image: nil, mode: .locked)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                           isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw CheckFailure(description: "无法创建渲染上下文")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        // Reproduce redraw over an existing opaque backing surface, not a fresh clear bitmap.
        context.cgContext.setFillColor(NSColor.black.cgColor)
        context.cgContext.fill(CGRect(origin: .zero, size: size))
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        try expect((bitmap.colorAt(x: 5, y: 50)?.alphaComponent ?? 0) > 0.99, "选区外未完全遮挡")
        try expect((bitmap.colorAt(x: 50, y: 50)?.alphaComponent ?? 1) < 0.03, "选区内未透明")
        try expect((bitmap.colorAt(x: 100, y: 50)?.alphaComponent ?? 1) < 0.04, "重叠选区出现遮挡")
        try expect(view.hitTest(NSPoint(x: 100, y: 50)) === view, "透明区域未参与视图命中")
    }
}
