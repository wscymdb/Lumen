import SwiftUI

struct SettingsView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 230)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if let display = controller.selectedDisplay {
                        displaySection(display)
                        runningSection
                        authenticationSection
                    } else {
                        ContentUnavailableView("未检测到显示器", systemImage: "display.trianglebadge.exclamationmark")
                    }
                    Text("Lumen 是应用层遮罩，不能替代系统锁屏。App 崩溃或被外部终止时，遮罩可能消失。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(30)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(controller.isBusy)
        .alert("Lumen", isPresented: Binding(
            get: { controller.errorMessage != nil },
            set: { if !$0 { controller.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { controller.errorMessage = nil }
        } message: { Text(controller.errorMessage ?? "") }
        .overlay(alignment: .bottom) {
            if let message = controller.message {
                HStack(spacing: 12) {
                    Image(systemName: "info.circle.fill").foregroundStyle(.mint)
                    Text(message).font(.callout)
                    Button { controller.message = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(20)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.inset.filled")
                    .font(.system(size: 27))
                    .foregroundStyle(.mint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Lumen").font(.title2.weight(.semibold))
                    Text("留一点可见，其余安心").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)

            VStack(alignment: .leading, spacing: 8) {
                Text("显示器").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 8)
                ForEach(controller.displays) { display in
                    Button {
                        controller.selectedDisplayID = display.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "display").font(.title3)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(display.number) · \(display.name)").font(.callout.weight(.medium)).lineLimit(1)
                                let count = controller.configuration.profiles[display.id]?.regions.count ?? 0
                                Text(count == 0 ? "全部遮挡" : "\(count) 个可见区域")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(controller.selectedDisplayID == display.id ? Color.mint.opacity(0.13) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Label("本地运行 · 无屏幕采集", systemImage: "lock.shield")
                Text("开发预览版 0.1\n保留系统强制退出作为故障恢复手段。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.quaternary.opacity(0.3))
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text("为屏幕留一扇窗").font(.system(size: 26, weight: .semibold))
                Text("任务继续运行，只展示你允许看到的部分。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: controller.lock) {
                Label(controller.isBusy ? "请稍候…" : "锁定所有屏幕", systemImage: "lock.fill")
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(controller.displays.isEmpty)
        }
    }

    private func displaySection(_ display: DisplayInfo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(display.name).font(.headline)
                    Text(display.sizeDescription).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("编辑所有屏幕的选区", action: controller.beginEditing)
            }
            ScreenPreview(profile: controller.selectedProfile,
                          image: controller.store.image(named: controller.selectedProfile.imageName),
                          screenSize: display.screen.frame.size)
                .aspectRatio(display.screen.frame.width / display.screen.frame.height, contentMode: .fit)
                .frame(maxHeight: 280)
                .frame(maxWidth: .infinity)
            Text("布局示意 · 可见区域以实际编辑结果为准；锁定后区域内也无法操作。")
                .font(.caption).foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button("选择图片…", action: controller.selectImage)
                if controller.selectedProfile.imageName != nil {
                    Button("使用纯色") { controller.updateProfile { $0.imageName = nil } }
                }
                Spacer()
                ColorPicker("背景", selection: Binding(
                    get: { Color(nsColor: NSColor(hex: controller.selectedProfile.backgroundHex)) },
                    set: { color in controller.updateProfile { $0.backgroundHex = NSColor(color).rgbHex } }
                ), supportsOpacity: false)
                .fixedSize()
            }
            if controller.selectedProfile.imageName != nil {
                Picker("图片布局", selection: Binding(
                    get: { controller.selectedProfile.layout },
                    set: { value in controller.updateProfile { $0.layout = value } }
                )) {
                    ForEach(ImageLayout.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            HStack {
                Text("可见区域固定在屏幕位置，不跟随应用窗口。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("选择整个屏幕") { controller.updateProfile { $0.regions = [.entireScreen] } }
                    .help("将当前显示器设为完整可见区域，替换本屏已有选区")
                Button("清空本屏选区", role: .destructive) { controller.updateProfile { $0.regions = [] } }
                    .disabled(controller.selectedProfile.regions.isEmpty)
            }
        }
        .padding(20)
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    private var runningSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("离开期间", systemImage: "moon.stars").font(.headline)
            Toggle("保持电脑运行，让后台任务继续执行", isOn: Binding(
                get: { controller.configuration.keepRunning }, set: controller.updateRunning
            ))
            Picker("显示器", selection: Binding(
                get: { controller.configuration.sleepPolicy }, set: controller.updateSleepPolicy
            )) {
                ForEach(DisplaySleepPolicy.allCases) { Text($0.title).tag($0) }
            }
            if controller.configuration.sleepPolicy == .delayed {
                Stepper("锁定 \(controller.configuration.delayMinutes) 分钟后允许系统息屏", value: Binding(
                    get: { controller.configuration.delayMinutes }, set: controller.updateDelay
                ), in: 1...240)
                Text("倒计时结束后交给系统息屏策略，不保证立即关屏。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("仅在 Lumen 锁定期间生效。合盖、手动睡眠、低电量或断电仍可能中断任务。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    private var authenticationSection: some View {
        HStack(spacing: 14) {
            Image(systemName: "touchid").font(.system(size: 30)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text("使用 Mac 的系统身份验证").font(.headline)
                Text("验证通过后才能解锁或正常退出。Lumen 不读取你的登录密码。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("测试解锁方式", action: controller.testAuthentication)
        }
        .padding(20)
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct ScreenPreview: View {
    let profile: ScreenProfile
    let image: NSImage?
    let screenSize: CGSize

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [.indigo.opacity(0.5), .teal.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 6) {
                    Image(systemName: "macwindow").font(.largeTitle)
                    Text("下方实时内容").font(.caption)
                }
                .foregroundStyle(.white.opacity(0.9))
                ZStack {
                    Color(nsColor: NSColor(hex: profile.backgroundHex))
                    if let image {
                        if profile.layout == .tile {
                            Image(nsImage: image).resizable(resizingMode: .tile)
                        } else if profile.layout == .fill {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(nsImage: image).resizable().scaledToFit()
                        }
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .mask {
                    Canvas { context, size in
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                        context.blendMode = .destinationOut
                        for region in profile.regions {
                            context.fill(Path(region.rect(in: size)), with: .color(.white))
                        }
                    }
                }
                Canvas { context, size in
                    for region in profile.regions {
                        context.stroke(Path(region.rect(in: size)), with: .color(.mint.opacity(0.8)), lineWidth: 1)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.1)))
        }
    }
}
