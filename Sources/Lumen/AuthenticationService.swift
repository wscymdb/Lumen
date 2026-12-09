import LocalAuthentication

@MainActor
final class AuthenticationService {
    private var context: LAContext?

    func authenticate(reason: String) async throws {
        guard context == nil else { throw AuthenticationError.busy }
        let current = LAContext()
        current.localizedCancelTitle = "保持原状"
        var error: NSError?
        guard current.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw error ?? AuthenticationError.unavailable as NSError
        }
        context = current
        // Timeout cancels the system UI; a failed or cancelled evaluation never unlocks.
        let timeout = Task { @MainActor in
            try? await Task.sleep(for: .seconds(120))
            if !Task.isCancelled { current.invalidate() }
        }
        defer {
            timeout.cancel()
            current.invalidate()
            context = nil
        }
        let success = try await current.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        guard success else { throw AuthenticationError.unavailable }
    }

    enum AuthenticationError: LocalizedError {
        case busy, unavailable
        var errorDescription: String? {
            switch self {
            case .busy: return "已有一个身份验证正在进行。"
            case .unavailable: return "系统身份验证不可用，请先为 Mac 设置登录密码。"
            }
        }
    }
}
