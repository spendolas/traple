import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusBarController = StatusBarController()
        KeyboardMonitor.shared.statusBarController = statusBarController
        // Warm the singleton off the tap callback path so first-detection
        // doesn't block the runloop loading ~4 MB of JSON.
        DispatchQueue.global(qos: .userInitiated).async {
            _ = LanguagePlausibility.shared
        }
        checkAccessibilityPermissions()
        SourceUpdater.shared.start()
    }

    private func checkAccessibilityPermissions() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString: true]
        let trusted = AXIsProcessTrustedWithOptions(options)

        if trusted {
            KeyboardMonitor.shared.start()
        } else {
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
                if AXIsProcessTrusted() {
                    timer.invalidate()
                    KeyboardMonitor.shared.start()
                    self?.statusBarController?.updateStatus(enabled: KeyboardMonitor.shared.isEnabled)
                }
            }
        }
    }
}
