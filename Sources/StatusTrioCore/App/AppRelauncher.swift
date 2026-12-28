import AppKit

@MainActor
enum AppRelauncher {
    /// Detaches a tiny wait-and-reopen script, then terminates the app. The
    /// script waits for this PID to exit so `sleepControl` shutdown cleanup and
    /// the single-instance lock release finish before macOS reopens the bundle.
    static func restart(
        application: NSApplication = .shared,
        bundleURL: URL = Bundle.main.bundleURL,
        processIdentifier: Int32 = ProcessInfo.processInfo.processIdentifier,
        spawn: (URL, [String]) -> Void = { executable, arguments in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    ) {
        let bundlePath = bundleURL.path
        guard !bundlePath.isEmpty else { return }
        let script = """
        while /bin/kill -0 \(processIdentifier) 2>/dev/null; do /bin/sleep 0.1; done
        /usr/bin/open -n "$1"
        """
        spawn(URL(fileURLWithPath: "/bin/bash"), ["-c", script, "status-trio-relauncher", bundlePath])
        application.terminate(nil)
    }
}
