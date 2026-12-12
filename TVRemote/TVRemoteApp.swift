import SwiftUI

@main
struct TVRemoteApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var remote = Remote()

    var body: some Scene {
        WindowGroup { RemoteView(remote: remote) }
            .onChange(of: phase, initial: true) { _, newPhase in
                if newPhase == .active { remote.resume() }
                if newPhase == .background { remote.suspend() }
            }
    }
}

struct RemoteView: View {
    let remote: Remote
    @State private var devices = false
    @State private var keyboard = false
    @AppStorage("touchpad") private var touch = false
    @State private var showNavigation = false
    @State private var feedback = 0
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
                VStack(spacing: wide ? 34 : 26) {
                    header
                    if let error = remote.error {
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
        .sheet(isPresented: $devices) { DeviceSheet(remote: remote) }
        .sheet(isPresented: $keyboard) { KeyboardSheet(remote: remote) }
        .onChange(of: remote.playback.playing != nil) { _, _ in showNavigation = false }
        .onChange(of: remote.control.appPackage) { _, _ in showNavigation = false }
        .onChange(of: remote.state) { _, state in
            if state == .online { devices = false }
            if state != .online { keyboard = false }
            if state == .code { devices = true }
        }
    }

    private var statusText: String {
        guard remote.online else { return remote.status }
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

    @ViewBuilder
    private func primaryControl(size: CGFloat) -> some View {
        VStack(spacing: 16) {
            if let playing = remote.playback.playing, remote.online && !showNavigation {
                playbackControls(playing: playing)
                    .frame(maxWidth: 340, minHeight: size)
            } else {
                navigation(size: size)
            }
            if hasPlayer {
                Button {
                    showNavigation.toggle()
                } label: {
                    Label(showNavigation ? "回到播放器" : "操作電視選單",
                          systemImage: showNavigation ? "play.rectangle" : "dpad")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("switch-control")
            }
        }
    }

    private func navigation(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(face.gradient)
                .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
            if touch {
                Touchpad(size: size, remote: remote, press: press)
            } else {
                ForEach(0..<4, id: \.self) { index in
                    let direction: TVKey = [.up, .right, .down, .left][index]
                    let label = ["上", "右", "下", "左"][index]
                    remoteButton(direction) {
                        Image(systemName: "chevron.up").font(.system(size: 23, weight: .semibold))
                            .frame(width: size, height: size, alignment: .center)
                            .offset(y: -size * 0.35)
                            .contentShape(Sector())
                    }
                    .rotationEffect(.degrees(Double(index) * 90))
                    .accessibilityLabel(label).accessibilityIdentifier("dpad-\(direction.rawValue)")
                }
                Button { press(.ok) } label: {
                    Text("OK").font(.system(size: size * 0.098, weight: .semibold, design: .rounded))
                        .frame(width: size * 0.435, height: size * 0.435)
                        .background(face, in: Circle())
                        .overlay(Circle().stroke(ink.opacity(0.12), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.14), radius: 4, y: 3)
                        .contentShape(Circle())
                }.accessibilityIdentifier("dpad-23")
            }
        }
        .frame(width: size, height: size)
        .disabled(!remote.online)
        .opacity(remote.online ? 1 : 0.68)
    }

    private var controls: some View {
        VStack(spacing: 18) {
            HStack {
                key(.back, "arrow.uturn.left", "返回")
                Spacer()
                key(.home, "house.fill", "首頁")
                Spacer()
                if !remote.online || remote.control.features.contains(.ime) {
                    Button { keyboard = true } label: {
                        icon("keyboard", color: .white, background: accent)
                    }.accessibilityLabel("鍵盤")
                    Spacer()
                }
                moreMenu
            }
            if !remote.online || remote.control.features.contains(.volume) { volumeControls }
            if !hasPlayer && (!remote.online || remote.control.features.contains(.links)) {
                HStack(spacing: 16) {
                    shortcut("YouTube", link: "https://www.youtube.com")
                    shortcut("NETFLIX", link: "netflix://")
                }
            }
        }
        .frame(maxWidth: 340)
        .disabled(!remote.online)
        .opacity(remote.online ? 1 : 0.66)
    }

    private func playbackControls(playing: Bool) -> some View {
        VStack(spacing: 22) {
            HStack(spacing: 24) {
                if let position = remote.playback.position { skip(-10, position: position) }
                Button(action: togglePlayback) {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 34, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                        .frame(width: 88, height: 88)
                        .background(scheme == .dark ? Color.mint : accent, in: Circle())
                }
                .accessibilityLabel(playing ? "暫停" : "播放")
                .accessibilityIdentifier("media-toggle")
                if let position = remote.playback.position { skip(10, position: position) }
            }
            if let position = remote.playback.position {
                PlaybackTimeline(position: position, playback: remote.playback)
                    .id("\(position.transport)/\(position.session)")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16).padding(.vertical, 32)
        .background(face, in: RoundedRectangle(cornerRadius: 34))
    }

    private func skip(_ seconds: Double, position: CastPosition) -> some View {
        Button {
            feedback += 1
            remote.playback.seek((remote.playback.seekTarget ?? position.current) + seconds, from: position)
        } label: {
            Image(systemName: seconds < 0 ? "gobackward.10" : "goforward.10")
                .font(.system(size: 25, weight: .medium)).frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .accessibilityLabel(seconds < 0 ? "回退 10 秒" : "前進 10 秒")
        .accessibilityIdentifier(seconds < 0 ? "media-back" : "media-forward")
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
            if !hasPlayer || showNavigation {
                Button {
                    touch.toggle()
                } label: {
                    Label(touch ? "改用方向鍵" : "改用觸控板", systemImage: touch ? "dpad" : "hand.draw")
                }
            }
            if !hasPlayer {
                Section("手動控制播放") {
                    Button("播放或暫停", systemImage: "playpause.fill", action: togglePlayback)
                    Button("倒轉", systemImage: "backward.fill") { press(.rewind) }
                    Button("快轉", systemImage: "forward.fill") { press(.fastForward) }
                }
            }
            if hasPlayer && remote.control.features.contains(.links) {
                Section("開啟 App") {
                    Button("YouTube") { remote.launch("https://www.youtube.com") }
                    Button("Netflix") { remote.launch("netflix://") }
                }
            }
            Section("需電視支援網路按鍵或 HDMI-CEC") {
                Button("切換輸入來源", systemImage: "rectangle.portrait.and.arrow.forward") { press(.input) }
            }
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
    }

    private func volumeKey(_ key: TVKey, _ symbol: String, _ label: String) -> some View {
        remoteButton(key) {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                .offset(y: remote.control.volumeLevel == nil ? 0 : -3)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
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
        remoteButton(key) { icon(symbol, color: color) }.accessibilityLabel(label)
    }

    @ViewBuilder
    private func remoteButton<Label: View>(_ key: TVKey, @ViewBuilder label: () -> Label) -> some View {
        let button = Button { press(key) } label: { label() }
        switch key {
        case .left, .right, .up, .down:
            button.buttonStyle(DirectionPress())
        default:
            button
        }
    }

    private func shortcut(_ name: String, link: String) -> some View {
        Button {
            feedback += 1
            remote.launch(link)
        } label: {
            HStack(spacing: 5) {
                if name == "YouTube" { Image(systemName: "play.rectangle.fill").font(.system(size: 17)).foregroundStyle(.red) }
                Text(name).font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(name == "NETFLIX" ? .red : ink)
            }.frame(maxWidth: .infinity, minHeight: 50).background(face, in: Capsule())
        }
    }
}

@MainActor
private func repeatWhileHeld(_ action: () -> Void) async {
    do {
        try await Task.sleep(for: .milliseconds(350))
        while !Task.isCancelled {
            action()
            try await Task.sleep(for: .milliseconds(150))
        }
    } catch { return }
}

private struct DirectionPress: PrimitiveButtonStyle {
    @GestureState private var pressed = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase

    func makeBody(configuration: Configuration) -> some View {
        let active = pressed && enabled && phase == .active
        configuration.label
            .opacity(active ? 0.6 : 1)
            .gesture(DragGesture(minimumDistance: 0)
                .updating($pressed) { value, state, _ in
                    state = max(abs(value.translation.width), abs(value.translation.height)) < 36
                })
            .task(id: active) {
                guard active else { return }
                configuration.trigger()
                await repeatWhileHeld { configuration.trigger() }
            }
            .accessibilityAction { configuration.trigger() }
    }
}

private struct Touchpad: View {
    let size: CGFloat
    let remote: Remote
    let press: (TVKey) -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @GestureState private var touching = false
    @State private var axis: Axis?
    @State private var anchor: CGFloat = 0
    @State private var edge: TVKey?
    @State private var lastStep = ContinuousClock.now
    @State private var pending = 0
    @State private var moving: Task<Void, Never>?
    @State private var holding = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "chevron.left.2").opacity(edge == .left ? 1 : 0.35)
                Spacer()
                Image(systemName: "hand.draw").font(.largeTitle)
                Spacer()
                Image(systemName: "chevron.right.2").opacity(edge == .right ? 1 : 0.35)
            }.frame(width: size * 0.78)
            Text("滑動移動・輕點確認").font(.subheadline)
                .lineLimit(1).minimumScaleFactor(0.65).frame(width: size * 0.9)
            Text("滑到邊緣按住，連續移動")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.65).frame(width: size * 0.8)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: size, height: size)
        .contentShape(Circle())
        .accessibilityIdentifier("touchpad")
        .gesture(DragGesture(minimumDistance: 0)
            .updating($touching) { _, active, _ in active = true }
            .onChanged { value in
                guard enabled, phase == .active else { return }
                let dx = min(size, max(0, value.location.x)) - value.startLocation.x
                let dy = min(size, max(0, value.location.y)) - value.startLocation.y
                if axis == nil {
                    guard max(abs(dx), abs(dy)) >= 12 else { return }
                    axis = abs(dx) > abs(dy) ? .horizontal : .vertical
                    let delta = axis == .horizontal ? dx : dy
                    press(direction(delta > 0))
                    lastStep = .now
                    anchor = delta > 0 ? 12 : -12
                }
                let delta = axis == .horizontal ? dx : dy
                let location = axis == .horizontal ? value.location.x : value.location.y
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
            .onEnded { value in
                defer { reset() }
                guard enabled, phase == .active else { return }
                if axis == nil { press(.ok) }
            })
        .onChange(of: touching) { _, active in if !active { reset() } }
        .onDisappear { reset() }
        .onChange(of: phase) { _, state in if state != .active { reset() } }
        .onChange(of: enabled) { _, value in if !value { reset() } }
        .task(id: touching ? edge : nil) {
            guard let edge, touching else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard touching, self.edge == edge, enabled, phase == .active else { return }
            cancelMotion()
            holding = true
            remote.beginHold(edge)
        }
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
                let step = pending.signum()
                pending -= step
                lastStep = .now
                press(direction(step > 0))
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
                    Text("−" + timestamp(position.duration - value)).foregroundStyle(.secondary)
                }
                .font(.subheadline.monospacedDigit().weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.65)
                scrubber(value)
                if playback.seekFailed {
                    Text("未確認跳轉，已同步電視進度").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
                }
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

private struct Sector: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(-135),
                    endAngle: .degrees(-45), clockwise: false)
        path.closeSubpath()
        return path
    }
}

private struct RemotePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.68 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
