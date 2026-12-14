import Foundation
import ServiceManagement

@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled:
            return "已开启开机自启"
        case .requiresApproval:
            return "请在「系统设置 → 登录项」中批准"
        case .notRegistered:
            return "未开启"
        case .notFound:
            return "仅打包为 .app 放入应用程序后可用"
        @unknown default:
            return "未知状态"
        }
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            return false
        }
    }
}
