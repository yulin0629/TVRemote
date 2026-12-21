import SwiftUI

// Track the finger from touch-down even when a parent recognizer delays a drag.
struct PadSurface: UIViewRepresentable {
    var circular = true
    let update: (CGPoint, CGPoint, Bool) -> Void
    let finish: (Bool) -> Void

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        view.handler = self
    }

    final class Surface: UIView {
        var handler: PadSurface?
        override init(frame: CGRect) {
            super.init(frame: frame)
            isExclusiveTouch = true
        }

        required init?(coder: NSCoder) { nil }

        private var start = CGPoint.zero

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            handler?.circular == false ? bounds.contains(point) : UIBezierPath(ovalIn: bounds).contains(point)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            start = touch.location(in: self)
            handler?.update(start, start, true)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            handler?.update(start, touch.location(in: self), false)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let touch = touches.first { handler?.update(start, touch.location(in: self), false) }
            handler?.finish(true)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            handler?.finish(false)
        }
    }
}

struct DirectionPad: View {
    let size: CGFloat
    let face: Color
    let accent: Color
    let remote: Remote
    let press: (TVKey) -> Void
    let dynamic: Bool
    let media: Bool
    @Binding var navigating: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var hidePad: Task<Void, Never>?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var touching = false
    @State private var highlighted: TVKey?
    @State private var repeating = false
    @State private var motion: PadMotion?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var edge: TVKey?
    @State private var lastStep = ContinuousClock.now
    @State private var pending = 0
    @State private var moving: Task<Void, Never>?
    @State private var holding = false

    private var centerSize: CGFloat { size * (dynamic ? 0.333 : 0.369) }

    private var padColors: LinearGradient {
        let colors: [Color]
        if dynamic && scheme == .dark {
            colors = [Color(red: 0.15, green: 0.225, blue: 0.29), Color(red: 0.072, green: 0.115, blue: 0.17)]
        } else if scheme == .dark {
            colors = [Color(red: 0.275, green: 0.29, blue: 0.31), Color(red: 0.13, green: 0.14, blue: 0.16)]
        } else {
            colors = [.white, Color(white: 0.92)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
    private var centerFill: Color {
        guard dynamic && scheme == .dark else { return face }
        return media ? accent : Color(red: 0.075, green: 0.13, blue: 0.175)
    }

    private var concealed: Bool { media && !navigating && !voiceOver }

    private func reveal() {
        guard media else { return }
        hidePad?.cancel()
        navigating = true
    }

    private func settle() {
        guard media && navigating else { return }
        hidePad?.cancel()
        hidePad = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(1850)) } catch { return }
            guard !Task.isCancelled, !touching else { return }
            navigating = false
        }
    }

    private func clear() {
        hidePad?.cancel()
        hidePad = nil
        navigating = false
        reset()
        remote.stopDrift()
    }

    var body: some View {
        ZStack {
            Circle().fill(padColors)
                .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
                .overlay(Circle().stroke(.white.opacity(0.24), lineWidth: 1))
            if dynamic {
                Circle().stroke(accent.opacity(0.22),
                                style: StrokeStyle(lineWidth: 4, dash: [1.5, size * 0.039 - 1.5]))
                    .frame(width: size * 0.596)
            }
            arrow(.up, String(localized: "up"), "chevron.up").offset(y: -size * 0.35)
            arrow(.right, String(localized: "right"), "chevron.right").offset(x: size * 0.35)
            arrow(.down, String(localized: "down"), "chevron.down").offset(y: size * 0.35)
            arrow(.left, String(localized: "left"), "chevron.left").offset(x: -size * 0.35)
            Text("OK").font(.system(size: min(42, size * 0.091), weight: .semibold, design: .rounded))
            .frame(width: centerSize, height: centerSize)
            .foregroundStyle(media && scheme == .dark ? Color.black : dynamic ? accent : .primary)
            .background(centerFill, in: Circle())
            .overlay(Circle().stroke(.primary.opacity(0.12), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.14), radius: 4, y: 3)
            .scaleEffect(highlighted == .ok ? 0.94 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("OK")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("dpad-23")
            .accessibilityAction { press(.ok) }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .scaleEffect(concealed ? 0.94 : 1)
        .opacity(concealed ? 0 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.21), value: concealed)
        .overlay {
            PadSurface(circular: !media, update: update) { ended in
                defer { reset(); settle() }
                guard ended, enabled, phase == .active, touching, !repeating, !holding else { return }
                if let key = motion?.key {
                    if !reduceMotion { remote.coast(key, steps: motion?.coast() ?? 0, after: lastStep) }
                } else if let highlighted {
                    reveal()
                    press(highlighted)
                }
            }.accessibilityHidden(true)
        }
        .onDisappear { clear() }
        .onChange(of: media) { clear() }
        .onChange(of: size) { clear() }
        .onChange(of: remote.control.appPackage) { _, _ in clear() }
        .onChange(of: phase) { _, state in if state != .active { clear() } }
        .onChange(of: enabled) { _, value in if !value { clear() } }
        .task(id: touching && motion?.key == nil ? highlighted : nil) {
            guard let key = highlighted, key != .ok, motion?.key == nil, touching else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                while touching, motion?.key == nil, highlighted == key, enabled, phase == .active, !Task.isCancelled {
                    repeating = true
                    press(key)
                    try await Task.sleep(for: remote.timing.navigation(speed: 320))
                }
            } catch { return }
        }
        .task(id: touching ? edge : nil) {
            guard let edge, touching else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard touching, self.edge == edge, enabled, phase == .active else { return }
            cancelMotion()
            holding = true
            remote.beginHold(edge)
        }
    }

    private func arrow(_ key: TVKey, _ label: String, _ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: min(27, max(17, size * 0.069)), weight: .semibold))
            .frame(width: 48, height: 48)
            .background(accent.opacity(highlighted == key ? 0.22 : 0), in: Circle())
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityRemoveTraits(.isImage)
            .accessibilityIdentifier("dpad-\(key.rawValue)")
            .accessibilityAction { press(key) }
    }

    private func tapKey(at point: CGPoint) -> TVKey {
        let x = point.x - size / 2
        let y = point.y - size / 2
        if hypot(x, y) <= centerSize / 2 { return .ok }
        if abs(x) > abs(y) { return x > 0 ? .right : .left }
        return y > 0 ? .down : .up
    }

    private func update(_ startLocation: CGPoint, _ locationInPad: CGPoint, _ began: Bool) {
        guard enabled, phase == .active, began || touching else { return }
        if began {
            reset()
            remote.stopDrift()
            motion = PadMotion(start: startLocation, size: size)
            touching = true
            hidePad?.cancel()
            // A tap on artwork always confirms. Only exposed arrows select directions.
            highlighted = concealed ? .ok : tapKey(at: startLocation)
            return
        }
        let point = CGPoint(x: min(size, max(0, locationInPad.x)), y: min(size, max(0, locationInPad.y)))
        let old = motion?.key
        guard let count = motion?.move(to: point), let key = motion?.key else { return }
        reveal()
        let atEdge: Bool = switch key {
        case .right: point.x > size * 0.88
        case .left: point.x < size * 0.12
        case .down: point.y > size * 0.88
        case .up: point.y < size * 0.12
        default: false
        }
        edge = atEdge ? key : nil
        if key != old {
            cancelMotion()
            highlighted = key
            step(key)
            if count > 1 { enqueue(count - 1, key) }
        } else if holding {
            if edge == nil { cancelMotion() }
        } else if count > 0 {
            enqueue(count, key)
        }
    }

    private func step(_ key: TVKey) {
        lastStep = .now
        press(key)
    }

    private func enqueue(_ steps: Int, _ key: TVKey) {
        pending = min(4, pending + steps)
        guard moving == nil else { return }
        moving = Task { @MainActor in
            while pending != 0 {
                do { try await Task.sleep(until: lastStep + remote.timing.navigation(speed: motion?.speed ?? 0), clock: .continuous) }
                catch { return }
                guard !Task.isCancelled, touching, enabled, phase == .active, pending != 0 else { break }
                pending -= 1
                step(key)
            }
            if !Task.isCancelled { moving = nil }
        }
    }

    private func cancelMotion() {
        moving?.cancel()
        moving = nil
        pending = 0
        if holding { remote.endHold(); holding = false }
    }

    private func reset() {
        cancelMotion()
        touching = false
        highlighted = nil
        repeating = false
        motion = nil
        edge = nil
    }
}
