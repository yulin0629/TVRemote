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
        if tv?.unavailable == true { return "電視沒有回應" }
        return switch session.delivery {
        case .offline: "無法連接 iPhone"
        case .rejected(.tvSessionUnavailable): "電視沒有回應"
        case .rejected(.busy): "上一鍵仍在處理中"
        case .rejected(.expired): "按鍵已逾時"
        case .rejected(.staleSelection): "電視已切換"
        case .rejected: "目前不支援這個按鍵"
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
                    Spacer(minLength: 4)
                    if hasVolume {
                        volume(width: size.width * 0.855, height: bar)
                    } else {
                        Text("電視未提供音量控制").font(.caption2).foregroundStyle(.secondary).frame(height: bar)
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
                .accessibilityLabel("電源")
            }
            Button { details.toggle() } label: {
                HStack(spacing: 3) {
                    if details {
                        Image(systemName: "chevron.left")
                        Text("遙控器")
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
            .accessibilityLabel(details ? "回到遙控器" : tv?.name ?? Brand.name)
            .accessibilityValue(ready ? tv?.standby == true ? "待機中" : "可遙控" : "未連線")
        }
        .offset(y: max(0, (width - 164) * 0.12))
        .padding(.leading, width * (power ? 0.074 : 0.12))
        .frame(width: width * 0.64, height: height)
        .frame(width: width, height: height, alignment: .leading)
    }

    @ViewBuilder private var standby: some View {
        VStack(spacing: 6) {
            Text("待機中").font(.footnote).foregroundStyle(.secondary)
            if tv?.canWake != false {
                Button { send(.wake) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "power").font(.system(size: 33, weight: .semibold))
                            .frame(width: 74, height: 74).foregroundStyle(.black).background(mint, in: Circle())
                        Text(session.changingPower ? "確認中…" : "開機").font(.headline)
                    }
                }
                .accessibilityLabel("開機")
                .disabled(session.busy || session.changingPower)
            } else {
                Text("請用電視電源鍵開機").font(.headline).multilineTextAlignment(.center)
                Button("重新連線") { session.start() }.foregroundStyle(mint).frame(minHeight: 38)
            }
        }
    }

    private var shortName: String {
        guard let name = tv?.name else { return Brand.name }
        let text = name.hasPrefix("[TV] ") ? String(name.dropFirst(5)) : name
        return text.hasPrefix("Samsung ") ? "Samsung" : text
    }

    private var recoveryHint: String {
        if problem != nil { return "檢查連線後再按一次。重試不會重送按鍵。" }
        if session.phoneReachable { return "手機版「⋯」可啟用手錶背景遙控。" }
        return "確認手機在附近，重開機後請先解鎖一次。"
    }

    @ViewBuilder private var information: some View {
        VStack(spacing: 6) {
            if ready, let tv {
                Text(verbatim: tv.name).font(.headline).lineLimit(2).minimumScaleFactor(0.76)
                Text(tv.standby ? "待機中" : tv.status == .online ? "已連線" : "透過 iPhone 遙控")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                if !tv.capabilities.powerAvailable {
                    Text("電視未提供電源控制").font(.caption2).foregroundStyle(.secondary)
                }
                if tv.standby {
                    Button("重新連線") { details = false; session.start() }.foregroundStyle(mint).frame(minHeight: 38)
                } else if tv.capabilities.inputAvailable {
                    Button { send(.input) } label: {
                        Label("輸入來源", systemImage: "rectangle.portrait.and.arrow.forward")
                            .font(.footnote).frame(maxWidth: .infinity, minHeight: 40).background(graphite, in: Capsule())
                    }
                }
            } else {
                Image(systemName: session.phoneReachable ? "tv" : "iphone.slash")
                    .font(.title2).foregroundStyle(.secondary)
                Text(problem ?? (session.phoneReachable ? "請先連上電視" : "無法連接 iPhone"))
                    .font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text(recoveryHint)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(3).minimumScaleFactor(0.8)
                Button("重試") { session.start() }
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    .background(graphite, in: Capsule()).foregroundStyle(mint)
            }
        }.multilineTextAlignment(.center)
    }

    @ViewBuilder private func playback(_ size: CGFloat) -> some View {
        if let playing = tv?.playing {
            symbol(playing ? .pause : .play, playing ? "pause.fill" : "play.fill", playing ? "暫停" : "播放", size)
        } else {
            symbol(.playPause, "playpause.fill", "播放／暫停", size)
        }
    }

    private func pad(width: CGFloat, diameter: CGFloat) -> some View {
        let step = diameter / 3
        let side = width * 0.365
        return ZStack {
            Circle().fill(LinearGradient(colors: [slate, graphite], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.white.opacity(0.10), lineWidth: 0.65))
                .frame(width: diameter, height: diameter)
            symbol(.direction(.up), "chevron.up", "上", step).offset(y: -step)
            symbol(.direction(.left), "chevron.left", "左", step).offset(x: -step)
            symbol(.direction(.right), "chevron.right", "右", step).offset(x: step)
            symbol(.direction(.down), "chevron.down", "下", step).offset(y: step)
            Button { send(.ok) } label: {
                Text("OK").font(.system(size: step * 0.43, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(width: step * 1.09, height: step * 1.09).background(mint, in: Circle()).contentShape(Circle())
            }.accessibilityLabel("OK")
            symbol(.back, "arrow.uturn.left", "返回", step).offset(x: -side, y: -step * 1.08)
            symbol(.home, "house.fill", "首頁", step).offset(x: side, y: -step * 1.08)
            if tv?.separatePlayback == true {
                symbol(.play, "play.fill", "播放", step).offset(x: -side, y: step * 1.08)
                symbol(.pause, "pause.fill", "暫停", step).offset(x: side, y: step * 1.08)
            } else if tv?.capabilities.values.contains(.playback) == true {
                playback(step).offset(x: -side, y: step * 1.08)
                if tv?.capabilities.inputAvailable == true {
                    symbol(.input, "rectangle.portrait.and.arrow.forward", "輸入來源", step).offset(x: side, y: step * 1.08)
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
            symbol(.volumeDown, "minus", "音量－", height)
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
            .accessibilityLabel(muted ? "取消靜音" : "靜音")
            .accessibilityValue(tv?.volume.map { "音量 \($0)" } ?? "音量未知")
            symbol(.volumeUp, "plus", "音量＋", height)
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
