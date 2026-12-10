#if os(macOS)
import AppKit
import IOKit.ps
import Network
import os

/// Watches Low Power Mode, thermal state, power source, network, display sleep and system sleep.
///
/// Create one at launch and keep it for the app's lifetime; it doesn't remove its observers.
final class MacPollConditionsProvider: PollConditionsProvider {
    private(set) var current = PollConditions() {
        didSet {
            guard current != oldValue else { return }
            Logger.Network.polling.debug("Conditions changed: \(String(describing: self.current), privacy: .public)")
            continuation.yield(current)
        }
    }

    let changes: AsyncStream<PollConditions>
    private let continuation: AsyncStream<PollConditions>.Continuation
    private let pathMonitor = NWPathMonitor()
    private var observers: [NSObjectProtocol] = []

    init() {
        (changes, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))

        var conditions = PollConditions()
        conditions.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        conditions.thermal = ProcessInfo.processInfo.thermalState
        conditions.onBattery = Self.isOnBattery()
        current = conditions

        observeProcessInfo()
        observeWorkspace()
        observePowerSource()
        observeNetwork()
    }

    // MARK: - Observers

    private func observeProcessInfo() {
        let center = NotificationCenter.default
        observe(center, Notification.Name.NSProcessInfoPowerStateDidChange) {
            $0.current.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        observe(center, ProcessInfo.thermalStateDidChangeNotification) {
            $0.current.thermal = ProcessInfo.processInfo.thermalState
        }
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        observe(center, NSWorkspace.willSleepNotification) { $0.current.asleep = true }
        observe(center, NSWorkspace.didWakeNotification) { $0.current.asleep = false }
        observe(center, NSWorkspace.screensDidSleepNotification) { $0.current.userIdle = true }
        observe(center, NSWorkspace.screensDidWakeNotification) { $0.current.userIdle = false }
        observe(center, NSWorkspace.sessionDidResignActiveNotification) { $0.current.userIdle = true }
        observe(center, NSWorkspace.sessionDidBecomeActiveNotification) { $0.current.userIdle = false }
    }

    /// Adds an observer that runs `update` on the main queue.
    private func observe(_ center: NotificationCenter, _ name: Notification.Name, update: @escaping (MacPollConditionsProvider) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                update(self)
            }
        }
        observers.append(token)
    }

    private func observePowerSource() {
        // IOKit takes a C callback, so pass self as an unretained context pointer.
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let provider = Unmanaged<MacPollConditionsProvider>.fromOpaque(context).takeUnretainedValue()
                provider.current.onBattery = MacPollConditionsProvider.isOnBattery()
            }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else { return }
        // The main run loop, so the callback runs on the main actor.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    private func observeNetwork() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                self?.current.offline = path.status != .satisfied
                self?.current.constrained = path.isExpensive || path.isConstrained
            }
        }
        pathMonitor.start(queue: .main)
    }

    private static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }
}
#endif
