import SwiftUI

struct WatchRemoteView: View {
    let session: WatchSessionModel
    @State private var details = false
    @State private var crown = 0
    @State private var nextDetent = ContinuousClock.now
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var phase

    private let mint = Color(red: 0.45, green: 0.91, blue: 0.84)
    private let graphite = Color(red: 0.115, green: 0.13, blue: 0.145)
    private let slate = Color(red: 0.22, green: 0.24, blue: 0.26)
    private var tv: WatchTVSnapshot? { session.snapshot.tv }
    private var problem: String? {
        if tv?.unavailable == true { return String(localized: "no_reply") }
        return switch session.delivery {
        case .offline: String(localized: "no_iphone")
        case .rejected(.tvSessionUnavailable): String(localized: "no_reply")
        case .rejected(.busy): String(localized: "busy")
        case .rejected(.expired): String(localized: "expired")
        case .rejected(.staleSelection): String(localized: "switched")
        case .rejected: String(localized: "not_supported")
        default: nil
        }
    }
    private var ready: Bool { session.phoneReachable && tv?.canSend == true && problem == nil }
    private var hasVolume: Bool { tv?.capabilities.values.contains(.volume) == true }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let top = size.height * 0.155
            let bottom = size.height * 0.044
            let bar = size.height * 0.205
            VStack(spacing: 0) {
                header(width: size.width, height: top)
                if details || !ready {
                    information
                        .padding(.horizontal, 12).padding(.bottom, bottom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if tv?.standby == true {
                    standby
                        .padding(.horizontal, 12).padding(.bottom, bottom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer(minLength: 0)
                    pad(width: size.width, diameter: min(size.height - top - bottom - bar - 7, size.width * 0.72))
                        .environment(\.layoutDirection, .leftToRight)
                    Spacer(minLength: 4)
                    if hasVolume {
                        volume(width: size.width * 0.855, height: bar)
                            .environment(\.layoutDirection, .leftToRight)
                    } else {
                        Text("no_volume").font(.caption2).foregroundStyle(.secondary).frame(height: bar)
                    }
                    Color.clear.frame(height: bottom)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .buttonStyle(.plain)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .digitalCrownRotation(detent: $crown, from: -10000, through: 10000, by: 1,
                              sensitivity: .high, isContinuous: true)
        .onChange(of: crown) { old, new in
            guard ready, hasVolume, !details, tv?.standby != true, !session.changingPower, phase == .active, abs(new - old) < 100,
                  ContinuousClock.now >= nextDetent else { return }
            // Pace a continuous turn, never accumulate steps after the crown stops.
            nextDetent = .now + .milliseconds(tv?.onDemand == true ? 500 : 220)
            send(new > old ? .volumeUp : .volumeDown)
        }
        .onChange(of: phase, initial: true) { _, value in focused = value == .active }
        .onChange(of: tv?.selectionGeneration) { details = false }
        .onChange(of: ready) { _, active in
            if !active { details = false }
            focused = active
        }
    }

    private func header(width: CGFloat, height: CGFloat) -> some View {
        let power = ready && !details && tv?.standby != true && tv?.capabilities.powerAvailable == true
        return HStack(spacing: 2) {
            if power {
                Button { send(.power) } label: {
                    Image(systemName: "power")
                        .font(.system(size: height * 0.47, weight: .bold))
                        .foregroundStyle(Color(red: 1, green: 0.39, blue: 0.35))
                        .frame(width: height * 0.82, height: height * 0.82)
                        .background(Color.red.opacity(0.17), in: Circle())
                        .frame(width: height, height: height).contentShape(Rectangle())
                }
                .disabled(session.busy || session.changingPower)
                .accessibilityLabel("power")
            }
            Button { details.toggle() } label: {
                HStack(spacing: 3) {
                    if details {
                        Image(systemName: "chevron.left")
                        Text("remote")
                    } else {
                        Text(verbatim: shortName).lineLimit(1).minimumScaleFactor(0.76).allowsTightening(true)
                        if ready { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(mint) }
                    }
                }
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(!ready)
            .accessibilityLabel(details ? String(localized: "return_remote") : tv?.name ?? Brand.name)
            .accessibilityValue(ready ? tv?.standby == true ? String(localized: "standby") : String(localized: "ready") : String(localized: "offline"))
        }
        .offset(y: max(0, (width - 164) * 0.12))
        .padding(.leading, width * (power ? 0.074 : 0.12))
        .frame(width: width * 0.64, height: height)
        .frame(width: width, height: height, alignment: .leading)
    }

    @ViewBuilder private var standby: some View {
        VStack(spacing: 6) {
            Text("standby").font(.footnote).foregroundStyle(.secondary)
            if tv?.canWake != false {
                Button { send(.wake) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "power").font(.system(size: 33, weight: .semibold))
                            .frame(width: 74, height: 74).foregroundStyle(.black).background(mint, in: Circle())
                        Text(session.changingPower ? String(localized: "checking") : String(localized: "turn_on")).font(.headline)
                    }
                }
                .accessibilityLabel("turn_on")
                .disabled(session.busy || session.changingPower)
            } else {
                Text("use_button").font(.headline).multilineTextAlignment(.center)
                Button("reconnect") { session.start() }.foregroundStyle(mint).frame(minHeight: 38)
            }
        }
    }

    private var shortName: String {
        guard let name = tv?.name else { return Brand.name }
        let text = name.hasPrefix("[TV] ") ? String(name.dropFirst(5)) : name
        return text.hasPrefix("Samsung ") ? "Samsung" : text
    }

    private var recoveryHint: String {
        if problem != nil { return String(localized: "retry_hint") }
        if session.phoneReachable { return String(localized: "watch_hint") }
        return String(localized: "iphone_hint")
    }

    @ViewBuilder private var information: some View {
        VStack(spacing: 6) {
            if ready, let tv {
                Text(verbatim: tv.name).font(.headline).lineLimit(2).minimumScaleFactor(0.76)
                Text(tv.standby ? String(localized: "standby") : tv.status == .online ? String(localized: "connected") : String(localized: "via_iphone"))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                if !tv.capabilities.powerAvailable {
                    Text("no_power").font(.caption2).foregroundStyle(.secondary)
                }
                if tv.standby {
                    Button("reconnect") { details = false; session.start() }.foregroundStyle(mint).frame(minHeight: 38)
                } else if tv.capabilities.inputAvailable {
                    Button { send(.input) } label: {
                        Label("input_source", systemImage: "rectangle.portrait.and.arrow.forward")
                            .font(.footnote).frame(maxWidth: .infinity, minHeight: 40).background(graphite, in: Capsule())
                    }
                }
            } else {
                Image(systemName: session.phoneReachable ? "tv" : "iphone.slash")
                    .font(.title2).foregroundStyle(.secondary)
                Text(problem ?? (session.phoneReachable ? String(localized: "connect_first") : String(localized: "no_iphone")))
                    .font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text(recoveryHint)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(3).minimumScaleFactor(0.8)
                Button("retry") { session.start() }
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    .background(graphite, in: Capsule()).foregroundStyle(mint)
            }
        }.multilineTextAlignment(.center)
    }

    @ViewBuilder private func playback(_ size: CGFloat) -> some View {
        if let playing = tv?.playing {
            symbol(playing ? .pause : .play, playing ? "pause.fill" : "play.fill", playing ? String(localized: "pause") : String(localized: "play"), size)
        } else {
            symbol(.playPause, "playpause.fill", String(localized: "play_or_pause"), size)
        }
    }

    private func pad(width: CGFloat, diameter: CGFloat) -> some View {
        let step = diameter / 3
        let side = width * 0.365
        return ZStack {
            Circle().fill(LinearGradient(colors: [slate, graphite], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.white.opacity(0.10), lineWidth: 0.65))
                .frame(width: diameter, height: diameter)
            symbol(.direction(.up), "chevron.up", String(localized: "up"), step).offset(y: -step)
            symbol(.direction(.left), "chevron.left", String(localized: "left"), step).offset(x: -step)
            symbol(.direction(.right), "chevron.right", String(localized: "right"), step).offset(x: step)
            symbol(.direction(.down), "chevron.down", String(localized: "down"), step).offset(y: step)
            Button { send(.ok) } label: {
                Text("OK").font(.system(size: step * 0.43, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(width: step * 1.09, height: step * 1.09).background(mint, in: Circle()).contentShape(Circle())
            }.accessibilityLabel("OK")
            symbol(.back, "arrow.uturn.left", String(localized: "back"), step).offset(x: -side, y: -step * 1.08)
            symbol(.home, "house.fill", String(localized: "home"), step).offset(x: side, y: -step * 1.08)
            if tv?.separatePlayback == true {
                symbol(.play, "play.fill", String(localized: "play"), step).offset(x: -side, y: step * 1.08)
                symbol(.pause, "pause.fill", String(localized: "pause"), step).offset(x: side, y: step * 1.08)
            } else if tv?.capabilities.values.contains(.playback) == true {
                playback(step).offset(x: -side, y: step * 1.08)
                if tv?.capabilities.inputAvailable == true {
                    symbol(.input, "rectangle.portrait.and.arrow.forward", String(localized: "input_source"), step).offset(x: side, y: step * 1.08)
                }
            }
        }
        .frame(width: width, height: diameter)
    }

    private func symbol(_ key: WatchCommand, _ icon: String, _ label: String, _ size: CGFloat) -> some View {
        Button { send(key) } label: {
            Image(systemName: icon).font(.system(size: size * 0.445, weight: .semibold))
                .frame(width: size, height: size).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }

    private func volume(width: CGFloat, height: CGFloat) -> some View {
        let muted = tv?.muted == true
        return HStack(spacing: 0) {
            symbol(.volumeDown, "minus", String(localized: "volume_minus"), height)
            Button { send(.mute) } label: {
                HStack(spacing: 4) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.1.fill")
                        .font(.system(size: 15, weight: .medium))
                    if let level = tv?.volume {
                        Text(String(level)).font(.system(size: 16, weight: .semibold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.66)
                    }
                }
                .foregroundStyle(muted ? Color.orange : mint)
                .frame(maxWidth: .infinity, minHeight: height)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(muted ? String(localized: "unmute") : String(localized: "mute"))
            .accessibilityValue(tv?.volume.map { String(format: String(localized: "watch_volume"), String($0)) } ?? String(localized: "unknown_volume"))
            symbol(.volumeUp, "plus", String(localized: "volume_plus"), height)
        }
        .frame(width: width, height: height).background(graphite, in: Capsule())
        .overlay(alignment: .top) {
            if session.busy { Capsule().fill(mint).frame(width: 24, height: 2) }
        }
    }

    private func send(_ key: WatchCommand) {
        guard ready, phase == .active else { return }
        Task { await session.send(key) }
    }
}
