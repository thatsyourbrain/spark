import AppKit

@main
enum SparkMain {
    @MainActor private static let delegate = AppDelegate()

    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // `Spark --self-test` checks clicks, haptics, sounds and reward logic, then exits.
        if CommandLine.arguments.contains("--self-test") {
            app.delegate = SelfTest.shared
        } else {
            // Quit any other copy first, before this one loads the task list.
            SingleInstance.takeOver()
            app.delegate = delegate
        }
        app.run()
    }
}
