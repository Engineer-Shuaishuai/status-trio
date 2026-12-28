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

    /// Detaches a self-contained swap-and-reopen script, then terminates the
    /// current app. Once this PID exits, the script moves the current bundle to
    /// a sibling backup path, moves the verified new bundle into place (rolling
    /// back on failure), removes the staging directory, and launches the new
    /// bundle.
    static func replaceAndRestart(
        currentBundleURL: URL = Bundle.main.bundleURL,
        stagedBundleURL: URL,
        stagingRootURL: URL,
        application: NSApplication = .shared,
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
        let targetPath = currentBundleURL.path
        let stagedPath = stagedBundleURL.path
        let stagingRootPath = stagingRootURL.path
        guard !targetPath.isEmpty, !stagedPath.isEmpty else { return }
        let script = """
        pid="$1"
        target="$2"
        staged="$3"
        staging_root="$4"
        backup="${target}.update-backup.$$"
        while /bin/kill -0 "$pid" 2>/dev/null; do /bin/sleep 0.1; done
        /bin/rm -rf "$backup"
        if /bin/mv "$target" "$backup"; then
            if /bin/mv "$staged" "$target"; then
                /bin/rm -rf "$backup" "$staging_root"
            else
                /bin/mv "$backup" "$target"
                /bin/rm -rf "$staging_root"
            fi
        else
            /bin/rm -rf "$staging_root"
        fi
        /usr/bin/open -n "$target"
        """
        spawn(
            URL(fileURLWithPath: "/bin/bash"),
            [
                "-c",
                script,
                "status-trio-updater",
                String(processIdentifier),
                targetPath,
                stagedPath,
                stagingRootPath,
            ]
        )
        application.terminate(nil)
    }
}
