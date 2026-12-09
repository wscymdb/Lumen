import Foundation
import IOKit.pwr_mgt

@MainActor
final class PowerManager {
    private var systemAssertion: IOPMAssertionID?
    private var displayAssertion: IOPMAssertionID?
    private var delayTask: Task<Void, Never>?

    func start(configuration: AppConfiguration) throws {
        stop()
        do {
            if configuration.keepRunning {
                systemAssertion = try assertion(type: kIOPMAssertionTypePreventUserIdleSystemSleep,
                                                reason: "Lumen 正在保持后台任务运行")
            }
            if configuration.sleepPolicy != .system {
                displayAssertion = try assertion(type: kIOPMAssertionTypePreventUserIdleDisplaySleep,
                                                 reason: "Lumen 遮罩显示策略")
            }
            if configuration.sleepPolicy == .delayed {
                let seconds = configuration.delayMinutes * 60
                delayTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    self?.releaseDisplay()
                }
            }
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        delayTask?.cancel()
        delayTask = nil
        releaseDisplay()
        if let id = systemAssertion { IOPMAssertionRelease(id) }
        systemAssertion = nil
    }

    private func releaseDisplay() {
        if let id = displayAssertion { IOPMAssertionRelease(id) }
        displayAssertion = nil
    }

    private func assertion(type: String, reason: String) throws -> IOPMAssertionID {
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        guard result == kIOReturnSuccess else {
            throw NSError(domain: "Lumen.Power", code: Int(result), userInfo: [
                NSLocalizedDescriptionKey: "无法设置电源策略（\(result)），未进入锁定。"
            ])
        }
        return id
    }
}
