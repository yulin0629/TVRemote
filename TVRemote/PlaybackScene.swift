import SwiftUI

enum RemoteAdjustment: Equatable {
    case time(seconds: Int, origin: Int, duration: Int, fine: Bool, cancelled: Bool)
    case volume(Int?, Int?)

    var isTime: Bool {
        if case .time = self { return true }
        return false
    }
}

// Each contact owns its original session and coordinate space until release.
struct SeekDrag {
    let position: CastPosition
    let origin: Double
    let width: CGFloat
    let startY: CGFloat
    private(set) var value: Double
    private(set) var fine = false
    private(set) var cancelled = false
    private var referenceX: CGFloat = 0
    private var referenceTime: Double = 0
    private var movedAway = false

    init(position: CastPosition, start: Double, width: CGFloat, y: CGFloat) {
        self.position = position
        self.width = max(1, width)
        origin = start
        value = start
        startY = y
    }

    mutating func update(x: CGFloat, y: CGFloat) {
        // Keep fine control through small vertical drift on lift. Sliding back
        // to the track deliberately returns to absolute positioning.
        let precision = startY - y >= (fine ? 18 : 42)
        if precision != fine {
            referenceX = x
            referenceTime = value
            fine = precision
        }
        let duration = position.duration
        let raw = fine ? referenceTime + Double((x - referenceX) / width) * min(duration, 60)
                       : Double(x / width) * duration
        let snap = min(20, duration * 6 / Double(width))
        let delta = abs(raw - origin)
        if delta > snap * 1.6 { movedAway = true }
        cancelled = (movedAway && delta < (fine ? 0.6 : snap)) || delta < 0.25
        value = cancelled ? origin : min(duration, max(0, raw))
    }
}

private func clockText(_ seconds: Double) -> String {
    let time = Int(max(0, seconds))
    if time >= 3600 { return String(format: "%d:%02d:%02d", time / 3600, time / 60 % 60, time % 60) }
    return String(format: "%d:%02d", time / 60, time % 60)
}

struct PlaybackScene: View {
    let playback: CastPlayback
    let accent: Color
    @Binding var adjustment: RemoteAdjustment?
    let navigating: Bool
    let remote: Remote
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var drag: SeekDrag?
    @State private var feedback = 0
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = playback.position
            let value = drag?.value ?? playback.seekTarget ?? position?.current ?? 0
            VStack(spacing: 0) {
                GeometryReader { rect in
                    let short = rect.size.height < 280
                    ZStack(alignment: .topLeading) {
                        PlaybackLandscape(fraction: position.map { value / $0.duration }, dark: scheme == .dark)
                            .padding(.horizontal, -20)
                            .padding(.top, rect.size.height * 0.18)
                            .padding(.bottom, rect.size.height * 0.12)
                        VStack(alignment: .leading, spacing: short ? 7 : 16) {
                            if let title = playback.title {
                                Text(verbatim: title).font(short ? .headline : .title2.bold())
                                    .lineLimit(short ? 1 : 2).minimumScaleFactor(0.78)
                                    .accessibilityIdentifier("cast-title")
                            }
                            if let position {
                                remaining(position, value: value, date: context.date)
                            }
                        }
                        .padding(.top, short ? 0 : 20)
                        if playback.playing == true || playback.youtube == nil {
                            Label("swipe_confirm", systemImage: "hand.draw")
                                .font(.footnote).lineLimit(1).minimumScaleFactor(0.68)
                                .foregroundStyle(.primary.opacity(0.78)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .padding(.bottom, 12)
                        }
                    }
                    .frame(width: rect.size.width, height: rect.size.height)
                    .opacity(adjustment == nil && !navigating && !voiceOver ? 1 : 0)
                    .allowsHitTesting(false)
                }
                if let position {
                    VStack(spacing: 0) {
                        HStack {
                            Text(clockText(value))
                            Spacer()
                            if playback.seekTarget != nil { ProgressView().controlSize(.small) }
                            if playback.seekFailed && drag == nil { Text("seek_pending").foregroundStyle(.secondary) }
                            Spacer()
                            Text(clockText(position.duration)).foregroundStyle(.secondary)
                        }
                        .font(.subheadline.monospacedDigit().weight(.medium)).lineLimit(1).minimumScaleFactor(0.66)
                        .opacity(drag == nil ? 1 : 0)
                        scrubber(position, value: value)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .id("\(position.transport)/\(position.session)/\(position.duration)")
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: feedback)
        .onChange(of: phase) { if phase != .active { cancel() } }
        .onChange(of: adjustment) { if adjustment == nil && drag != nil { cancel() } }
        .onDisappear { cancel() }
    }

    private func remaining(_ position: CastPosition, value: Double, date: Date) -> some View {
        let rate = position.rate > 0 ? position.rate : 1
        let seconds = min(31_536_000, max(0, position.duration - value) / rate)
        let minutes = max(0, ceil(seconds / 60))
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return HStack(alignment: .lastTextBaseline) {
            Text("remaining").font(.subheadline)
            Text(Duration.seconds(seconds < 60 ? ceil(seconds) : minutes * 60)
                .formatted(.units(allowed: units, width: .abbreviated)))
                .font(.title.bold().monospacedDigit())
            Spacer(minLength: 0)
            if position.playing && position.rate > 0 && seconds < 86_400 {
                Text(String(format: String(localized: "ends_at"), date.addingTimeInterval(seconds)
                    .formatted(date: .omitted, time: .shortened)))
                    .font(.subheadline)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.65)
    }

    private func scrubber(_ position: CastPosition, value: Double) -> some View {
        GeometryReader { rect in
            let width = max(1, rect.size.width - 20)
            let x = width * min(1, max(0, value / position.duration))
            ZStack(alignment: .leading) {
                let thickness: CGFloat = drag == nil ? 7 : 10
                Capsule().fill(Color.secondary.opacity(0.32)).frame(height: thickness)
                Capsule().fill(accent).frame(width: x, height: thickness)
                if let drag {
                    Capsule().fill(.primary).frame(width: 2, height: 16)
                        .offset(x: width * drag.origin / position.duration)
                }
                Circle().fill(scheme == .dark ? Color.white : accent)
                    .frame(width: drag == nil ? 21 : 28, height: drag == nil ? 21 : 28)
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .offset(x: x - (drag == nil ? 10.5 : 14))
            }
            .frame(width: width, height: drag == nil ? 7 : 10)
            .padding(.horizontal, 10)
            .frame(width: rect.size.width, height: rect.size.height)
            .overlay {
                PadSurface(circular: false) { origin, point, began in
                    guard phase == .active, remote.online, !remote.standby else { return }
                    if began {
                        remote.stopDrift()
                        drag = SeekDrag(position: position, start: value, width: width, y: origin.y)
                    }
                    guard var contact = drag else { return }
                    contact.update(x: point.x - 10, y: point.y)
                    drag = contact
                    adjustment = .time(seconds: Int(contact.value), origin: Int(contact.origin),
                                       duration: Int(contact.position.duration), fine: contact.fine, cancelled: contact.cancelled)
                } finish: { ended in
                    defer { cancel() }
                    guard ended, let drag, !drag.cancelled else { return }
                    seek(drag.value, from: drag.position)
                }
            }
        }
        .frame(height: 46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("position").accessibilityValue(clockText(value))
        .accessibilityIdentifier("cast-timeline")
        .accessibilityHint("seek_hint")
        .accessibilityAdjustableAction { direction in
            seek(value + (direction == .increment ? 10 : -10), from: position)
        }
        .onDisappear { cancel() }
    }

    private func cancel() {
        drag = nil
        if adjustment?.isTime == true { adjustment = nil }
    }

    private func seek(_ seconds: Double, from position: CastPosition) {
        guard phase == .active, remote.online, !remote.standby, !remote.powerBusy else { return }
        feedback += 1
        playback.seek(seconds, from: position)
    }
}

struct AdjustmentDisplay: View {
    let adjustment: RemoteAdjustment
    let accent: Color

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 260
            VStack(spacing: compact ? 5 : 12) {
                switch adjustment {
                case let .time(seconds, origin, duration, fine, cancelled):
                    Text(cancelled ? "keep_position" : fine ? "fine_seek" : "position")
                        .font(.headline).foregroundStyle(accent)
                    readout(clockText(Double(seconds)), compact: compact)
                    if !cancelled {
                        HStack {
                            Text(clockText(Double(origin)))
                            Text((seconds >= origin ? "+" : "−") + clockText(Double(abs(seconds - origin))))
                                .foregroundStyle(accent)
                        }.font(.subheadline.weight(.medium).monospacedDigit())
                    }
                    ruler(seconds, maximum: duration, time: true)
                    if !compact {
                        Text(cancelled ? "keep_position" : fine ? "drag_back" : "seek_hint")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                case let .volume(level, maximum):
                    Text("tv_volume").font(.headline).foregroundStyle(accent)
                    if let level, let maximum {
                        readout(String(level), compact: compact)
                        ruler(level, maximum: maximum, time: false)
                        if !compact {
                            Text(String(format: String(localized: "volume_level"), String(level), String(maximum)))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else {
                        Image(systemName: "speaker.wave.2.fill").font(.largeTitle)
                        Text("unknown_volume").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func readout(_ value: String, compact: Bool) -> some View {
        Text(value).font(.system(size: compact ? 36 : 69, weight: .semibold, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.57)
    }

    private func ruler(_ value: Int, maximum: Int, time: Bool) -> some View {
        Canvas { context, size in
            let step = time ? 10 : 5
            let stride = size.width / (time ? 36 : 17)
            for offset in -19...19 {
                let (tick, overflow) = value.addingReportingOverflow(offset)
                guard !overflow, tick >= 0, tick <= maximum else { continue }
                let x = size.width / 2 + CGFloat(offset) * stride
                let major = tick.isMultiple(of: step)
                let h = major ? size.height * 0.43 : size.height * 0.18
                let y = size.height * 0.42
                let bar = Path(roundedRect: CGRect(x: x - 0.8, y: y - h / 2, width: 1.6, height: h), cornerRadius: 1)
                context.fill(bar, with: .color(.secondary.opacity(major ? 1 : 0.65)))
                if major {
                    let label = Text(time ? clockText(Double(tick)) : String(tick)).font(.caption.monospacedDigit())
                    context.draw(label, at: CGPoint(x: x, y: size.height * 0.85))
                }
            }
            let needle = CGRect(x: size.width / 2 - 2, y: 1, width: 4, height: size.height * 0.68)
            context.fill(Path(roundedRect: needle, cornerRadius: 2), with: .color(accent))
        }
        .frame(minHeight: 39, maxHeight: 105)
    }
}

// The sun follows the same fraction as the scrubber. Live streams have no position marker.
struct PlaybackLandscape: View {
    let fraction: Double?
    let dark: Bool

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sun = dark ? Color(red: 1, green: 0.81, blue: 0.62) : Color(red: 0.79, green: 0.36, blue: 0.12)
            let dusk = dark ? Color(red: 0.065, green: 0.09, blue: 0.16) : Color(red: 0.39, green: 0.43, blue: 0.53)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w / 400, y: y * h / 270) }

            if let fraction {
                var arc = Path()
                arc.move(to: point(18, 158))
                arc.addQuadCurve(to: point(382, 158), control: point(200, -19))
                context.stroke(arc, with: .color(sun.opacity(0.68)), style: StrokeStyle(lineWidth: 0.8, dash: [1, 5]))
                let t = CGFloat(min(1, max(0, fraction)))
                let center = point(18 + 364 * t, 158 - 354 * t * (1 - t))
                let radius = min(w / 20, h / 13, 32)
                let glow = Gradient(colors: [sun.opacity(0.74), sun.opacity(0.21), sun.opacity(0)])
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .radialGradient(glow, center: center, startRadius: 0, endRadius: radius * 6.3))
                let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: disc), with: .color(sun))
            }
            var ridge = Path()
            ridge.move(to: point(0, 132))
            ridge.addCurve(to: point(400, 90), control1: point(88, 199), control2: point(300, 95))
            ridge.addCurve(to: point(0, 187), control1: point(318, 89), control2: point(120, 206))
            context.fill(ridge, with: .color(sun.opacity(0.15)))
            var hill = Path()
            hill.move(to: point(0, 105))
            hill.addCurve(to: point(400, 126), control1: point(122, 144), control2: point(69, 219))
            hill.addLine(to: point(400, 270))
            hill.addLine(to: point(0, 270))
            context.fill(hill, with: .linearGradient(Gradient(colors: [dusk.opacity(dark ? 0.82 : 0.28), .clear]),
                                                    startPoint: point(200, 105), endPoint: point(200, 262)))
            for index in 0..<24 {
                let i = CGFloat(index)
                var line = Path()
                line.move(to: point(0, 132 + i * 4.35))
                line.addQuadCurve(to: point(130, 178 + i * 1.45), control: point(57, 141 + i * 4.8))
                line.addQuadCurve(to: point(272, 174 + i * 2.37), control: point(203, 215 - i * 1.9))
                line.addQuadCurve(to: point(400, 141 + i * 4.38), control: point(341, 133 + i * 6.64))
                context.stroke(line, with: .color(sun.opacity(0.45 - 0.016 * Double(i))), lineWidth: 0.8)
            }
        }
        .accessibilityHidden(true)
    }
}
