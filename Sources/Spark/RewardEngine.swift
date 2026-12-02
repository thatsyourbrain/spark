import Foundation

// MARK: - Tuning

/// Every number in Spark's reward system, in one place.
///
/// The design follows how dopamine actually works:
/// - reward prediction error: rewards that vary hit harder than predictable ones (tiers);
/// - timing: feedback lands within ~100 ms of the press (sound + haptic fire on mouse-down);
/// - effort weighting: starting, especially an avoided task, earns the most;
/// - goal gradient: visible progress (brain meter, network) keeps motivation up.
struct RewardConfig {
    // Variable reward tiers (the rest is a normal spark).
    var surgeChance = 0.20
    var rareChance = 0.05

    /// A task counts as "avoided" if it's overdue or has sat this long untouched.
    var avoidanceAge: TimeInterval = 2 * 24 * 3600

    /// Starts within this gap of each other build momentum.
    var momentumWindow: TimeInterval = 30 * 60
    var momentumMaxSteps = 5
    /// Semitone offsets for each momentum step (major pentatonic, so any run sounds musical).
    var momentumScale: [Double] = [0, 2, 4, 7, 9, 12]

    /// After Start, a ring fills over this long, then "Ignited".
    var ignitionDuration: TimeInterval = 120

    /// No visual effect runs longer than this.
    var effectDuration: TimeInterval = 1.2

    /// Missed days per week that don't break the streak.
    var restDaysPerWeek = 1

    /// Finished tasks that fill the brain meter for the day.
    var meterGoal = 5

    /// Past weekly networks kept in the gallery.
    var galleryLimit = 12
    /// How long the start/finish logs are kept (for recaps and today's counts).
    var logRetentionDays = 60

    /// Weekly recap: Sunday (1) at 7 pm.
    var recapWeekday = 1
    var recapHour = 19
}

// MARK: - Persisted state

enum RewardTier: String, Codable, CaseIterable {
    case normal, surge, rare
}

/// What happened on one Start, for effects and stats.
struct StartReward: Equatable {
    var tier: RewardTier
    var avoided: Bool
    /// 0 for a lone start, up to `momentumMaxSteps` for a run.
    var momentumStep: Int
    var rareCount: Int
}

struct StartEvent: Codable, Equatable {
    var date: Date
    var taskID: UUID
    var tier: RewardTier
    var avoided: Bool
}

struct Neuron: Codable, Equatable {
    var x: Double
    var y: Double
    var category: TaskCategory
    var taskID: UUID?
    var born: Date
}

struct Synapse: Codable, Equatable {
    var a: Int
    var b: Int
    var born: Date
}

/// One week's network: every start lights a neuron, every finish wires two together.
struct NeuralNet: Codable, Equatable, Identifiable {
    var weekStart: Date
    var neurons: [Neuron] = []
    var synapses: [Synapse] = []
    var id: Date { weekStart }
}

struct RewardState: Codable, Equatable {
    var log: [StartEvent] = []
    var finishes: [Date] = []
    /// Days with at least one Start, as "yyyy-MM-dd".
    var startDays: [String] = []
    var rareSparks = 0
    var bestStreak = 0
    var network = NeuralNet(weekStart: RewardEngine.weekStart(of: Date()))
    var gallery: [NeuralNet] = []

    init() {}

    // Every field is optional on disk so older and newer files always load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        log = (try? c.decodeIfPresent([StartEvent].self, forKey: .log)) ?? []
        finishes = (try? c.decodeIfPresent([Date].self, forKey: .finishes)) ?? []
        startDays = (try? c.decodeIfPresent([String].self, forKey: .startDays)) ?? []
        rareSparks = (try? c.decodeIfPresent(Int.self, forKey: .rareSparks)) ?? 0
        bestStreak = (try? c.decodeIfPresent(Int.self, forKey: .bestStreak)) ?? 0
        network = (try? c.decodeIfPresent(NeuralNet.self, forKey: .network))
            ?? NeuralNet(weekStart: RewardEngine.weekStart(of: Date()))
        gallery = (try? c.decodeIfPresent([NeuralNet].self, forKey: .gallery)) ?? []
    }

    /// Builds reward history from a file written before the reward system existed.
    static func migrated(tasks: [SparkTask], stats: StartStats, calendar: Calendar = .current) -> RewardState {
        var state = RewardState()
        var days = Set<String>()
        for task in tasks {
            if let started = task.startedAt {
                state.log.append(StartEvent(date: started, taskID: task.id, tier: .normal, avoided: false))
                days.insert(RewardEngine.dayKey(started, calendar: calendar))
            }
            if let done = task.completedAt { state.finishes.append(done) }
        }
        // The old streak counter: `streakDays` consecutive days ending on `lastStartDay`.
        if let last = stats.lastStartDay, stats.streakDays > 0 {
            for back in 0..<stats.streakDays {
                if let day = calendar.date(byAdding: .day, value: -back, to: last) {
                    days.insert(RewardEngine.dayKey(day, calendar: calendar))
                }
            }
        }
        state.log.sort { $0.date < $1.date }
        state.startDays = days.sorted()
        state.bestStreak = RewardEngine.streak(days: state.startDays, now: Date(), calendar: calendar)
        return state
    }
}

// MARK: - Logic

/// Pure reward logic: no UI, no timers, so every rule is testable.
enum RewardEngine {
    static var config = RewardConfig()

    static func isAvoided(_ task: SparkTask, now: Date) -> Bool {
        if let due = task.due, due < now { return true }
        return now.timeIntervalSince(task.createdAt) >= config.avoidanceAge
    }

    /// Rolls a tier; avoided tasks always get at least a Surge.
    static func rollTier<R: RandomNumberGenerator>(avoided: Bool, using rng: inout R) -> RewardTier {
        let x = Double.random(in: 0..<1, using: &rng)
        let tier: RewardTier = x < config.rareChance ? .rare
            : x < config.rareChance + config.surgeChance ? .surge : .normal
        return avoided && tier == .normal ? .surge : tier
    }

    /// How many earlier starts chain into this one (each within `momentumWindow` of the next).
    static func momentumStep(previous starts: [Date], now: Date) -> Int {
        var step = 0
        var cursor = now
        for date in starts.sorted(by: >) where date <= now {
            guard cursor.timeIntervalSince(date) <= config.momentumWindow else { break }
            step += 1
            cursor = date
            if step >= config.momentumMaxSteps { break }
        }
        return step
    }

    static func semitones(forStep step: Int) -> Double {
        let scale = config.momentumScale
        return scale[max(0, min(step, scale.count - 1))]
    }

    // MARK: Days and weeks

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Monday-based weeks, in the user's time zone.
    static func weekStart(of date: Date, timeZone: TimeZone = .current) -> Date {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = timeZone
        return iso.dateInterval(of: .weekOfYear, for: date)?.start ?? iso.startOfDay(for: date)
    }

    /// Consecutive days with a Start, counting back from today (or yesterday, if today has none yet).
    /// Up to `restDaysPerWeek` missed days per week are rest days: they don't count, but don't break it.
    static func streak(days: [String], now: Date, calendar: Calendar = .current) -> Int {
        guard let earliest = days.min() else { return 0 }
        let set = Set(days)
        var day = calendar.startOfDay(for: now)
        if !set.contains(dayKey(day, calendar: calendar)) {
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        var count = 0
        var restsUsed: [Date: Int] = [:]
        while dayKey(day, calendar: calendar) >= earliest {
            if set.contains(dayKey(day, calendar: calendar)) {
                count += 1
            } else {
                let week = weekStart(of: day, timeZone: calendar.timeZone)
                let used = restsUsed[week, default: 0]
                guard used < config.restDaysPerWeek else { break }
                restsUsed[week] = used + 1
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    // MARK: Network

    /// Starts a fresh network each week, keeping the old one in the gallery.
    static func rollOver(_ state: inout RewardState, now: Date) {
        let week = weekStart(of: now)
        guard state.network.weekStart != week else { return }
        if !state.network.neurons.isEmpty {
            state.gallery.insert(state.network, at: 0)
            state.gallery = Array(state.gallery.prefix(config.galleryLimit))
        }
        state.network = NeuralNet(weekStart: week)
    }

    /// Lights a new neuron, placed away from the others (best-candidate sampling).
    static func addNeuron<R: RandomNumberGenerator>(to net: inout NeuralNet, category: TaskCategory,
                                                    taskID: UUID?, now: Date, using rng: inout R) {
        var best = (x: 0.5, y: 0.5)
        var bestDistance = -1.0
        for _ in 0..<24 {
            let angle = Double.random(in: 0..<(2 * .pi), using: &rng)
            let radius = sqrt(Double.random(in: 0..<1, using: &rng)) * 0.44
            let p = (x: 0.5 + cos(angle) * radius, y: 0.5 + sin(angle) * radius * 0.9)
            let d = net.neurons.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? 1
            if d > bestDistance { best = p; bestDistance = d }
        }
        net.neurons.append(Neuron(x: best.x, y: best.y, category: category, taskID: taskID, born: now))
    }

    /// Wires the finished task's neuron (or the newest one) to its nearest unconnected neighbor.
    /// "Neurons that fire together wire together."
    @discardableResult
    static func addSynapse(to net: inout NeuralNet, taskID: UUID?, now: Date) -> Bool {
        guard net.neurons.count >= 2 else { return false }
        let linked = Set(net.synapses.map { Pair($0.a, $0.b) })
        func nearest(from i: Int) -> Int? {
            net.neurons.indices
                .filter { $0 != i && !linked.contains(Pair(i, $0)) }
                .min { distance(net, i, $0) < distance(net, i, $1) }
        }
        let origin = taskID.flatMap { id in net.neurons.lastIndex { $0.taskID == id } } ?? net.neurons.count - 1
        if let other = nearest(from: origin) {
            net.synapses.append(Synapse(a: origin, b: other, born: now))
            return true
        }
        // That neuron is already wired to everything: connect the closest unconnected pair instead.
        var bestPair: (Int, Int)?
        var bestDistance = Double.infinity
        for i in net.neurons.indices {
            if let j = nearest(from: i), distance(net, i, j) < bestDistance {
                bestPair = (i, j); bestDistance = distance(net, i, j)
            }
        }
        guard let (a, b) = bestPair else { return false }
        net.synapses.append(Synapse(a: a, b: b, born: now))
        return true
    }

    private struct Pair: Hashable {
        let low: Int, high: Int
        init(_ a: Int, _ b: Int) { low = min(a, b); high = max(a, b) }
    }

    private static func distance(_ net: NeuralNet, _ i: Int, _ j: Int) -> Double {
        hypot(net.neurons[i].x - net.neurons[j].x, net.neurons[i].y - net.neurons[j].y)
    }

    // MARK: Weekly recap

    static func nextRecapDate(after now: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now,
                          matching: DateComponents(hour: config.recapHour, minute: 0, weekday: config.recapWeekday),
                          matchingPolicy: .nextTime)
    }

    /// One line about the 7 days ending at `date`, counting what's happened up to `now`.
    static func recap(log: [StartEvent], endingAt date: Date, now: Date) -> (title: String, body: String) {
        let from = date.addingTimeInterval(-7 * 24 * 3600)
        let events = log.filter { $0.date > from && $0.date <= min(now, date) }
        let started = events.count
        let avoided = events.filter(\.avoided).count
        guard started > 0 else {
            return ("Your week in sparks", "A fresh week starts tomorrow. One tiny start is all it takes.")
        }
        var body = "You started \(started) \(started == 1 ? "thing" : "things") this week."
        if avoided > 0 {
            body += avoided == 1 ? " 1 was one you’d been avoiding." : " \(avoided) were ones you’d been avoiding."
        }
        return ("Your week in sparks", body)
    }
}

/// Deterministic randomness for tests.
struct RewardRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
