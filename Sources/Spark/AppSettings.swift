import AppKit
import Combine
import ServiceManagement

/// User preferences, stored in UserDefaults. Changing one pushes it into the modules that use it.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    // Reminders
    @Published var notificationsEnabled: Bool { didSet { save() } }
    @Published var repeatMinutes: Int { didSet { save() } }
    @Published var snoozeMinutes: Int { didSet { save() } }
    /// Hour used when you name a day but no time ("tomorrow" → 9am).
    @Published var defaultHour: Int { didSet { save() } }
    /// Hold nudges while a calendar event is on; send them when it ends.
    @Published var holdDuringMeetings: Bool { didSet { save() } }
    /// Don't nudge an empty room: wait until you're back at the Mac.
    @Published var waitWhenAway: Bool { didSet { save() } }

    // Sound
    @Published var soundEnabled: Bool { didSet { save() } }
    @Published var volume: Double { didSet { save() } }

    // Appearance
    @Published var themeID: String { didSet { save() } }

    // Feel
    @Published var hapticsEnabled: Bool { didSet { save() } }
    @Published var playfulMotion: Bool { didSet { save() } }
    /// Follows the Mac's Reduce Motion setting until the user flips it in Spark.
    @Published private(set) var reduceMotion: Bool

    func setReduceMotion(_ on: Bool) {
        defaults.set(on, forKey: "reduceMotion")
        reduceMotion = on
    }

    private static var systemReduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var systemObserver: NSObjectProtocol?

    // General
    /// Backed by macOS's login items rather than UserDefaults.
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Spark: could not change login item: \(error)")
            }
        }
    }

    /// The first time Spark runs from /Applications, turn on Open at Login.
    func enableLaunchAtLoginOnFirstInstall() {
        let key = "didSetUpLoginItem"
        guard Bundle.main.bundlePath.hasPrefix("/Applications/"), !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        launchAtLogin = true
    }

    static let repeatOptions = [15, 30, 45, 60, 120]
    static let snoozeOptions = [15, 30, 60, 120, 240]

    private let defaults = UserDefaults.standard

    private init() {
        let store = UserDefaults.standard
        Self.migrateFromOldBundleID(into: store)
        func value<T>(_ key: String, _ fallback: T) -> T { (store.object(forKey: key) as? T) ?? fallback }
        notificationsEnabled = value("notificationsEnabled", true)
        repeatMinutes = value("repeatMinutes", 30)
        snoozeMinutes = value("snoozeMinutes", 60)
        defaultHour = value("defaultHour", 9)
        holdDuringMeetings = value("holdDuringMeetings", true)
        waitWhenAway = value("waitWhenAway", true)
        soundEnabled = value("soundEnabled", true)
        volume = value("volume", 0.6)
        hapticsEnabled = value("hapticsEnabled", true)
        playfulMotion = value("playfulMotion", true)
        reduceMotion = value("reduceMotion", Self.systemReduceMotion)
        // The original coral theme was retired; anyone on it moves to the new default.
        let storedTheme: String = value("themeID", ThemePalette.standard.id)
        themeID = ThemePalette.all.contains { $0.id == storedTheme } ? storedTheme : ThemePalette.standard.id
        apply()
        systemObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                let settings = AppSettings.shared
                if settings.defaults.object(forKey: "reduceMotion") == nil {
                    settings.reduceMotion = Self.systemReduceMotion
                }
            }
        }
    }

    /// Spark used to be `com.local.spark`; carry its preferences over once (but not the
    /// login-item flag, so the new identity registers its own login item).
    private static func migrateFromOldBundleID(into store: UserDefaults) {
        guard !store.bool(forKey: "migratedFromLocalBundle"),
              let old = UserDefaults(suiteName: "com.local.spark") else { return }
        for (key, value) in old.dictionaryRepresentation()
        where key != "didSetUpLoginItem" && store.object(forKey: key) == nil
            && old.persistentDomain(forName: "com.local.spark")?[key] != nil {
            store.set(value, forKey: key)
        }
        store.set(true, forKey: "migratedFromLocalBundle")
    }

    private func save() {
        defaults.set(notificationsEnabled, forKey: "notificationsEnabled")
        defaults.set(repeatMinutes, forKey: "repeatMinutes")
        defaults.set(snoozeMinutes, forKey: "snoozeMinutes")
        defaults.set(defaultHour, forKey: "defaultHour")
        defaults.set(holdDuringMeetings, forKey: "holdDuringMeetings")
        defaults.set(waitWhenAway, forKey: "waitWhenAway")
        defaults.set(soundEnabled, forKey: "soundEnabled")
        defaults.set(volume, forKey: "volume")
        defaults.set(hapticsEnabled, forKey: "hapticsEnabled")
        defaults.set(playfulMotion, forKey: "playfulMotion")
        defaults.set(themeID, forKey: "themeID")
        apply()
    }

    private func apply() {
        TaskParser.defaultHour = defaultHour
        Haptics.enabled = hapticsEnabled
        RewardSounds.enabled = soundEnabled
        RewardSounds.volume = Float(volume)
    }

    nonisolated static func durationLabel(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }

    static func hourLabel(_ hour: Int) -> String {
        var c = DateComponents(); c.hour = hour; c.minute = 0
        let date = Calendar.current.date(from: c) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
