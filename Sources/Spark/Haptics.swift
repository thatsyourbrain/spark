import AppKit
import IOKit
import SwiftUI

/// Trackpad haptics, used sparingly: only Start and Done buzz.
///
/// macOS's public haptics API has three fixed, gentle patterns and no strength control,
/// so Spark drives the Force Touch actuator directly through the private
/// MultitouchSupport framework (the same approach as tools like HapticKey).
/// If that isn't available, it falls back to the public patterns.
enum Haptics {
    static var enabled = true

    enum Strength {
        case strong, medium, light, faint

        /// Actuation waveform IDs: higher is stronger.
        var actuationID: Int32 {
            switch self {
            case .strong: 6
            case .medium: 4
            case .light: 3
            case .faint: 1
            }
        }

        var fallback: NSHapticFeedbackManager.FeedbackPattern {
            switch self {
            case .strong: .levelChange
            case .medium: .generic
            case .light, .faint: .alignment
            }
        }
    }

    /// One click in a rhythm: how hard, and when (seconds from the start).
    struct Click {
        let strength: Strength
        let at: TimeInterval
    }

    typealias Rhythm = [Click]

    /// A scroll wheel given a flick: "CLICK Click click click…", each click softer
    /// and a little further apart as it spins down.
    static let start: Rhythm = [
        Click(strength: .strong, at: 0.00),
        Click(strength: .strong, at: 0.06),
        Click(strength: .medium, at: 0.13),
        Click(strength: .medium, at: 0.21),
        Click(strength: .light, at: 0.31),
        Click(strength: .light, at: 0.43),
        Click(strength: .faint, at: 0.58),
        Click(strength: .faint, at: 0.76),
    ]

    /// One firm, decisive click.
    static let done: Rhythm = [Click(strength: .strong, at: 0)]

    /// Surge: a harder, longer spin.
    static let surge: Rhythm = [
        Click(strength: .strong, at: 0.00),
        Click(strength: .strong, at: 0.05),
        Click(strength: .strong, at: 0.10),
        Click(strength: .medium, at: 0.16),
        Click(strength: .medium, at: 0.23),
        Click(strength: .light, at: 0.31),
        Click(strength: .light, at: 0.40),
        Click(strength: .faint, at: 0.51),
        Click(strength: .faint, at: 0.64),
        Click(strength: .faint, at: 0.80),
    ]

    /// Rare: a double knock, a beat, then a long golden spin-down.
    static let rare: Rhythm = [
        Click(strength: .strong, at: 0.00),
        Click(strength: .strong, at: 0.07),
        Click(strength: .strong, at: 0.22),
        Click(strength: .strong, at: 0.27),
        Click(strength: .medium, at: 0.33),
        Click(strength: .medium, at: 0.40),
        Click(strength: .light, at: 0.48),
        Click(strength: .light, at: 0.57),
        Click(strength: .faint, at: 0.68),
        Click(strength: .faint, at: 0.81),
        Click(strength: .faint, at: 0.96),
    ]

    /// Ignited: a small two-beat nudge.
    static let ignited: Rhythm = [Click(strength: .medium, at: 0), Click(strength: .light, at: 0.09)]

    static func start(for tier: RewardTier) -> Rhythm {
        switch tier {
        case .normal: start
        case .surge: surge
        case .rare: rare
        }
    }

    /// How many rhythms have played (read by the self-test).
    private(set) static var playCount = 0

    static func play(_ rhythm: Rhythm) {
        guard enabled, let first = rhythm.first else { return }
        playCount += 1
        for click in rhythm {
            if click.at <= first.at {
                fire(click.strength)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + click.at - first.at) { fire(click.strength) }
            }
        }
    }

    /// Whether the Force Touch actuator could be opened (otherwise the public fallback is used).
    static var actuatorAvailable: Bool { Actuator.shared != nil }

    /// Fires one click and reports whether the strength-controlled actuator accepted it.
    @discardableResult
    static func test(_ strength: Strength) -> Bool {
        Actuator.shared?.actuate(strength.actuationID) == true
    }

    private static func fire(_ strength: Strength) {
        if Actuator.shared?.actuate(strength.actuationID) == true { return }
        NSHapticFeedbackManager.defaultPerformer.perform(strength.fallback, performanceTime: .now)
    }
}

/// Thin wrapper around MultitouchSupport's actuator functions, loaded at runtime.
private final class Actuator {
    private typealias CreateFromDeviceID = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Open = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

    static let shared: Actuator? = Actuator()

    private let actuator: CFTypeRef
    private let actuateFn: Actuate

    private init?() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
              let createSym = dlsym(lib, "MTActuatorCreateFromDeviceID"),
              let openSym = dlsym(lib, "MTActuatorOpen"),
              let actuateSym = dlsym(lib, "MTActuatorActuate"),
              let deviceID = Self.trackpadDeviceID()
        else { return nil }

        let create = unsafeBitCast(createSym, to: CreateFromDeviceID.self)
        let open = unsafeBitCast(openSym, to: Open.self)
        guard let ref = create(deviceID)?.takeRetainedValue(), open(ref) == 0 else { return nil }
        actuator = ref
        actuateFn = unsafeBitCast(actuateSym, to: Actuate.self)
    }

    /// Returns false if the actuator rejected the request (caller falls back).
    func actuate(_ id: Int32) -> Bool {
        actuateFn(actuator, id, 0, 0, 0) == 0
    }

    /// The first Force Touch trackpad (built-in or Magic Trackpad) that supports actuation.
    private static func trackpadDeviceID() -> UInt64? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            let supported = IORegistryEntryCreateCFProperty(service, "ActuationSupported" as CFString,
                                                            kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
            guard supported == true,
                  let id = IORegistryEntryCreateCFProperty(service, "Multitouch ID" as CFString,
                                                           kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
            else { continue }
            return id.uint64Value
        }
        return nil
    }
}

/// How a press should feel.
struct PressFeedback {
    enum PhysicalPress {
        /// A physical trackpad click already gives a click: play nothing extra.
        case skip
        /// The physical click stands in for the first beat; play the rest of the rhythm.
        case dropFirst
    }

    var rhythm: Haptics.Rhythm
    var onPhysicalPress: PhysicalPress = .skip
}

/// The parts of an event Spark reads. Only fields that are valid for the event's type are
/// touched: asking a click for `stage` (a pressure-only field) throws and drops the click.
struct PressEventInfo {
    var type: NSEvent.EventType
    var timestamp: TimeInterval
    var windowNumber = 0
    var location = CGPoint.zero
    var stage = 0

    init(type: NSEvent.EventType, timestamp: TimeInterval, windowNumber: Int = 0,
         location: CGPoint = .zero, stage: Int = 0) {
        self.type = type
        self.timestamp = timestamp
        self.windowNumber = windowNumber
        self.location = location
        self.stage = stage
    }

    init(_ event: NSEvent) {
        type = event.type
        timestamp = event.timestamp
        switch event.type {
        case .leftMouseDown, .leftMouseUp:
            windowNumber = event.windowNumber
            location = event.locationInWindow
        case .pressure:
            stage = event.stage
        default:
            break
        }
    }
}

/// Runs a control's action the instant the mouse goes down on it, outside SwiftUI's button
/// tracking. A firm trackpad press otherwise puts a button into a tracking loop that freezes
/// animations until release (or even the next click). The press is consumed, so nothing tracks it.
///
/// A press only counts if the cursor is over the control (hover) *and* the click lands inside the
/// control's current frame in the same window, so a stale hover can never fire the wrong thing.
/// Anything that doesn't match passes straight through to SwiftUI, whose Button runs the same action.
///
/// Haptics: a physical press already makes the trackpad click, and adding another feels like a
/// double click. Physical presses come with pressure events and taps don't, so the haptic waits a
/// moment and adapts if pressure was seen.
@MainActor
final class PressActions {
    static let shared = PressActions()

    struct Target {
        var frame: CGRect = .null
        weak var window: NSWindow?
        var enabled = false
        var action: (() -> PressFeedback?)?
    }

    private(set) var targets: [String: Target] = [:]
    private(set) var hovered: String?
    private var monitor: Any?
    private var lastPressure: TimeInterval = 0
    /// True between a consumed mouse-down and its mouse-up.
    private var consuming = false
    private let decisionDelay: TimeInterval = 0.03

    // MARK: Registration (driven by the `pressAction` modifier)

    func update(_ key: String, enabled: Bool, action: @escaping () -> PressFeedback?) {
        targets[key, default: Target()].enabled = enabled
        targets[key, default: Target()].action = action
        installMonitor()
    }

    func setFrame(_ key: String, _ frame: CGRect) { targets[key, default: Target()].frame = frame }
    func setWindow(_ key: String, _ window: NSWindow?) { targets[key, default: Target()].window = window }

    func hover(_ key: String, inside: Bool) {
        if inside { hovered = key } else if hovered == key { hovered = nil }
    }

    func remove(_ key: String) {
        targets[key] = nil
        if hovered == key { hovered = nil }
    }

    // MARK: Event handling

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .pressure]) { event in
            let info = PressEventInfo(event)
            let consume = MainActor.assumeIsolated { PressActions.shared.shouldConsume(info) }
            return consume ? nil : event
        }
    }

    /// Returns true if the event belongs to a press Spark handled itself.
    func shouldConsume(_ event: PressEventInfo) -> Bool {
        switch event.type {
        case .pressure:
            if event.stage >= 1 { lastPressure = event.timestamp }
            return consuming                        // no force-click side effects on our press
        case .leftMouseUp:
            defer { consuming = false }
            return consuming
        case .leftMouseDown:
            guard let key = hovered, let target = targets[key], target.enabled, let action = target.action,
                  let window = target.window, window.windowNumber == event.windowNumber,
                  let content = window.contentView
            else { return false }
            // SwiftUI's global frames are in the hosting view's (flipped) coordinates.
            let point = content.convert(event.location, from: nil)
            guard target.frame.insetBy(dx: -4, dy: -4).contains(point) else { return false }

            hovered = nil                           // one press, one action
            consuming = true
            let pressedAt = event.timestamp
            if let feedback = action() {
                DispatchQueue.main.asyncAfter(deadline: .now() + decisionDelay) {
                    let physical = abs(self.lastPressure - pressedAt) < 0.15
                    switch (physical, feedback.onPhysicalPress) {
                    case (false, _): Haptics.play(feedback.rhythm)
                    case (true, .dropFirst): Haptics.play(Array(feedback.rhythm.dropFirst()))
                    case (true, .skip): break
                    }
                }
            }
            return true
        default:
            return false
        }
    }
}

/// Reports the NSWindow a SwiftUI view lives in.
private struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class View: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: View, context: Context) {
        view.onWindow = onWindow
        if let window = view.window { onWindow(window) }
    }
}

private struct PressActionModifier: ViewModifier {
    let key: String
    let enabled: Bool
    let action: () -> PressFeedback?

    func body(content: Content) -> some View {
        content
            .background(WindowReader { window in
                MainActor.assumeIsolated { PressActions.shared.setWindow(key, window) }
            })
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                PressActions.shared.setFrame(key, frame)
            }
            .onHover { inside in
                PressActions.shared.update(key, enabled: enabled, action: action)
                PressActions.shared.hover(key, inside: inside)
            }
            .onChange(of: enabled, initial: true) {
                PressActions.shared.update(key, enabled: enabled, action: action)
            }
            .onDisappear { PressActions.shared.remove(key) }
    }
}

extension View {
    /// Runs `action` the instant the mouse goes down on this view; its feedback becomes the haptic.
    /// Keep a Button underneath for keyboard and accessibility: it runs if this doesn't.
    func pressAction(_ key: String, enabled: Bool = true,
                     perform action: @escaping () -> PressFeedback?) -> some View {
        modifier(PressActionModifier(key: key, enabled: enabled, action: action))
    }
}
