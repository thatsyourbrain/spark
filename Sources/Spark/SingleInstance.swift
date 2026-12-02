import AppKit

/// Only one Spark may run at a time. Two copies would each keep their own task list in memory,
/// overwrite each other's saves, and send reminders for tasks the other one already finished.
/// The copy launched last wins, so opening a freshly downloaded Spark replaces the old one.
enum SingleInstance {
    /// Asks every other running Spark to quit and waits (briefly) until they have.
    /// Call before the task list is loaded, so this copy reads the final saved state.
    @MainActor
    static func takeOver(timeout: TimeInterval = 3) {
        let others = otherInstances()
        guard !others.isEmpty else { return }
        NSLog("Spark: another copy is running (pids \(others.map(\.processIdentifier))); asking it to quit")
        others.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(timeout)
        while others.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        // Every change is saved the moment it happens, so a copy that won't quit loses nothing.
        others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
    }

    static func otherInstances() -> [NSRunningApplication] {
        guard let id = Bundle.main.bundleIdentifier else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me && !$0.isTerminated && !isSelfTest($0) }
    }

    /// A `--self-test` run uses a throwaway task list, so it's never a rival.
    private static func isSelfTest(_ app: NSRunningApplication) -> Bool {
        var size = 0
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, app.processIdentifier]
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return false }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return false }
        let bytes = buffer.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self).contains("--self-test")
    }
}
