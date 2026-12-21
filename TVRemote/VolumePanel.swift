import SwiftUI

// A contact is relative to its starting point. The TV may report levels late,
// so never rebase a drag on the echo of a key we just sent.
struct VolumeDrag {
    private var anchor: CGFloat
    private let stride: CGFloat
    private var cursor: Int?
    private let maximum: Int?

    init(x: CGFloat, width: CGFloat, level: Int?, maximum: Int?) {
        anchor = x
        // A very large range must not turn a short swipe into a burst of keys.
        stride = maximum.map { max(10, width / CGFloat(max(1, $0))) } ?? 20
        cursor = level
        self.maximum = maximum
    }

    mutating func move(to x: CGFloat) -> Int {
        let delta = x - anchor
        guard abs(delta) >= max(7, stride * 0.65) else { return 0 }
        let count = min(3, Int((abs(delta) / stride).rounded()))
        var steps = delta > 0 ? count : -count
        if let current = cursor, let maximum {
            steps = min(maximum - current, max(-current, steps))
            cursor = current + steps
        }
        anchor = abs(steps) < count ? x : anchor + CGFloat(steps) * stride
        return steps
    }
}

struct VolumePanel: View {
    let remote: Remote
    @State private var pending = 0
    @State private var repeating: Task<Void, Never>?
    @State private var lastKey: ContinuousClock.Instant?
    @State private var longPress: TVKey?
    @State private var held = false
    let control: ControlSession
    let accent: Color
    let press: (TVKey) -> Void
    let classic: Bool
    @Binding var adjustment: RemoteAdjustment?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @State private var drag: VolumeDrag?
    @State private var axis: Axis?

    private var muted: Bool { control.isMuted == true }
    private var tracking: Bool { drag != nil && axis != .vertical }

    private var levelText: String {
        if muted { return String(localized: "mute") }
        if let level = control.volumeLevel, let max = control.volumeMax { return String(format: String(localized: "volume_level"), String(level), String(max)) }
        return String(localized: "unknown_volume")
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { stopRepeating(); press(.mute) } label: {
                Image(systemName: muted ? "speaker.slash.fill" : control.isMuted == nil ? "speaker.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(muted ? Color.white : .primary)
                    .frame(width: 44, height: 44)
                    .background(muted ? Color(red: 0.65, green: 0.18, blue: 0.21) : .clear, in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel(muted ? String(localized: "unmute") : String(localized: "mute"))
            .accessibilityValue(levelText)
            if classic { step(.quieter, "minus", String(localized: "quieter")) }
            slider
            if let level = control.volumeLevel {
                Text(muted ? "–" : String(level))
                    .font(.system(size: 17, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.68).frame(width: 36)
                    .foregroundStyle(tracking ? accent : .primary)
                    .accessibilityHidden(true)
            }
            if classic { step(.louder, "plus", String(localized: "louder")) }
        }
        .padding(.horizontal, classic ? 5 : 10)
        .background {
            Capsule().fill(scheme == .dark ? Color.white.opacity(0.086) : Color.white.opacity(0.72))
                .overlay(Capsule().stroke(.primary.opacity(0.08)))
        }
        .onChange(of: enabled) { cancel() }
        .onChange(of: phase) { cancel() }
        .onChange(of: control.volumeMax) { cancel() }
        .onChange(of: control.volumeLevel) { updateReadout() }
        .onDisappear { cancel() }
    }

    private var slider: some View {
        GeometryReader { rect in
            let width = rect.size.width
            ZStack {
                track(width: width)
                PadSurface(circular: false) { origin, point, began in
                    guard enabled, phase == .active else { return }
                    if began {
                        stopRepeating()
                        remote.stopDrift()
                        axis = nil
                        drag = VolumeDrag(x: origin.x, width: width,
                                          level: muted ? nil : control.volumeLevel, maximum: control.volumeMax)
                        return
                    }
                    let dx = abs(point.x - origin.x), dy = abs(point.y - origin.y)
                    if axis == nil, max(dx, dy) >= 7 { axis = dx > dy ? .horizontal : .vertical }
                    guard axis == .horizontal, let count = drag?.move(to: min(width, max(0, point.x))) else { return }
                    adjust(count)
                    updateReadout()
                } finish: { ended in
                    drag = nil
                    if !ended { stopRepeating() }
                    // A released slider may finish one fine adjustment, never a burst.
                    pending = pending.signum()
                    clearReadout()
                }
            }
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("volume-slider")
        .accessibilityLabel("volume")
        .accessibilityValue(levelText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: press(.louder)
            case .decrement: press(.quieter)
            @unknown default: break
            }
        }
    }

    private func updateReadout() {
        guard !classic, axis == .horizontal, drag != nil else { return }
        adjustment = .volume(control.volumeLevel, control.volumeMax)
    }

    private func clearReadout() {
        if case .volume = adjustment { adjustment = nil }
    }

    private func cancel() {
        stopRepeating()
        drag = nil
        clearReadout()
    }

    private func stopRepeating() {
        repeating?.cancel()
        repeating = nil
        pending = 0
        longPress = nil
        held = false
        lastKey = nil
    }

    private func adjust(_ steps: Int) {
        guard steps != 0 else { return }
        if pending.signum() != steps.signum() { pending = 0 }
        pending = min(5, max(-5, pending + steps))
        guard repeating == nil else { return }
        repeating = Task { @MainActor in
            while pending != 0 {
                if let lastKey {
                    do { try await Task.sleep(until: lastKey + remote.timing.volume, clock: .continuous) }
                    catch { return }
                }
                guard !Task.isCancelled, enabled, phase == .active, pending != 0 else { return }
                let direction = pending.signum()
                pending -= direction
                self.lastKey = .now
                press(direction > 0 ? .louder : .quieter)
            }
            repeating = nil
        }
    }

    private func step(_ key: TVKey, _ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .overlay {
                PadSurface { _, point, began in
                    guard enabled, phase == .active else { return }
                    if began {
                        stopRepeating()
                        remote.stopDrift()
                        longPress = key
                    } else if longPress == key && !CGRect(x: -8, y: -8, width: 60, height: 60).contains(point) {
                        stopRepeating()
                    }
                } finish: { ended in
                    guard longPress == key else { return }
                    if ended, !held, enabled, phase == .active { press(key) }
                    stopRepeating()
                }.accessibilityHidden(true)
            }
            .task(id: longPress == key) {
                guard longPress == key else { return }
                do {
                    try await Task.sleep(for: .milliseconds(350))
                    for _ in 0..<30 {
                        guard longPress == key, enabled, phase == .active, !Task.isCancelled else { return }
                        held = true
                        if let level = remote.control.volumeLevel, let maximum = remote.control.volumeMax,
                           (key == .louder && level >= maximum || key == .quieter && level <= 0) { return }
                        press(key)
                        try await Task.sleep(for: max(.milliseconds(140), remote.timing.volume))
                    }
                } catch { return }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityRemoveTraits(.isImage)
            .accessibilityAction { press(key) }
    }

    private func track(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            if let level = control.volumeLevel, let maximum = control.volumeMax, maximum > 0 {
                let progress = muted ? 0 : width * min(1, max(0, CGFloat(level) / CGFloat(maximum)))
                let thickness: CGFloat = tracking ? 12 : 8
                Capsule().fill(.primary.opacity(0.22)).frame(height: thickness)
                Capsule().fill(accent).frame(width: progress, height: thickness)
                Capsule().fill(accent).frame(width: 4, height: tracking ? 27 : 18)
                    .offset(x: min(max(0, progress - 2), max(0, width - 4)))
            } else {
                Label("swipe_volume", systemImage: "arrow.left.and.right")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    .minimumScaleFactor(0.6).frame(maxWidth: .infinity)
            }
        }
        .frame(height: tracking ? 14 : 8)
        .animation(.easeOut(duration: 0.1), value: tracking)
    }
}
