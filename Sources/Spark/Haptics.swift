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

    static func play(_ rhythm: Rhythm) {
        guard enabled else { return }
        for click in rhythm {
            if click.at == 0 {
                fire(click.strength)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + click.at) { fire(click.strength) }
            }
        }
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

/// Runs a control's action the instant the mouse goes down on it, outside SwiftUI's button
/// tracking. A firm trackpad press otherwise puts the button into a tracking loop that freezes
/// animations until release (or even the next click). The press is consumed, so nothing tracks it.
///
/// Also plays a haptic, but only for tap-to-click: a physical press already gives the trackpad's
/// own click, and adding another feels like a double click. Physical presses come with pressure
/// events and taps don't, so the haptic waits a moment and plays only if no pressure was seen.
@MainActor
final class PressActions {
    static let shared = PressActions()

    private struct Target {
        let id: UUID
        let rhythm: Haptics.Rhythm?
        let action: () -> Void
    }

    private var target: Target?
    private var monitor: Any?
    private var lastPressure: TimeInterval = 0
    /// True between a consumed mouse-down and its mouse-up.
    private var consuming = false
    private let decisionDelay: TimeInterval = 0.03

    func arm(id: UUID, rhythm: Haptics.Rhythm?, action: @escaping () -> Void) {
        target = Target(id: id, rhythm: rhythm, action: action)
        installMonitor()
    }

    func disarm(id: UUID) {
        if target?.id == id { target = nil }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .pressure]) { event in
            let type = event.type, time = event.timestamp
            // `stage` only exists on pressure events; reading it on a click throws and drops the click.
            let stage = type == .pressure ? event.stage : 0
            let consume = MainActor.assumeIsolated {
                PressActions.shared.shouldConsume(type: type, stage: stage, timestamp: time)
            }
            return consume ? nil : event
        }
    }

    /// Returns true if the event belongs to a press Spark handled itself.
    private func shouldConsume(type: NSEvent.EventType, stage: Int, timestamp: TimeInterval) -> Bool {
        switch type {
        case .pressure:
            if stage >= 1 { lastPressure = timestamp }
            return consuming                        // no force-click side effects on our press
        case .leftMouseUp:
            defer { consuming = false }
            return consuming
        case .leftMouseDown:
            guard let target else { return false }
            self.target = nil                       // one press, one action
            consuming = true
            target.action()
            if let rhythm = target.rhythm {
                DispatchQueue.main.asyncAfter(deadline: .now() + decisionDelay) {
                    let physicalPress = abs(self.lastPressure - timestamp) < 0.15
                    if !physicalPress { Haptics.play(rhythm) }
                }
            }
            return true
        default:
            return false
        }
    }
}

extension View {
    /// Runs `action` (and `rhythm`, for taps) the instant the mouse goes down on this view.
    func pressAction(id: UUID, rhythm: Haptics.Rhythm? = nil, enabled: Bool = true,
                     perform action: @escaping () -> Void) -> some View {
        onHover { inside in
            if inside && enabled {
                PressActions.shared.arm(id: id, rhythm: rhythm, action: action)
            } else {
                PressActions.shared.disarm(id: id)
            }
        }
        .onDisappear { PressActions.shared.disarm(id: id) }
    }
}
