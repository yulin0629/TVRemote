import SwiftUI

enum RemoteAdjustment: Equatable {
    case time
    case volume(Int?, Int?)
}

// The track uses absolute coordinates. On the ruler the finger starts at the
// current time wherever it lands, so touching it cannot jump or send OK.
struct SeekDrag {
    static let pointsPerSecond: CGFloat = 7.5
    let position: CastPosition
    let origin: Double
    private let width: CGFloat
    private let startY: CGFloat
    private let rulerX: CGFloat?
    private(set) var value: Double
    private(set) var fine = false
    private(set) var cancelled = true
    private var referenceX: CGFloat = 0
    private var referenceTime: Double = 0
    private var movedAway = false

    init(position: CastPosition, start: Double, width: CGFloat, y: CGFloat, rulerX: CGFloat? = nil) {
        self.position = position
        self.width = max(1, width)
        origin = start
        value = start
        startY = y
        self.rulerX = rulerX
    }

    mutating func update(x: CGFloat, y: CGFloat) {
        let duration = position.duration
        if let rulerX {
            let distance = x - rulerX
            let delta = Double((distance / Self.pointsPerSecond).rounded())
            let target = min(duration, max(0, origin + delta))
            cancelled = abs(distance) < 5 || target == origin
            value = cancelled ? origin : target
            return
        }
        // Keep the existing upward fine drag on the full-length timeline.
        let precision = startY - y >= (fine ? 18 : 42)
        if precision != fine {
            referenceX = x
            referenceTime = value
            fine = precision
        }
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

struct PlaybackScene<Controls: View, Directions: View>: View {
    let remote: Remote
    let position: CastPosition
    let accent: Color
    @Binding var adjustment: RemoteAdjustment?
    @ViewBuilder let controls: () -> Controls
    @ViewBuilder let directions: () -> Directions
    @Environment(\.scenePhase) private var phase
    @Environment(\.isEnabled) private var enabled
    @State private var drag: SeekDrag?
    @State private var feedback = 0

    private var playback: CastPlayback { remote.playback }

    var body: some View {
        GeometryReader { rect in
            let compact = rect.size.height < 320
            let tiny = rect.size.height < 222
            VStack(alignment: .leading, spacing: compact ? 2 : 10) {
                if !tiny, let title = playback.title {
                    Text(verbatim: title)
                        .font(compact ? .headline : .title3.weight(.semibold))
                        .lineLimit(compact ? 1 : 2).minimumScaleFactor(0.78)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("cast-title")
                }
                if !tiny {
                    controls().disabled(adjustment != nil)
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let value = drag?.value ?? playback.seekTarget ?? position.current
                    VStack(spacing: 0) {
                        fineControl(value, compact: compact)
                        HStack(spacing: 14) {
                            timeline(value)
                            directions().frame(width: min(116, rect.size.width * 0.43))
                        }
                        .frame(height: 54)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(width: rect.size.width, height: rect.size.height)
            .onChange(of: rect.size) { cancel() }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: feedback)
        .onChange(of: phase) { if phase != .active { cancel() } }
        .onChange(of: enabled) { if !enabled { cancel() } }
        .onChange(of: adjustment) { if adjustment != .time { drag = nil } }
        .onDisappear { cancel() }
    }

    private func fineControl(_ value: Double, compact: Bool) -> some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let dense = compact || height < 207
            let showHint = height >= 146
            let timeSize = min(68, max(25, height * (dense ? 0.23 : 0.21)))
            VStack(spacing: 0) {
                VStack(spacing: dense ? 0 : 5) {
                    if height > 110 { status(value) }
                    HStack(alignment: .lastTextBaseline, spacing: dense ? 5 : 10) {
                        Text(clockText(value))
                            .font(.system(size: timeSize, weight: .medium)).tracking(-timeSize * 0.033)
                            .foregroundStyle(drag == nil ? Color.primary : accent)
                        Text(verbatim: "/ " + clockText(position.duration))
                            .font(.system(size: dense ? 15 : 20, weight: .medium)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.53).monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
                    TimeRuler(value: value, duration: position.duration, origin: drag?.origin, accent: accent)
                        .frame(maxHeight: dense ? 65 : 111)
                        .padding(.horizontal, -16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .overlay { surface(value, ruler: true, width: proxy.size.width) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("fine_seek")
                .accessibilityValue(clockText(value))
                .accessibilityHint("ruler_hint")
                .accessibilityIdentifier("cast-ruler")
                .accessibilityAdjustableAction { direction in
                    seek(value + (direction == .increment ? 1 : -1), origin: value)
                }
                if showHint || playback.undoTime != nil {
                    prompt.frame(height: 44)
                }
            }
            .padding(.bottom, min(36, max(0, height - 261) * 0.45))
            .frame(width: proxy.size.width, height: height)
        }
        .frame(maxHeight: .infinity)
    }

    private func status(_ value: Double) -> some View {
        HStack(spacing: 6) {
            if let drag, !drag.cancelled {
                Text(value > drag.origin ? "fast_forward" : "rewind")
                Text(Duration.seconds(abs(value - drag.origin).rounded())
                    .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
            } else if playback.seekTarget != nil {
                ProgressView().controlSize(.small)
                Text("waiting_tv")
            } else if playback.seekFailed {
                Text("seek_pending")
            } else if !position.playing {
                Text("paused")
            } else {
                let rate = position.rate > 0 ? position.rate : 1
                let seconds = min(31_536_000, max(0, position.duration - value) / rate)
                let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
                Text("remaining")
                Text(Duration.seconds(seconds < 60 ? ceil(seconds) : ceil(seconds / 60) * 60)
                    .formatted(.units(allowed: units, width: .abbreviated)))
            }
        }
        .foregroundStyle(drag == nil ? Color.secondary : accent)
        .font(.subheadline.weight(.medium).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.65)
    }

    @ViewBuilder private var prompt: some View {
        if let drag {
            Text(drag.cancelled ? "keep_position" : "release_seek")
                .font(.footnote).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.72)
        } else if let time = playback.undoTime {
            Button {
                guard playback.undoTime == time else { return }
                seek(time, origin: nil)
            } label: {
                Label(String(format: String(localized: "return_time"), clockText(time)), systemImage: "arrow.uturn.backward")
                    .lineLimit(1).minimumScaleFactor(0.74).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .foregroundStyle(accent).background(accent.opacity(0.12), in: Capsule())
            }
            .accessibilityIdentifier("cast-undo")
        } else {
            Label("ruler_hint", systemImage: "arrow.left.and.right")
                .font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityHidden(true)
        }
    }

    private func timeline(_ value: Double) -> some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let x = width * min(1, max(0, value / position.duration))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.32)).frame(height: 5)
                Capsule().fill(accent).frame(width: x, height: 5)
                if let drag {
                    Capsule().fill(.primary).frame(width: 2, height: 16)
                        .offset(x: width * drag.origin / position.duration)
                }
                Circle().fill(accent).frame(width: 14, height: 14).offset(x: x - 7)
            }
            .frame(width: width, height: 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                HStack {
                    Text(verbatim: "0:00")
                    Spacer()
                    Text(clockText(position.duration))
                }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .overlay { surface(value, ruler: false, width: width) }
        }
        .frame(height: 52)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("position").accessibilityValue(clockText(value))
        .accessibilityIdentifier("cast-timeline")
        .accessibilityHint("seek_hint")
        .accessibilityAdjustableAction { direction in
            seek(value + (direction == .increment ? 10 : -10), origin: value)
        }
    }

    private func surface(_ value: Double, ruler: Bool, width: CGFloat) -> some View {
        PadSurface(circular: false) { start, point, began in
            guard enabled, phase == .active, remote.online, !remote.standby, !remote.powerBusy else { return }
            if began {
                remote.stopDrift()
                drag = SeekDrag(position: position, start: value, width: width, y: start.y,
                                rulerX: ruler ? start.x : nil)
                adjustment = .time
            }
            guard var contact = drag else { return }
            contact.update(x: point.x, y: point.y)
            drag = contact
        } finish: { ended in
            defer { cancel() }
            guard ended, let drag, !drag.cancelled, drag.position.trackID == position.trackID else { return }
            seek(drag.value, origin: drag.origin)
        }
        .accessibilityHidden(true)
    }

    private func cancel() {
        drag = nil
        if adjustment == .time { adjustment = nil }
    }

    private func seek(_ seconds: Double, origin: Double?) {
        guard enabled, phase == .active, remote.online, !remote.standby, !remote.powerBusy,
              playback.position?.trackID == position.trackID else { return }
        feedback += 1
        playback.seek(seconds, from: position, returningTo: origin)
    }
}

struct TimeRuler: View {
    let value: Double
    let duration: Double
    let origin: Double?
    let accent: Color
    var miniature = false

    var body: some View {
        Canvas { context, size in
            let center = size.width / 2
            let height = size.height
            let spacing: CGFloat = miniature ? 3.5 : SeekDrag.pointsPerSecond
            let radius = Int(ceil(center / spacing))
            let second = Int(min(duration, max(0, value)))
            let top = height * 0.17
            let length = height * 0.51
            if let origin, origin != value {
                let from = min(size.width, max(0, center + (origin - value) * spacing))
                let band = CGRect(x: min(center, from), y: top, width: abs(center - from), height: length)
                context.fill(Path(band), with: .color(accent.opacity(0.14)))
                var marker = Path()
                marker.move(to: CGPoint(x: from, y: top - 3))
                marker.addLine(to: CGPoint(x: from, y: top + length + 3))
                context.stroke(marker, with: .color(.primary), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            for tick in max(0, second - radius)...min(Int(duration), second + radius) {
                let x = center + CGFloat(tick - second) * spacing
                let major = tick.isMultiple(of: 10)
                let h = length * (major ? 1 : tick.isMultiple(of: 5) ? 0.69 : 0.39)
                let bar = CGRect(x: x - 1, y: top + (length - h) / 2, width: 2, height: h)
                let color = tick <= second ? accent : Color.primary
                context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(color.opacity(major ? 0.88 : 0.52)))
                if major && !miniature && height >= 48 && (duration < 3600 || tick.isMultiple(of: 20)) {
                    let text = Text(clockText(Double(tick))).font(.caption.monospacedDigit())
                        .foregroundStyle(color.opacity(0.85))
                    context.draw(text, at: CGPoint(x: x, y: height * 0.88))
                }
            }
            let needle = CGRect(x: center - 2, y: height * 0.08, width: 4, height: height * 0.66)
            context.fill(Path(roundedRect: needle, cornerRadius: 2), with: .color(accent))
            var tip = Path()
            tip.move(to: CGPoint(x: center - 6, y: 3))
            tip.addLine(to: CGPoint(x: center + 6, y: 3))
            tip.addLine(to: CGPoint(x: center, y: 12))
            tip.closeSubpath()
            context.fill(tip, with: .color(accent))
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                                     .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .accessibilityHidden(true)
    }
}

struct VolumeReadout: View {
    let level: Int?
    let maximum: Int?
    let accent: Color

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 260
            VStack(spacing: compact ? 5 : 12) {
                Text("tv_volume").font(.headline).foregroundStyle(accent)
                if let level, let maximum {
                    Text(verbatim: String(level))
                        .font(.system(size: compact ? 36 : 69, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.57)
                    ruler(level, maximum: maximum)
                    if !compact {
                        Text(String(format: String(localized: "volume_level"), String(level), String(maximum)))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    Image(systemName: "speaker.wave.2.fill").font(.largeTitle)
                    Text("unknown_volume").foregroundStyle(.secondary)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func ruler(_ value: Int, maximum: Int) -> some View {
        Canvas { context, size in
            let stride = size.width / 17
            for offset in -9...9 {
                let (tick, overflow) = value.addingReportingOverflow(offset)
                guard !overflow, tick >= 0, tick <= maximum else { continue }
                let x = size.width / 2 + CGFloat(offset) * stride
                let major = tick.isMultiple(of: 5)
                let h = major ? size.height * 0.43 : size.height * 0.18
                let y = size.height * 0.42
                let bar = Path(roundedRect: CGRect(x: x - 0.8, y: y - h / 2, width: 1.6, height: h), cornerRadius: 1)
                context.fill(bar, with: .color(.secondary.opacity(major ? 1 : 0.65)))
                if major {
                    context.draw(Text(verbatim: String(tick)).font(.caption.monospacedDigit()),
                                 at: CGPoint(x: x, y: size.height * 0.85))
                }
            }
            let needle = CGRect(x: size.width / 2 - 2, y: 1, width: 4, height: size.height * 0.68)
            context.fill(Path(roundedRect: needle, cornerRadius: 2), with: .color(accent))
        }
        .frame(minHeight: 39, maxHeight: 105)
    }
}
