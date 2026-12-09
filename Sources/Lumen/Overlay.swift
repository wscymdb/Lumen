import AppKit

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayView: NSView {
    enum Mode { case editing, locked }
    let mode: Mode
    var profile: ScreenProfile
    private let image: NSImage?
    private let displayName: String
    var onSave: (() -> Void)?
    var onCancel: (() -> Void)?
    var onUnlock: ((Bool) -> Void)?
    var onChange: (([RevealRegion]) -> Void)?

    private let toolbar = NSVisualEffectView()
    private var statusLabel: NSTextField?
    private var selected: UUID?
    private var dragOrigin: NSPoint?
    private var originalRect: CGRect = .zero
    private var gesture: Gesture = .create
    private enum Gesture { case create, move, resize(ResizeCorner) }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(frame: CGRect, displayName: String, profile: ScreenProfile, image: NSImage?, mode: Mode) {
        self.mode = mode
        self.profile = profile
        self.image = image
        self.displayName = displayName
        super.init(frame: frame)
        buildToolbar()
        toolbar.isHidden = mode == .locked
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        return super.hitTest(point) ?? self
    }

    private func buildToolbar() {
        toolbar.material = .hudWindow
        toolbar.blendingMode = .withinWindow
        toolbar.state = .active
        toolbar.wantsLayer = true
        toolbar.layer?.cornerRadius = 14
        addSubview(toolbar)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        toolbar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: -12)
        ])

        let label = NSTextField(labelWithString: mode == .editing ? "\(displayName) · 拖动框选" : "Lumen 已锁定")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(label)
        statusLabel = label
        if mode == .editing {
            stack.addArrangedSubview(button("选择整个屏幕", action: #selector(selectEntireScreen)))
            stack.addArrangedSubview(button("删除选区", action: #selector(deleteSelection)))
            stack.addArrangedSubview(button("清空", action: #selector(clearRegions)))
            stack.addArrangedSubview(button("取消", action: #selector(cancelEditing)))
            stack.addArrangedSubview(button("保存全部", action: #selector(saveEditing)))
        } else {
            stack.addArrangedSubview(button("解锁遮罩", action: #selector(unlock)))
            stack.addArrangedSubview(button("解锁后退出", action: #selector(unlockAndQuit)))
        }
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 32, mode == .editing ? 900.0 : 680.0)
        toolbar.frame = CGRect(x: (bounds.width - width) / 2, y: 28, width: width, height: 56)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // AppKit can reuse a backing surface that already contains the opaque mask.
        // Merely skipping the holes while drawing does not remove those old pixels.
        context.clear(bounds)
        context.saveGState()
        // Intersect each region's complement so overlapping holes remain transparent.
        for region in profile.regions {
            context.addRect(bounds)
            context.addRect(region.rect(in: bounds.size))
            context.clip(using: .evenOdd)
        }
        NSColor(hex: profile.backgroundHex).withAlphaComponent(mode == .editing ? 0.58 : 1).setFill()
        bounds.fill()
        if let image {
            drawImage(image, fraction: mode == .editing ? 0.5 : 1)
        }
        context.restoreGState()

        // A nearly clear surface retains a window-server hit area in visible regions.
        // These pixels remain visually 99% transparent; they must not forward input.
        NSColor.black.withAlphaComponent(0.01).setFill()
        for region in profile.regions { region.rect(in: bounds.size).fill() }

        if mode == .editing {
            for region in profile.regions {
                let rect = region.rect(in: bounds.size)
                (region.id == selected ? NSColor.systemMint : .white).setStroke()
                let outline = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
                outline.lineWidth = 2
                outline.stroke()
                if region.id == selected {
                    NSColor.systemMint.setFill()
                    for corner in ResizeCorner.allCases { corner.handle(in: rect).fill() }
                }
            }
            let hint = "拖动新建 · 点击选中后移动 · 拖动四角缩放 · Delete 删除 · Esc 取消"
            hint.draw(at: NSPoint(x: 24, y: bounds.height - 38), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white,
                .backgroundColor: NSColor.black.withAlphaComponent(0.6)
            ])
        }
    }

    private func drawImage(_ image: NSImage, fraction: CGFloat) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        if profile.layout == .tile {
            let size = image.size
            for x in stride(from: 0.0, to: bounds.width, by: max(1, size.width)) {
                for y in stride(from: 0.0, to: bounds.height, by: max(1, size.height)) {
                    image.draw(in: CGRect(origin: NSPoint(x: x, y: y), size: size), from: .zero,
                               operation: .sourceOver, fraction: fraction, respectFlipped: true, hints: nil)
                }
            }
            return
        }
        let scales = (bounds.width / image.size.width, bounds.height / image.size.height)
        let scale = profile.layout == .fill ? max(scales.0, scales.1) : min(scales.0, scales.1)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                              width: size.width, height: size.height), from: .zero,
                   operation: .sourceOver, fraction: fraction, respectFlipped: true, hints: nil)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        guard mode == .editing else { showPrompt(); return }
        let point = convert(event.locationInWindow, from: nil)
        dragOrigin = point
        if let selected, let region = profile.regions.first(where: { $0.id == selected }),
           let corner = ResizeCorner.allCases.first(where: { $0.handle(in: region.rect(in: bounds.size)).contains(point) }) {
            originalRect = region.rect(in: bounds.size)
            gesture = .resize(corner)
        } else if let region = profile.regions.reversed().first(where: { $0.rect(in: bounds.size).contains(point) }) {
            selected = region.id
            originalRect = region.rect(in: bounds.size)
            gesture = .move
        } else {
            guard profile.regions.count < 100 else { dragOrigin = nil; return }
            let region = RevealRegion(rect: CGRect(origin: point, size: .zero), canvas: bounds.size)
            selected = region.id
            profile.regions.append(region)
            originalRect = .zero
            gesture = .create
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard mode == .editing, let origin = dragOrigin, let selected,
              let index = profile.regions.firstIndex(where: { $0.id == selected }) else { return }
        let point = convert(event.locationInWindow, from: nil)
        let delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        let rect: CGRect
        switch gesture {
        case .create:
            rect = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y),
                          width: abs(delta.x), height: abs(delta.y))
        case .move:
            rect = CGRect(x: min(max(0, originalRect.minX + delta.x), bounds.width - originalRect.width),
                          y: min(max(0, originalRect.minY + delta.y), bounds.height - originalRect.height),
                          width: originalRect.width, height: originalRect.height)
        case .resize(let corner):
            rect = corner.resize(originalRect, delta: delta, canvas: bounds.size)
        }
        profile.regions[index] = RevealRegion(id: selected, rect: rect, canvas: bounds.size)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard mode == .editing else { return }
        profile.regions.removeAll { !$0.isValid || $0.rect(in: bounds.size).width < 12 || $0.rect(in: bounds.size).height < 12 }
        dragOrigin = nil
        onChange?(profile.regions)
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) { /* Never forward to the desktop. */ }
    override func rightMouseDown(with event: NSEvent) { if mode == .locked { showPrompt() } }
    override func otherMouseDown(with event: NSEvent) { if mode == .locked { showPrompt() } }
    override func magnify(with event: NSEvent) {}
    override func rotate(with event: NSEvent) {}
    override func swipe(with event: NSEvent) {}

    override func keyDown(with event: NSEvent) {
        if mode == .locked { showPrompt(); return }
        switch event.keyCode {
        case 53: onCancel?()
        case 51, 117: deleteSelection()
        case 36 where event.modifierFlags.contains(.command): onSave?()
        default: break
        }
    }

    func showPrompt(message: String? = nil, busy: Bool = false) {
        toolbar.isHidden = false
        statusLabel?.stringValue = message ?? "Lumen 已锁定 · 验证身份后恢复操作"
        for stack in toolbar.subviews.compactMap({ $0 as? NSStackView }) {
            for button in stack.arrangedSubviews.compactMap({ $0 as? NSButton }) { button.isEnabled = !busy }
        }
    }

    func hideRegions() { profile.regions = []; needsDisplay = true }

    @objc private func deleteSelection() {
        guard let selected else { return }
        profile.regions.removeAll { $0.id == selected }
        self.selected = nil
        onChange?(profile.regions)
        needsDisplay = true
    }
    @objc private func selectEntireScreen() {
        guard mode == .editing else { return }
        let region = RevealRegion.entireScreen
        profile.regions = [region]
        selected = region.id
        dragOrigin = nil
        onChange?(profile.regions)
        needsDisplay = true
    }
    @objc private func clearRegions() {
        profile.regions = []; selected = nil; onChange?([]); needsDisplay = true
    }
    @objc private func saveEditing() { onSave?() }
    @objc private func cancelEditing() { onCancel?() }
    @objc private func unlock() { onUnlock?(false) }
    @objc private func unlockAndQuit() { onUnlock?(true) }
}
