import Foundation
import ServiceManagement

/// Pure macOS `SMAppService` wrapper for toggling "Launch Kite at Login" cleanly without third-party dependencies.
public enum LaunchAtLoginService {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled:
            return "Enabled — Kite launches automatically when you sign in."
        case .requiresApproval:
            return "Waiting for approval in System Settings → General → Login Items."
        case .notRegistered, .notFound:
            return "Off"
        @unknown default:
            return "Off"
        }
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> Result<Bool, Error> {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return .success(isEnabled)
        } catch {
            return .failure(error)
        }
    }
}
