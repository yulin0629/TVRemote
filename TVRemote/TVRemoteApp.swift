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
    @State private var touch = false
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
                min(286, geometry.size.width * 0.73, max(196, geometry.size.height * 0.35))
            ScrollView {
                VStack(spacing: wide ? 34 : 18) {
                    header
                    if let error = remote.error {
                        Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                    }
                    if wide {
                        HStack(spacing: 38) {
                            navigation(size: size)
                            controls
                        }
                    } else {
                        navigation(size: size)
                        controls
                    }
                }
                .frame(maxWidth: wide ? 740 : 354)
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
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
        .onChange(of: remote.state) { _, state in
            if state == .online { devices = false }
            if state != .online { keyboard = false }
            if state == .code { devices = true }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { devices = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "tv").font(.title2).frame(width: 46, height: 46)
                        .background(face, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(remote.selected?.name ?? "選擇電視").font(.headline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }
                        HStack(spacing: 5) {
                            Circle().fill(remote.online ? Color.green : .secondary).frame(width: 7, height: 7)
                            Text(remote.status).font(.subheadline).foregroundStyle(.secondary)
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

    private func navigation(size: CGFloat) -> some View {
        VStack(spacing: 16) {
            Picker("操作方式", selection: $touch) {
                Label("方向鍵", systemImage: "dpad").tag(false)
                Label("觸控板", systemImage: "hand.draw").tag(true)
            }
            .pickerStyle(.segmented).frame(width: min(size, 230))
            ZStack {
                Circle().fill(face.gradient)
                    .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
                    .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
                if touch {
                    Touchpad(size: size, press: press)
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
    }

    private var controls: some View {
        VStack(spacing: 15) {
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
                key(.playPause, "playpause.fill", "播放或暫停")
            }
            HStack(spacing: 14) {
                if !remote.online || remote.control.features.contains(.volume) {
                    HStack(spacing: 0) {
                        key(.quieter, "minus", "降低音量")
                        muteButton
                        key(.louder, "plus", "提高音量")
                    }.background(face, in: Capsule())
                }
                Spacer(minLength: 0)
                key(.rewind, "backward.fill", "倒轉")
                key(.fastForward, "forward.fill", "快轉")
            }
            if !remote.online || remote.control.features.contains(.links) {
                HStack(spacing: 16) {
                    shortcut("YouTube", link: "https://www.youtube.com")
                    shortcut("NETFLIX", link: "netflix://")
                }
            }
            if remote.online {
                Menu {
                    Button("嘗試切換輸入來源") { press(.input) }
                    Text("需電視支援網路按鍵或 HDMI-CEC。手機無法代送原廠遙控器的紅外線。")
                } label: {
                    Label("輸入來源", systemImage: "rectangle.portrait.and.arrow.forward")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: 340)
        .disabled(!remote.online)
        .opacity(remote.online ? 1 : 0.66)
    }

    private var muteButton: some View {
        let muted = remote.control.isMuted
        return remoteButton(.mute) {
            if muted == true {
                icon("speaker.slash.fill", color: .white, background: .red)
            } else {
                icon(muted == false ? "speaker.wave.2.fill" : "speaker.fill")
            }
        }
        .accessibilityLabel(muted == true ? "取消靜音" : "靜音")
        .accessibilityValue(muted.map { $0 ? "已靜音" : "未靜音" } ?? "狀態未知")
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
        case .left, .right, .rewind, .fastForward:
            button.buttonStyle(SeekPress())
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
                if name == "YouTube" { Image(systemName: "play.rectangle.fill").foregroundStyle(.red) }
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

private struct SeekPress: PrimitiveButtonStyle {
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
    let press: (TVKey) -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @GestureState private var touching = false
    @State private var axis: Axis?
    @State private var anchor: CGFloat = 0
    @State private var edge: TVKey?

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
            Text("滑到邊緣按住，持續移動").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($touching) { _, active, _ in active = true }
            .onChanged { value in
                guard enabled, phase == .active else { return }
                let x = min(size, max(0, value.location.x))
                let dx = x - value.startLocation.x
                let dy = value.translation.height
                if axis == nil {
                    guard max(abs(dx), abs(dy)) >= 12 else { return }
                    axis = abs(dx) > abs(dy) ? .horizontal : .vertical
                    if axis == .horizontal {
                        press(dx > 0 ? .right : .left)
                        anchor = dx > 0 ? 12 : -12
                    }
                }
                guard axis == .horizontal else { return }
                // Consume distance as the finger moves, including a reversal in the same swipe.
                let stride = size / 9
                while abs(dx - anchor) >= stride {
                    let right = dx > anchor
                    press(right ? .right : .left)
                    anchor += right ? stride : -stride
                }
                if x > size * 0.88 && dx > 0 { edge = .right }
                else if x < size * 0.12 && dx < 0 { edge = .left }
                else { edge = nil }
            }
            .onEnded { value in
                defer { reset() }
                guard enabled, phase == .active else { return }
                if axis == nil { press(.ok) }
                if axis == .vertical { press(value.translation.height > 0 ? .down : .up) }
            })
        .onChange(of: touching) { _, active in if !active { reset() } }
        .onChange(of: phase) { _, state in if state != .active { reset() } }
        .onChange(of: enabled) { _, value in if !value { reset() } }
        .task(id: touching ? edge : nil) {
            guard let edge, touching else { return }
            await repeatWhileHeld { press(edge) }
        }
    }

    private func reset() {
        axis = nil
        anchor = 0
        edge = nil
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
