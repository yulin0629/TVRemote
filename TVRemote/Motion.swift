import Foundation

/// Navigation does not acknowledge individual steps. Use measured transport delay as a
/// lower bound and learn volume timing separately from actual volume changes.
struct RemoteTiming {
    var roundTrip: TimeInterval = 0
    private var volumeDelay: TimeInterval = 0
    private var pending: (level: Int, direction: Int, time: ContinuousClock.Instant)?

    mutating func adjusting(_ key: TVKey, level: Int?, at now: ContinuousClock.Instant = .now) {
        guard let level else { pending = nil; return }
        let direction = key == .louder ? 1 : -1
        if let pending, pending.direction == direction, pending.time.duration(to: now) < .milliseconds(600) { return }
        pending = (level, direction, now)
    }

    mutating func reported(_ level: Int?, at now: ContinuousClock.Instant = .now) {
        guard let pending, let level, (level - pending.level).signum() == pending.direction else { return }
        self.pending = nil
        let elapsed = pending.time.duration(to: now)
        guard elapsed > .zero, elapsed < .milliseconds(600) else { return }
        let sample = Double(elapsed.components.attoseconds) / 1e18
        volumeDelay = volumeDelay == 0 ? sample : volumeDelay * 0.7 + sample * 0.3
    }

    func navigation(speed: CGFloat) -> Duration {
        let fraction = min(1, abs(speed) / 1200)
        let base = 0.145 - 0.065 * fraction
        return .seconds(min(0.24, max(base, roundTrip * 1.5 + 0.04)))
    }

    var volume: Duration { .seconds(min(0.30, max(0.085, roundTrip * 1.5, volumeDelay * 1.1))) }
}

struct PadMotion {
    private(set) var key: TVKey?
    private(set) var speed: CGFloat = 0
    private var previous: CGPoint
    private var updated: ContinuousClock.Instant
    private var remainder: CGFloat = 0
    private var crossTravel: CGFloat = 0
    private var distance: CGFloat = 0
    private var reversed: CGFloat = 0
    private let stride: CGFloat

    init(start: CGPoint, size: CGFloat, now: ContinuousClock.Instant = .now) {
        previous = start
        updated = now
        stride = min(54, max(29, size / 9))
    }

    mutating func move(to point: CGPoint, now: ContinuousClock.Instant = .now) -> Int {
        let dx = point.x - previous.x, dy = point.y - previous.y
        if key == nil && max(abs(dx), abs(dy)) < 12 { return 0 }
        let horizontal = key.map { $0 == .left || $0 == .right } ?? (abs(dx) > abs(dy))
        var along = horizontal ? dx : dy
        let across = horizontal ? dy : dx
        let elapsed = updated.duration(to: now).components
        let seconds = max(1.0 / 240, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
        guard max(abs(dx), abs(dy)) >= 0.5 else { return 0 }
        previous = point
        updated = now

        // Turning a corner must overcome a small dead zone. Do not ask the user to lift.
        crossTravel = abs(across) > abs(along) * 1.4 ? crossTravel + across : 0
        let turn = key != nil && abs(crossTravel) >= 24
        if turn { along = crossTravel }
        let useHorizontal = turn ? !horizontal : horizontal
        let next: TVKey = useHorizontal ? (along > 0 ? .right : .left) : (along > 0 ? .down : .up)
        guard along != 0 else { speed = 0; return 0 }
        if let key, !turn, next != key {
            reversed += abs(along)
            speed = 0
            guard reversed >= 13 else { return 0 }
            along = reversed
        }
        reversed = 0
        let changed = key != next
        let instant = min(2400, abs(along) / seconds)
        speed = changed ? instant : 0.60 * speed + 0.40 * instant
        if changed {
            key = next
            crossTravel = 0
            distance = 0
            remainder = -12
        }
        distance += abs(along)
        remainder += abs(along)
        let spacing = stride * (1.12 - 0.36 * min(1, speed / 1200))
        let steps = Int(max(0, remainder) / spacing)
        remainder -= CGFloat(steps) * spacing
        return min(5, steps + (changed ? 1 : 0))
    }

    func coast(at now: ContinuousClock.Instant = .now) -> Int {
        guard updated.duration(to: now) < .milliseconds(75), distance >= 2 * stride, speed >= 650 else { return 0 }
        return speed >= 1350 && distance >= 3 * stride ? 2 : 1
    }
}
