import SwiftUI

@main
struct TVRemoteApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var remote = Remote()

    var body: some Scene {
        WindowGroup { RemoteView(remote: remote) }
            .onChange(of: phase, initial: true) { _, newPhase in
                if newPhase == .active { remote.resume() }
                if newPhase != .active && remote.voice.state != .idle { remote.voice.stop() }
                if newPhase == .background { remote.suspend() }
            }
    }
}

struct RemoteView: View {
    let remote: Remote
    @State private var report: IssueReport?
    @State private var devices = false
    @State private var keyboard = false
    @State private var youtubeSheet: YouTubeLounge?
    @State private var feedback = 0
    @State private var volumeAnchor: CGFloat = 0
    @State private var volumeAxis: Axis?
    @State private var tappedVolume: TVKey?
    @State private var volumeHelp = false
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? .white : Color(red: 0.15, green: 0.19, blue: 0.22) }
    private var face: Color {
        scheme == .dark ? Color(white: 0.185) : Color(red: 1, green: 0.997, blue: 0.978)
    }
    private var accent: Color { Color(red: 0.06, green: 0.45, blue: 0.43) }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 680
            let size = wide ? min(330, geometry.size.width * 0.41) :
                min(302, geometry.size.width * 0.75, max(204, geometry.size.height * 0.40))
            ScrollView {
                VStack(spacing: wide ? 34 : (hasPlayer ? 16 : 26)) {
                    header
                    if let error = remote.error ?? remote.voice.notice {
                        Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                    }
                    if wide {
                        HStack(alignment: .top, spacing: 38) {
                            primaryControl(size: size)
                            controls
                        }
                    } else {
                        primaryControl(size: size)
                        controls
                    }
                }
                .frame(maxWidth: wide ? 740 : 354)
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(LinearGradient(colors: scheme == .dark ? [Color(white: 0.12), .black] :
            [Color(red: 0.92, green: 0.94, blue: 0.94), Color(red: 0.85, green: 0.89, blue: 0.89)],
            startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .foregroundStyle(ink)
        .buttonStyle(RemotePress())
        .sensoryFeedback(.impact(weight: .light), trigger: feedback)
        .onChange(of: devices || keyboard || youtubeSheet != nil || report != nil) { _, visible in
            if visible { remote.voice.stop() }
        }
        .alert("手機無法調整音量？", isPresented: $volumeHelp) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("在 Google TV 開啟「設定 → 遙控器與配件 → 設定遙控器按鈕 → 音量控制」，選擇 Chromecast 或串流裝置本身。這也會改變實體遙控器控制的音量。部分電視與外接音響仍需用原廠遙控器。")
        }
        .sheet(item: $report) { ReportSheet(report: $0) }
        .sheet(isPresented: $devices) { DeviceSheet(remote: remote) }
        .sheet(isPresented: $keyboard) { KeyboardSheet(remote: remote) }
        .sheet(item: $youtubeSheet) { YouTubeSheet(lounge: $0) }
        .onChange(of: remote.playback.youtube?.id) { _, _ in youtubeSheet = nil }
        .onChange(of: remote.state) { _, state in
            if state == .online { devices = false }
            if state != .online { keyboard = false }
            if state == .code { devices = true }
        }
    }

    private var statusText: String {
        guard remote.online else { return remote.status }
        switch remote.voice.state {
        case .waiting: return "等待電視開啟語音…"
        case .listening: return "請說話，點紅鍵結束"
        case .finishing, .processing: return "收音結束，等待電視回應…"
        case .idle: break
        }
        if let playing = remote.playback.playing {
            let state = playing ? "播放中" : "已暫停"
            if let app = remote.playback.appName { return "\(app) · \(state)" }
            return state
        }
        switch remote.control.appPackage {
        case "com.google.android.youtube.tv": return "已連線 · YouTube"
        case "com.netflix.ninja": return "已連線 · Netflix"
        case "com.google.android.apps.tv.launcherx": return "已連線 · Google TV 首頁"
        default: return remote.status
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { devices = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "tv").font(.system(size: 22)).frame(width: 46, height: 46)
                        .background(face, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(remote.selected?.name ?? "選擇電視").font(.headline).lineLimit(1).minimumScaleFactor(0.65)
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
                        }
                        HStack(spacing: 5) {
                            Circle().fill(remote.online ? Color.green : .secondary).frame(width: 7, height: 7)
                            Text(statusText).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                }
            }.accessibilityIdentifier("devices")
            Spacer(minLength: 0)
            if remote.state == .offline, let tv = remote.selected {
                Button("重連") { remote.connect(tv) }.font(.headline).padding(12).background(face, in: Capsule())
            } else if remote.online && remote.control.features.contains(.power) {
                key(.power, "power", "電源", color: .red)
            }
        }
    }

    private var hasPlayer: Bool { remote.online && remote.playback.playing != nil }

    private func primaryControl(size: CGFloat) -> some View {
        DirectionPad(size: size, face: face, accent: scheme == .dark ? .mint : accent,
                     remote: remote, press: press)
            .disabled(!remote.online)
            .opacity(remote.online ? 1 : 0.68)
    }

    private var controls: some View {
        VStack(spacing: hasPlayer ? 14 : 18) {
            if let playing = remote.playback.playing, remote.online {
                playbackControls(playing: playing)
            }
            HStack {
                key(.back, "arrow.uturn.left", "返回").disabled(!remote.online)
                Spacer()
                key(.home, "house.fill", "首頁").disabled(!remote.online)
                Spacer()
                if !remote.online || remote.control.features.contains(.ime) {
                    Button { keyboard = true } label: {
                        icon("keyboard", color: .white, background: accent)
                    }.accessibilityLabel("鍵盤").disabled(!remote.online)
                    Spacer()
                }
                if remote.online && remote.control.features.contains(.voice) {
                    voiceButton
                    Spacer()
                }
                moreMenu
            }
            if !remote.online || remote.control.features.contains(.volume) {
                VStack(spacing: 4) {
                    volumeControls.disabled(!remote.online)
                    if remote.control.volumeUnavailable {
                        Button { volumeHelp = true } label: {
                            Label("電視未回報音量 · 查看設定", systemImage: "info.circle")
                                .font(.footnote).frame(minHeight: 36)
                        }
                        .accessibilityIdentifier("volume-help")
                    }
                }
            }
            if !remote.online || remote.control.features.contains(.links) {
                HStack(spacing: 16) {
                    if let lounge = remote.playback.youtube {
                        Button { youtubeSheet = lounge } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.rectangle.fill").foregroundStyle(.red)
                                Text("YouTube 設定").lineLimit(1).minimumScaleFactor(0.75)
                            }
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(face, in: Capsule())
                        }
                        .accessibilityIdentifier("youtube-settings")
                    } else {
                        shortcut("YouTube", package: "com.google.android.youtube.tv", link: "https://www.youtube.com")
                    }
                    shortcut("NETFLIX", package: "com.netflix.ninja", link: "netflix://")
                }
                .disabled(!remote.online)
            }
        }
        .frame(maxWidth: 340)
    }

    private var voiceButton: some View {
        let state = remote.voice.state
        let isListening = if case .listening = state { true } else { false }
        return Button {
            feedback += 1
            remote.toggleVoice()
        } label: {
            if state != .idle && !isListening {
                ProgressView().frame(width: 52, height: 52).background(face, in: Circle())
            } else {
                icon(state == .idle ? "mic.fill" : "stop.fill", color: .white,
                     background: state == .idle ? accent : .red)
            }
        }
        .accessibilityLabel(state == .idle ? "語音搜尋" : isListening ? "結束語音搜尋" : "取消語音搜尋")
        .accessibilityHint(state == .idle ? "將語音傳給電視助理，最長十秒" : "")
        .accessibilityIdentifier("voice-search")
    }

    private func playbackControls(playing: Bool) -> some View {
        HStack(spacing: 14) {
            Button(action: togglePlayback) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .frame(width: 50, height: 50)
                    .background(scheme == .dark ? Color.mint : accent, in: Circle())
            }
            .accessibilityLabel(playing ? "暫停" : "播放")
            .accessibilityIdentifier("media-toggle")
            VStack(alignment: .leading, spacing: 3) {
                if let title = remote.playback.title {
                    Text(verbatim: title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        .accessibilityIdentifier("cast-title")
                }
                if let position = remote.playback.position {
                    PlaybackTimeline(position: position, playback: remote.playback)
                        .id("\(position.transport)/\(position.session)")
                } else if remote.playback.title == nil {
                    Text(playing ? "播放中" : "已暫停").font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 10)
        .background(face, in: RoundedRectangle(cornerRadius: 24))
    }

    private func togglePlayback() {
        feedback += 1
        if let playing = remote.playback.playing {
            remote.send(playing ? .pause : .play)
            remote.playback.refreshAfterKey()
        } else {
            remote.send(.playPause)
        }
    }

    private var moreMenu: some View {
        Menu {
            if remote.online && !hasPlayer {
                Section("手動控制播放") {
                    Button("播放或暫停", systemImage: "playpause.fill", action: togglePlayback)
                    Button("倒轉", systemImage: "backward.fill") { press(.rewind) }
                    Button("快轉", systemImage: "forward.fill") { press(.fastForward) }
                }
            }
            if remote.online {
                Section("需電視支援網路按鍵或 HDMI-CEC") {
                    Button("切換輸入來源", systemImage: "rectangle.portrait.and.arrow.forward") { press(.input) }
                }
            }
            Button("回報問題", systemImage: "exclamationmark.bubble") { report = IssueReport(remote: remote) }
        } label: {
            icon("ellipsis")
        }
        .accessibilityLabel("更多")
        .accessibilityIdentifier("more")
    }

    private var volumeControls: some View {
        let muted = remote.control.isMuted
        let level = remote.control.volumeLevel
        let maximum = remote.control.volumeMax
        let value = muted.map { $0 ? "已靜音" : "未靜音" } ?? "狀態未知"
        let detail: String
        if let level, let maximum { detail = "，音量 \(level)，最高 \(maximum)" }
        else { detail = "" }
        return HStack(spacing: 0) {
            volumeKey(.quieter, "minus", "降低音量")
            volumeKey(.mute, muted == true ? "speaker.slash.fill" :
                        (muted == false ? "speaker.wave.2.fill" : "speaker.fill"),
                      muted == true ? "取消靜音" : "靜音")
                .foregroundStyle(muted == true ? Color.red : ink)
                .accessibilityValue(value + detail)
            volumeKey(.louder, "plus", "提高音量")
        }
        .padding(.horizontal, 4)
        .frame(height: 52)
        .background(face, in: Capsule())
        .overlay(alignment: .bottom) {
            if let level, let maximum {
                GeometryReader { rect in
                    Capsule().fill(ink.opacity(0.14))
                        .overlay(alignment: .leading) {
                            Capsule().fill(scheme == .dark ? Color.mint : accent)
                                .frame(width: muted == true ? 0 : rect.size.width * CGFloat(level) / CGFloat(maximum))
                        }
                }
                .frame(height: 3)
                .padding(.horizontal, 24).padding(.bottom, 7)
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay {
            GeometryReader { rect in
                PadSurface(circular: false) { origin, point, began in
                    if began {
                        volumeAnchor = origin.x
                        volumeAxis = nil
                        let third = rect.size.width / 3
                        tappedVolume = origin.x < third ? .quieter : origin.x > 2 * third ? .louder : .mute
                        return
                    }
                    let dx = point.x - origin.x, dy = point.y - origin.y
                    if volumeAxis == nil, hypot(dx, dy) >= 9 {
                        volumeAxis = abs(dx) > abs(dy) ? .horizontal : .vertical
                        tappedVolume = nil
                    }
                    guard volumeAxis == .horizontal else { return }
                    // Relative steps only. Some receivers delegate volume to an external speaker.
                    let delta = min(rect.size.width, max(0, point.x)) - volumeAnchor
                    let steps = min(3, Int(abs(delta) / 22))
                    for _ in 0..<steps {
                        press(delta > 0 ? .louder : .quieter)
                        volumeAnchor += delta > 0 ? 22 : -22
                    }
                } finish: { ended in
                    if ended, let key = tappedVolume { press(key) }
                    tappedVolume = nil
                    volumeAxis = nil
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func volumeKey(_ key: TVKey, _ symbol: String, _ label: String) -> some View {
        Button { press(key) } label: {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                .offset(y: remote.control.volumeLevel == nil ? 0 : -3)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityHint("在音量列左右滑動可連續調整音量")
    }

    private func press(_ key: TVKey) {
        guard remote.online else { return }
        feedback += 1
        remote.send(key)
    }

    private func icon(_ symbol: String, color: Color? = nil, background: Color? = nil) -> some View {
        Image(systemName: symbol).font(.system(size: 21, weight: .medium))
            .foregroundStyle(color ?? ink).frame(width: 52, height: 52)
            .background(background ?? face, in: Circle()).contentShape(Circle())
    }

    private func key(_ key: TVKey, _ symbol: String, _ label: String, color: Color? = nil) -> some View {
        Button { press(key) } label: { icon(symbol, color: color) }.accessibilityLabel(label)
    }

    private func shortcut(_ name: String, package: String, link: String) -> some View {
        let current = remote.online && remote.control.appPackage == package
        return Button {
            feedback += 1
            remote.launch(link)
        } label: {
            HStack(spacing: 5) {
                if name == "YouTube" { Image(systemName: "play.rectangle.fill").font(.system(size: 17)).foregroundStyle(.red) }
                Text(name).font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(name == "NETFLIX" ? .red : ink)
                if current { Circle().fill(scheme == .dark ? Color.mint : accent).frame(width: 7, height: 7) }
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(face, in: Capsule())
        }
        .accessibilityLabel(name)
        .accessibilityValue(current ? "目前使用中" : "")
        .disabled(current)
    }
}

// Track the finger from touch-down even when a parent recognizer delays a drag.
private struct PadSurface: UIViewRepresentable {
    var circular = true
    let update: (CGPoint, CGPoint, Bool) -> Void
    let finish: (Bool) -> Void

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        view.handler = self
    }

    final class Surface: UIView {
        var handler: PadSurface?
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

private struct DirectionPad: View {
    let size: CGFloat
    let face: Color
    let accent: Color
    let remote: Remote
    let press: (TVKey) -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @State private var touching = false
    @State private var highlighted: TVKey?
    @State private var repeating = false
    @State private var axis: Axis?
    @State private var anchor: CGFloat = 0
    @State private var edge: TVKey?
    @State private var lastStep = ContinuousClock.now
    @State private var pending = 0
    @State private var moving: Task<Void, Never>?
    @State private var holding = false

    private var centerSize: CGFloat { size * 0.435 }

    var body: some View {
        ZStack {
            Circle().fill(face.gradient)
                .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
            arrow(.up, "上", "chevron.up").offset(y: -size * 0.35)
            arrow(.right, "右", "chevron.right").offset(x: size * 0.35)
            arrow(.down, "下", "chevron.down").offset(y: size * 0.35)
            arrow(.left, "左", "chevron.left").offset(x: -size * 0.35)
            VStack(spacing: 4) {
                Text("OK").font(.system(size: size * 0.098, weight: .semibold, design: .rounded))
                Text("全區可滑").font(.system(size: max(12, size * 0.044))).opacity(0.7)
            }
            .frame(width: centerSize, height: centerSize)
            .background(face, in: Circle())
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
        .overlay {
            PadSurface(update: update) { ended in
                defer { reset() }
                guard ended, enabled, phase == .active, axis == nil, !repeating, let highlighted else { return }
                press(highlighted)
            }.accessibilityHidden(true)
        }
        .onDisappear { reset() }
        .onChange(of: remote.control.appPackage) { _, _ in reset() }
        .onChange(of: phase) { _, state in if state != .active { reset() } }
        .onChange(of: enabled) { _, value in if !value { reset() } }
        .task(id: touching && axis == nil ? highlighted : nil) {
            guard let key = highlighted, key != .ok, axis == nil, touching else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                while touching, axis == nil, highlighted == key, enabled, phase == .active, !Task.isCancelled {
                    repeating = true
                    press(key)
                    try await Task.sleep(for: .milliseconds(150))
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
            .font(.system(size: 23, weight: .semibold))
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
        touching = true
        let dx = locationInPad.x - startLocation.x
        let dy = locationInPad.y - startLocation.y
        if axis == nil {
            // Defer the tap until release so a swipe can start on any arrow or OK.
            guard max(abs(dx), abs(dy)) >= 12 else {
                highlighted = tapKey(at: startLocation)
                return
            }
            axis = abs(dx) > abs(dy) ? .horizontal : .vertical
            let delta = axis == .horizontal ? dx : dy
            step(delta > 0)
            anchor = delta > 0 ? 12 : -12
        }
        let location = axis == .horizontal ? locationInPad.x : locationInPad.y
        let start = axis == .horizontal ? startLocation.x : startLocation.y
        let delta = min(size, max(0, location)) - start
        let next: TVKey?
        if location > size * 0.88 && delta > 0 { next = direction(true) }
        else if location < size * 0.12 && delta < 0 { next = direction(false) }
        else { next = nil }
        if edge != next {
            if holding { remote.endHold(); holding = false; anchor = delta }
            edge = next
        }
        guard !holding else { return }
        let stride = size / 9
        let steps = Int((delta - anchor) / stride)
        guard steps != 0 else { return }
        anchor += CGFloat(steps) * stride
        enqueue(steps)
    }

    private func step(_ positive: Bool) {
        let key = direction(positive)
        highlighted = key
        lastStep = .now
        press(key)
    }

    private func direction(_ positive: Bool) -> TVKey {
        if axis == .vertical { return positive ? .down : .up }
        return positive ? .right : .left
    }

    private func enqueue(_ steps: Int) {
        if pending.signum() != steps.signum() { pending = 0 }
        pending = min(5, max(-5, pending + steps))
        guard moving == nil else { return }
        moving = Task { @MainActor in
            while pending != 0 {
                do { try await Task.sleep(until: lastStep + .milliseconds(120), clock: .continuous) }
                catch { return }
                guard !Task.isCancelled, touching, enabled, phase == .active, pending != 0 else { break }
                let sign = pending.signum()
                pending -= sign
                step(sign > 0)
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
        axis = nil
        anchor = 0
        edge = nil
    }
}

private struct PlaybackTimeline: View {
    let position: CastPosition
    let playback: CastPlayback
    @GestureState private var preview: Double?
    @State private var feedback = 0
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { scheme == .dark ? .mint : Color(red: 0.06, green: 0.45, blue: 0.43) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let value = preview ?? playback.seekTarget ?? position.current
            VStack(spacing: 0) {
                HStack {
                    Text(timestamp(value)).foregroundStyle(preview == nil ? Color.primary : accent)
                    Spacer()
                    if playback.seekTarget != nil { ProgressView().controlSize(.mini) }
                    Spacer()
                    if playback.seekFailed && preview == nil {
                        Text("未確認跳轉").foregroundStyle(.secondary)
                    } else {
                        Text("−" + timestamp(position.duration - value)).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline.monospacedDigit().weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.65)
                scrubber(value)
            }
        }
        .sensoryFeedback(.selection, trigger: feedback)
    }

    private func scrubber(_ value: Double) -> some View {
        GeometryReader { rect in
            let width = max(1, rect.size.width - 16)
            let x = width * min(1, max(0, value / position.duration))
            let diameter: CGFloat = preview == nil ? 14 : 20
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25))
                    .frame(width: width, height: preview == nil ? 5 : 8)
                Capsule().fill(accent)
                    .frame(width: x, height: preview == nil ? 5 : 8)
                Circle().fill(accent)
                    .frame(width: diameter, height: diameter)
                    .offset(x: x - diameter / 2)
            }
            .padding(.horizontal, 8)
            .frame(width: rect.size.width, height: rect.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($preview) { gesture, state, _ in
                    state = position.duration * min(1, max(0, (gesture.location.x - 8) / width))
                }
                .onEnded { gesture in
                    seek(position.duration * min(1, max(0, (gesture.location.x - 8) / width)))
                })
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("影片進度")
        .accessibilityValue(timestamp(value))
        .accessibilityIdentifier("cast-timeline")
        .accessibilityAdjustableAction { direction in
            seek(value + (direction == .increment ? 10 : -10))
        }
    }

    private func seek(_ seconds: Double) {
        guard phase == .active else { return }
        feedback += 1
        playback.seek(seconds, from: position)
    }

    private func timestamp(_ value: Double) -> String {
        let time = Int(max(0, value))
        if time >= 3600 { return String(format: "%d:%02d:%02d", time / 3600, time / 60 % 60, time % 60) }
        return String(format: "%d:%02d", time / 60, time % 60)
    }
}

private struct RemotePress: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.66)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
