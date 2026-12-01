import Foundation
import Observation
import ServiceManagement

/// Registers the app as a login item.
@Observable
final class LaunchAtLogin {
    /// Whether the app opens at login. Setting it registers or unregisters the app.
    var isEnabled: Bool {
        didSet {
            // didSet also runs when we roll back below; skip that no-op.
            guard isEnabled != oldValue else { return }
            do {
                if isEnabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                lastError = nil
            } catch {
                lastError = error
                isEnabled = oldValue
            }
        }
    }

    /// The last registration error, if any.
    private(set) var lastError: (any Error)?

    init() {
        // The user can change this in System Settings, so read the real status at launch.
        isEnabled = SMAppService.mainApp.status == .enabled
    }
}
